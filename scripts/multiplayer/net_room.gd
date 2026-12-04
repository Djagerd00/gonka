class_name NetRoom
extends RefCounted
## Server-side room (GDD §3 "Игровой сервер", §13.5, §8.4): slots, host, lobby/driving
## state, disconnected players kept as ghosts for 120 s, room closes 60 s after
## everyone left, sanity checks of incoming car states. Pure logic: no sockets,
## so it is unit-tested directly (tests/test_net_room.gd).
##
## Movement check (GDD §8.4, M3): every slot has a distance budget that refills at
## top_speed × 1.3 and holds at most 50 m plus the refill since the last state. A lag
## burst fits; a steady 49 m every tick does not. Respawn teleports must land on a road
## no farther than the nearest road from the last valid position (+25 m); teleports the
## server ordered itself (start grid, corrections) are expected at their target.

## GDD §8.4: speed above max * 1.3 or a jump above 50 m without a reason is a violation.
const INTEREST_RADIUS := 400.0 # m, GDD §13.2
const MAX_SPEED_FACTOR := 1.3
const TELEPORT_DIST := 50.0
const MAX_VIOLATIONS := 5
## A TELEPORT state this close to the last valid position is a re-sync, not a respawn.
const TELEPORT_SAME_PLACE := 6.0
## A respawn may land this much farther away than the nearest road (car still moving, lift).
const RESPAWN_SLACK := 25.0
const ROAD_MARGIN := 2.5
const ROAD_HEIGHT := 6.0
## After a correction the client needs a round trip to obey; its states until then are
## ignored (not counted again) for up to this long.
const CORRECTION_GRACE_MS := 2000


var code := ""
var state: int = NetProtocol.RoomState.LOBBY
var map_id := ""
var host_slot := -1
var slots: Array[Slot] = []
var closed := false
var max_players := NetProtocol.MAX_PLAYERS
var roster_dirty := true
## Roads of the current map (set by start()); null = unknown map, respawns are trusted.
var roads: RoadIndex
var _empty_since_ms := 0


class Slot:
	var id := 0
	var identity := ""
	var peer_id := 0 # 0 = disconnected ("ghost"), slot kept for SLOT_KEEP_MS
	var nickname := ""
	var car_id := ""
	var color := Color.WHITE
	var is_ready := false
	var last_state: NetCarState
	var last_state_ms := 0
	var lost_at_ms := 0
	var violations := 0
	var top_speed_kmh := 200.0
	var move_budget := TELEPORT_DIST
	var resets := 0
	## Teleport ordered by the server (start grid / correction), expected at pending_pos.
	var pending_teleport := false
	var pending_pos := Vector3.ZERO
	var correction_ms := 0 # when the last correction was sent (0 = none in flight)

	func connected() -> bool:
		return peer_id != 0


func _init(p_code: String) -> void:
	code = p_code


func find_by_peer(peer_id: int) -> Slot:
	if peer_id == 0:
		return null
	for s in slots:
		if s.peer_id == peer_id:
			return s
	return null


func find_by_identity(identity: String) -> Slot:
	for s in slots:
		if s.identity == identity:
			return s
	return null


func find_slot(slot_id: int) -> Slot:
	for s in slots:
		if s.id == slot_id:
			return s
	return null


func connected_count() -> int:
	var n := 0
	for s in slots:
		if s.connected():
			n += 1
	return n


func connected_peers() -> Array[int]:
	var out: Array[int] = []
	for s in slots:
		if s.connected():
			out.append(s.peer_id)
	return out


