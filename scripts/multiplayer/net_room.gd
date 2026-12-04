class_name NetRoom
extends RefCounted
## Server-side room (GDD §3 "Игровой сервер", §13.5, §8.4): slots, host, lobby/driving
## state, disconnected players kept as ghosts for 120 s, room closes 60 s after
## everyone left, sanity checks of incoming car states. Pure logic: no sockets,
## so it is unit-tested directly (tests/test_net_room.gd).

## GDD §8.4: speed above max * 1.3 or a jump above 50 m without a reason is a violation.
const MAX_SPEED_FACTOR := 1.3
const TELEPORT_DIST := 50.0
const MAX_VIOLATIONS := 5


var code := ""
var state: int = NetProtocol.RoomState.LOBBY
var map_id := ""
var host_slot := -1
var slots: Array[Slot] = []
var closed := false
var max_players := NetProtocol.MAX_PLAYERS
var roster_dirty := true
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
	roster_dirty = true
	return true


## {"accepted": bool, "correction": NetCarState or null, "kick": bool}
func on_state(peer_id: int, st: NetCarState, now_ms: int) -> Dictionary:
	var s := find_by_peer(peer_id)
	if s == null or state != NetProtocol.RoomState.DRIVING:
		return {"accepted": false}
	if s.last_state != null and not NetCarState.seq_newer(st.seq, s.last_state.seq) and not st.has_flag(NetProtocol.Flag.TELEPORT):
		return {"accepted": false}
	var violation := st.speed_kmh > s.top_speed_kmh * MAX_SPEED_FACTOR
	if s.last_state != null and not st.has_flag(NetProtocol.Flag.TELEPORT):
		var dt := maxf(0.0, float(now_ms - s.last_state_ms) / 1000.0)
		var allowed := TELEPORT_DIST + s.top_speed_kmh / 3.6 * MAX_SPEED_FACTOR * dt
		if st.position.distance_to(s.last_state.position) > allowed:
			violation = true
	if violation:
		s.violations += 1
		return {"accepted": false, "correction": s.last_state, "kick": s.violations >= MAX_VIOLATIONS}
	s.last_state = st
	s.last_state_ms = now_ms
	return {"accepted": true}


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
func snapshot_entries(exclude_slot: int) -> Array:
	var out := []
	for s in slots:
		if s.id != exclude_slot and s.last_state != null:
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