## {"ok": bool, "fail": NetProtocol.Fail, "slot": Slot, "resume": bool, "replaced_peer": int}
func join(identity: String, peer_id: int, nickname: String, car_id: String, color: Color,
		top_speed_kmh: float, _now_ms: int) -> Dictionary:
	var s := find_by_identity(identity)
	if s != null:
		# Same player again: reconnect into the kept slot (GDD §13.5) or replace a stale connection.
		var old := s.peer_id
		s.peer_id = peer_id
		s.lost_at_ms = 0
		s.nickname = nickname
		_empty_since_ms = 0
		roster_dirty = true
		return {"ok": true, "slot": s, "resume": true, "replaced_peer": old if old != peer_id else 0}
	if slots.size() >= max_players:
		return {"ok": false, "fail": NetProtocol.Fail.ROOM_FULL}
	s = Slot.new()
	s.id = _free_slot_id()
	s.identity = identity
	s.peer_id = peer_id
	s.nickname = nickname
	s.car_id = car_id
	s.color = color
	s.top_speed_kmh = top_speed_kmh
	slots.append(s)
	if find_slot(host_slot) == null:
		host_slot = s.id
	_empty_since_ms = 0
	roster_dirty = true
	return {"ok": true, "slot": s, "resume": false, "replaced_peer": 0}


## Connection dropped: keep the slot as a ghost.
func peer_lost(peer_id: int, now_ms: int) -> Slot:
	var s := find_by_peer(peer_id)
	if s == null:
		return null
	s.peer_id = 0
	s.lost_at_ms = now_ms
	s.is_ready = false
	roster_dirty = true
	return s


## Player left on purpose: free the slot immediately.
func leave(peer_id: int) -> Slot:
	var s := find_by_peer(peer_id)
	if s != null:
		_remove(s)
	return s


func set_ready(peer_id: int, value: bool) -> void:
	var s := find_by_peer(peer_id)
	if s != null and s.is_ready != value:
		s.is_ready = value
		roster_dirty = true


## Only the host starts the drive. Returns true if the room switched to DRIVING.
func start(peer_id: int, p_map_id: String) -> bool:
	var s := find_by_peer(peer_id)
	if s == null or s.id != host_slot or state == NetProtocol.RoomState.DRIVING:
		return false
	state = NetProtocol.RoomState.DRIVING
	map_id = p_map_id
	roads = RoadIndex.for_map(map_id)
	roster_dirty = true
	return true


## The player switched cars (garage). Not during a mission run.
func change_car(peer_id: int, car_id: String, top_speed_kmh: float) -> bool:
	var s := find_by_peer(peer_id)
	if s == null or s.car_id == car_id:
		return false
	s.car_id = car_id
	s.top_speed_kmh = top_speed_kmh
	s.move_budget = TELEPORT_DIST
	roster_dirty = true
	return true


## The server moves the car itself (start grid, correction): the next TELEPORT state
## near `pos` is expected and accepted.
func issue_teleport(slot_id: int, pos: Vector3) -> void:
	var s := find_slot(slot_id)
	if s != null:
		s.pending_teleport = true
		s.pending_pos = pos


## {"accepted": bool, "correction": NetCarState or null, "kick": bool,
##  "prev": Vector3 (last valid position), "reset": bool (respawn on the road)}
func on_state(peer_id: int, st: NetCarState, now_ms: int) -> Dictionary:
	var s := find_by_peer(peer_id)
	if s == null or state != NetProtocol.RoomState.DRIVING:
		return {"accepted": false}
	var teleport := st.has_flag(NetProtocol.Flag.TELEPORT)
	if s.last_state != null and not NetCarState.seq_newer(st.seq, s.last_state.seq) and not teleport:
		return {"accepted": false}
	if s.correction_ms > 0 and not teleport and now_ms - s.correction_ms < CORRECTION_GRACE_MS:
		return {"accepted": false} # still on its way back to the corrected position
	var violation := st.speed_kmh > s.top_speed_kmh * MAX_SPEED_FACTOR
	var reset := false
	if teleport:
		var verdict := _check_teleport(s, st.position)
		violation = violation or verdict < 0
		reset = verdict == 1
	elif s.last_state != null:
		var dt := maxf(0.0, float(now_ms - s.last_state_ms) / 1000.0)
		var vmax := s.top_speed_kmh / 3.6 * MAX_SPEED_FACTOR
		s.move_budget = minf(s.move_budget + vmax * dt, TELEPORT_DIST + vmax * dt)
		var dist := st.position.distance_to(s.last_state.position)
		if dist > s.move_budget:
			violation = true
		else:
			s.move_budget -= dist
	if violation:
		s.violations += 1
		if s.last_state != null:
			issue_teleport(s.id, s.last_state.position) # the client is sent back there
			s.correction_ms = maxi(now_ms, 1)
		return {"accepted": false, "correction": s.last_state, "kick": s.violations >= MAX_VIOLATIONS}
	var prev := s.last_state.position if s.last_state != null else st.position
	if reset:
		s.resets += 1
	if teleport:
		s.move_budget = TELEPORT_DIST
		if not s.pending_teleport:
			s.correction_ms = 0
	s.last_state = st
	s.last_state_ms = now_ms
	return {"accepted": true, "prev": prev, "reset": reset}


## 0 = expected (server-ordered or same place), 1 = valid respawn on the road, -1 = cheat.
func _check_teleport(s: Slot, target: Vector3) -> int:
	if s.pending_teleport and target.distance_to(s.pending_pos) <= TELEPORT_SAME_PLACE:
		s.pending_teleport = false
		return 0
	if s.last_state == null:
		# First state after joining: the client spawns on the road.
		return 0 if roads == null or roads.is_on_road(target, ROAD_MARGIN, ROAD_HEIGHT) else -1
	var last := s.last_state.position
	if target.distance_to(last) <= TELEPORT_SAME_PLACE:
		return 0
	if roads == null:
		return 1 # unknown map: trust the flag as in M2
	if not roads.is_on_road(target, ROAD_MARGIN, ROAD_HEIGHT):
		return -1
	var nearest_road := float(roads.nearest(last)["distance"])
	var flat := Vector2(target.x - last.x, target.z - last.z).length()
	return 1 if flat <= nearest_road + RESPAWN_SLACK else -1


## Housekeeping. Returns the slot ids whose ghosts expired (PLAYER_LEFT events).
func tick(now_ms: int) -> Array[int]:
	var expired: Array[int] = []
	for s in slots.duplicate():
		if not s.connected() and now_ms - s.lost_at_ms > NetProtocol.SLOT_KEEP_MS:
			expired.append(s.id)
			_remove(s)
	if connected_count() == 0:
		if _empty_since_ms == 0:
			_empty_since_ms = maxi(now_ms, 1)
		elif now_ms - _empty_since_ms > NetProtocol.EMPTY_ROOM_CLOSE_MS:
			closed = true
	else:
		_empty_since_ms = 0
	return expired


## Snapshot entries for one receiver (everyone except `exclude_slot`, ghosts included).
## Cars for the viewer's snapshot. Interest management (GDD §13.2): cars farther than
## INTEREST_RADIUS from the viewer only go into every 4th snapshot (5 Hz), enough for
## the minimap; `full` = this is such a snapshot.
func snapshot_entries(exclude_slot: int, full: bool = true) -> Array:
	var out := []
	var viewer := find_slot(exclude_slot)
	var origin: Variant = viewer.last_state.position if viewer != null and viewer.last_state != null else null
	for s in slots:
		if s.id != exclude_slot and s.last_state != null:
			if not full and origin != null and s.last_state.position.distance_to(origin) > INTEREST_RADIUS:
				continue
			out.append({"slot": s.id, "ghost": not s.connected(), "state": s.last_state})
	return out


func roster_players() -> Array:
	var out := []
	for s in slots:
		out.append({
			"slot": s.id, "nickname": s.nickname, "car_id": s.car_id, "color": s.color,
			"connected": s.connected(), "ready": s.is_ready,
		})
	return out


func _remove(s: Slot) -> void:
	slots.erase(s)
	if s.id == host_slot:
		host_slot = -1
		for other in slots:
			if other.connected():
				host_slot = other.id
				break
		if host_slot < 0 and not slots.is_empty():
			host_slot = slots[0].id
	roster_dirty = true


func _free_slot_id() -> int:
	var used := {}
	for s in slots:
		used[s.id] = true
	var i := 0
	while used.has(i):
		i += 1
	return i
