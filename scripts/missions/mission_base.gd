class_name Mission
extends RefCounted
## One run of a mission on the server (GDD §8.1): state machine
## IDLE → LOBBY (waiting for players in the start zone) → COUNTDOWN (3 s) → RUNNING →
## FINISHING (rewards are being saved) → RESULTS → CLEANUP.
## Pure logic over a NetRoom: no sockets, so tests drive it directly. The server reads
## the outputs (events, teleports, reward_jobs, results) after every call.
## Mode rules live in subclasses: MissionSprint, MissionCheckpointRally.
##
## Anti-cheat (GDD §8.4): only accepted car states count (NetRoom already checked
## speed, jumps and teleports); a checkpoint counts only if the car was inside it and
## at least |Δpos| / (top_speed × 1.15) passed since that player's previous checkpoint.
## A player who breaks that rule is out of the run without a reward.

enum Phase { IDLE = 0, LOBBY = 1, COUNTDOWN = 2, RUNNING = 3, FINISHING = 4, RESULTS = 5, CLEANUP = 6 }
enum Outcome { NONE = 0, SUCCESS = 1, FAIL_TIME = 2, FAIL_TEAM = 3, FAIL_CAUGHT = 4 }
enum Ev {
	CHECKPOINT = 1, FINISHED = 2, GO = 3, REJECTED = 4, PAIRED = 5,
	PAUSED = 6, RESUMED = 7, ABORTED = 8, DROPPED = 9, CARGO_BROKEN = 10, LAP = 11,
	CONVOY_WARN = 12, TOW_ATTACHED = 13, TOW_BROKEN = 14, RECORD = 15, CAUGHT = 16, CHASE = 17,
}
## Player bits in the state message.
enum Bit { IN_TEAM = 1, IN_ZONE = 2, FINISHED = 4, DROPPED = 8, IN_PAIR = 16, REJECTED = 32, CAUGHT = 64 }
## Result row status.
enum Status { OK = 0, DNF = 1, QUIT = 2, REJECTED = 3, BROKEN = 4 }

const COUNTDOWN_MS := 3000
const LOBBY_HOLD_MS := 1000 # everyone stopped in the zone for 1 s starts the countdown
const LOBBY_SLOW_KMH := 15.0
const PAUSE_MAX_MS := 60000 # GDD §8.1: wait 60 s for a reconnect, then FAILED_TEAM
const FINISHING_MAX_MS := 8000 # longest wait for the lobby to save rewards
const RESULTS_MS := 30000
const SAMPLE_MS := 200 # teamwork / off-road sampling period
const NEAR_DIST := 40.0 # GDD §8.3 teamwork: within 40 m of a partner
const OFFROAD_MARGIN := 3.0 # metres beyond the road edge before it counts as a shortcut
const MIN_TIME_FACTOR := 1.15 # GDD §8.4
const ZONE_HEIGHT := 6.0

var def: MissionDef
var room: NetRoom
var roads: RoadIndex
var run_id := 0
## Unique per run across servers and restarts; part of the reward nonce.
var uid := ""
var phase: int = Phase.LOBBY
var outcome: int = Outcome.NONE
## Reached COUNTDOWN at least once (the director disarms start zones after such runs).
var started := false
var members: Array[Member] = []
var party_size := 0
var elapsed_ms := 0 # running time without pauses
var countdown_left_ms := 0
var paused := false
var pause_ms := 0
var dirty := true
## Outputs, drained by the server after each call.
var events: Array[Dictionary] = []
var teleports: Array[Dictionary] = [] # {"slot": int, "xf": Transform3D}
var reward_jobs: Array[Dictionary] = []
var results := {}
var results_dirty := false

var _last_tick_ms := -1
var _phase_ms := 0 # time spent in the current phase
var _lobby_hold_ms := 0
var _zone_slots: Array[int] = []
var _sample_acc := 0
var _pending_jobs := {} # nonce -> member identity


class Member:
	var identity := ""
	var slot_id := -1
	var nickname := ""
	var profile_id := ""
	var top_mps := 50.0
	var grid := 0
	var next_cp := 0 # sprint: own progress
	var finished := false
	var finish_ms := 0
	var dropped := false
	var quit := false
	var rejected := false
	var last_credit_ms := 0
	var last_credit_pos := Vector3.ZERO
	var resets := 0
	var near_ms := 0
	var sampled_ms := 0
	var offroad_ms := 0
	var meters := 0.0
	var paired_taken := 0
	var retry := false
	var dismissed := false
	## Mode-specific values (delivery cargo, circuit lap...).
	var extra := {}
	var reward := {}
	var applied := {}


func _init(p_def: MissionDef, p_room: NetRoom, p_roads: RoadIndex, p_run_id: int) -> void:
	def = p_def
	room = p_room
	roads = p_roads
	run_id = p_run_id
	uid = "%d-%s" % [int(Time.get_unix_time_from_system()), Crypto.new().generate_random_bytes(4).hex_encode()]


# --- inputs ----------------------------------------------------------------------

## Called every server frame with the mission clock (ms).
func tick(now_ms: int) -> void:
	var dt := 0 if _last_tick_ms < 0 else maxi(0, now_ms - _last_tick_ms)
	_last_tick_ms = now_ms
	_phase_ms += dt
	match phase:
		Phase.LOBBY:
			_tick_lobby(dt)
		Phase.COUNTDOWN:
			_tick_countdown(dt)
		Phase.RUNNING:
			_tick_running(dt)
		Phase.FINISHING:
			if _pending_jobs.is_empty() or _phase_ms >= FINISHING_MAX_MS:
				_enter_results()
		Phase.RESULTS:
			_tick_results()


## A car state accepted by NetRoom. `prev` = the previous accepted position,
## `reset` = the player respawned on the road (not a server teleport).
func on_state(slot_id: int, prev: Vector3, st: NetCarState, reset: bool) -> void:
	var m := member_by_slot(slot_id)
	if m == null or phase != Phase.RUNNING or m.dropped:
		return
	if reset:
		m.resets += 1
		dirty = true
	elif not paused:
		m.meters += minf(prev.distance_to(st.position), 60.0)
	if paused:
		return
	_mode_on_state(m, prev, st.position)


## Player commands from the results screen / pause menu (NetProtocol.MissionCmd).
func on_command(slot_id: int, cmd: int) -> void:
	var m := member_by_slot(slot_id)
	if m == null:
		return
	match cmd:
		NetProtocol.MissionCmd.QUIT:
			if phase == Phase.COUNTDOWN or phase == Phase.RUNNING:
				m.quit = true
				_drop(m)
		NetProtocol.MissionCmd.RETRY:
			if phase == Phase.RESULTS:
				m.retry = true
				dirty = true
		NetProtocol.MissionCmd.DISMISS:
			if phase == Phase.RESULTS:
				m.dismissed = true
				dirty = true


## The server reports the lobby's answer for one reward job (or a local result).
## result: {"saved": bool, "credits", "xp", "rep", "farm", "level", "xp_now", "xp_next",
##          "credits_total", "level_up"}.
func reward_done(nonce: String, result: Dictionary) -> void:
	if not _pending_jobs.has(nonce):
		return
	var identity: String = _pending_jobs[nonce]
	_pending_jobs.erase(nonce)
	for m in members:
		if m.identity == identity:
			m.applied = result


# --- queries ---------------------------------------------------------------------

func member_by_slot(slot_id: int) -> Member:
	for m in members:
		var s := room.find_by_identity(m.identity)
		if s != null and s.id == slot_id:
			return m
	return null


func is_active() -> bool:
	return phase != Phase.CLEANUP


## Whether `slot_id` currently is in the start zone (LOBBY).
func in_zone(slot_id: int) -> bool:
	return _zone_slots.has(slot_id)


func progress_of(m: Member) -> float:
	return float(m.next_cp) / float(maxi(def.checkpoints.size(), 1))


## State for the wire (NetProtocol.mission_state).
func state() -> Dictionary:
	var players := []
	var seen := {}
	for m in members:
		var s := room.find_by_identity(m.identity)
		var sid := s.id if s != null else m.slot_id
		seen[sid] = true
		var bits := Bit.IN_TEAM
		if _zone_slots.has(sid):
			bits |= Bit.IN_ZONE
		if m.finished:
			bits |= Bit.FINISHED
		if m.dropped:
			bits |= Bit.DROPPED
		if m.rejected:
			bits |= Bit.REJECTED
		if _mode_in_pair(m):
			bits |= Bit.IN_PAIR
		if bool(m.extra.get("caught", false)):
			bits |= Bit.CAUGHT
		players.append({"slot": sid, "next": m.next_cp, "bits": bits, "finish_ms": m.finish_ms, "cargo": _mode_cargo(m)})
	for sid in _zone_slots:
		if not seen.has(sid):
			players.append({"slot": sid, "next": 0, "bits": Bit.IN_ZONE, "finish_ms": 0})
	return {
		"phase": phase, "mission_id": def.id, "run_id": run_id, "elapsed_ms": elapsed_ms,
		"countdown_ms": countdown_left_ms, "paused": paused, "pause_left_ms": maxi(0, PAUSE_MAX_MS - pause_ms),
		"team_next": _mode_team_next(), "paired_hold_ms": _mode_hold_ms(), "outcome": outcome, "players": players,
		"obj": _mode_obj(), "obj_slot": _mode_obj_slot(), "racers": _mode_racers(), "chasers": _mode_chasers(),
	}


# --- phases ----------------------------------------------------------------------

func _tick_lobby(dt: int) -> void:
	var zone := _slots_in_zone()
	if zone != _zone_slots:
		_zone_slots = zone
		dirty = true
	if zone.is_empty():
		phase = Phase.CLEANUP # nobody waits at the start any more
		dirty = true
		return
	var connected := room.connected_count()
	var ok := zone.size() == connected and zone.size() >= def.min_players and zone.size() <= def.max_players
	if ok:
		for sid in zone:
			var s := room.find_slot(sid)
			if s.last_state == null or s.last_state.speed_kmh > LOBBY_SLOW_KMH:
				ok = false
				break
	_lobby_hold_ms = _lobby_hold_ms + dt if ok else 0
	if _lobby_hold_ms >= LOBBY_HOLD_MS:
		_start_countdown(zone)


## Team = everyone in the zone; teleport them onto the start grid (server-issued).
func _start_countdown(slot_ids: Array[int]) -> void:
	members.clear()
	var i := 0
	for sid in slot_ids:
		var s := room.find_slot(sid)
		if s == null:
			continue
		var m := Member.new()
		m.identity = s.identity
		m.slot_id = s.id
		m.nickname = s.nickname
		m.profile_id = s.identity.substr(2) if s.identity.begins_with("p:") else ""
		m.top_mps = s.top_speed_kmh / 3.6
		m.grid = i
		members.append(m)
		i += 1
	_restart_countdown()


func _restart_countdown() -> void:
	started = true
	party_size = members.size()
	phase = Phase.COUNTDOWN
	_phase_ms = 0
	countdown_left_ms = COUNTDOWN_MS
	elapsed_ms = 0
	outcome = Outcome.NONE
	paused = false
	pause_ms = 0
	results = {}
	reward_jobs.clear()
	_pending_jobs.clear()
	_mode_reset()
	for m in members:
		var xf: Transform3D = def.grid[mini(m.grid, def.grid.size() - 1)]
		m.last_credit_pos = xf.origin
		teleports.append({"slot": m.slot_id, "xf": xf})
	dirty = true


func _tick_countdown(_dt: int) -> void:
	# Someone dropped, quit or left before the start: back to waiting in the zone.
	for m in members:
		var s := room.find_by_identity(m.identity)
		if m.dropped or s == null or not s.connected():
			_emit(Ev.ABORTED, m.slot_id, 0)
			members.clear()
			phase = Phase.LOBBY
			_lobby_hold_ms = 0
			_phase_ms = 0
			countdown_left_ms = 0
			dirty = true
			return
	countdown_left_ms = maxi(0, COUNTDOWN_MS - _phase_ms)
	if countdown_left_ms == 0:
		phase = Phase.RUNNING
		_phase_ms = 0
		_sample_acc = 0
		for m in members:
			var s := room.find_by_identity(m.identity)
			if s.last_state != null:
				m.last_credit_pos = s.last_state.position
			m.last_credit_ms = 0
		_emit(Ev.GO, 255, 0)
		dirty = true


func _tick_running(dt: int) -> void:
	_refresh_members()
	if phase != Phase.RUNNING:
		return
	var connected := _connected_active()
	var need := maxi(def.min_players, 1)
	var should_pause := connected.size() < need
	if should_pause != paused:
		paused = should_pause
		_emit(Ev.PAUSED if paused else Ev.RESUMED, 255, 0)
		dirty = true
		if not paused:
			pause_ms = 0
	if paused:
		pause_ms += dt
		if pause_ms >= PAUSE_MAX_MS:
			_finish(Outcome.FAIL_TEAM)
		return
	elapsed_ms += dt
	_sample_acc += dt
	while _sample_acc >= SAMPLE_MS:
		_sample_acc -= SAMPLE_MS
		_sample(connected)
	_mode_tick(dt, connected)
	if phase != Phase.RUNNING:
		return
	if _mode_success(connected):
		_finish(Outcome.SUCCESS)
	elif elapsed_ms >= def.time_limit_ms():
		_finish(Outcome.FAIL_TIME)


## Members that left the room (LEAVE / ghost expired) are out of the run.
func _refresh_members() -> void:
	for m in members:
		if m.dropped:
			continue
		var s := room.find_by_identity(m.identity)
		if s == null:
			_drop(m)
		else:
			m.slot_id = s.id
	if phase == Phase.RUNNING and _active().size() < def.min_players:
		_finish(Outcome.FAIL_TEAM)


func _drop(m: Member) -> void:
	if m.dropped:
		return
	m.dropped = true
	_emit(Ev.DROPPED, m.slot_id, 0)
	dirty = true
	if phase == Phase.RUNNING and _active().size() < def.min_players:
		_finish(Outcome.FAIL_TEAM)


func _sample(connected: Array[Member]) -> void:
	for m in connected:
		var s := room.find_by_identity(m.identity)
		if s == null or s.last_state == null or m.finished:
			continue
		var p := s.last_state.position
		m.sampled_ms += SAMPLE_MS
		if roads != null and roads.off_road_distance(p) > OFFROAD_MARGIN:
			m.offroad_ms += SAMPLE_MS
		for o in connected:
			if o == m:
				continue
			var so := room.find_by_identity(o.identity)
			if so != null and so.last_state != null and so.last_state.position.distance_to(p) <= NEAR_DIST:
				m.near_ms += SAMPLE_MS
				break


## Checkpoint rule (GDD §8.4). Returns true if credited; false and drops the player
## if they got there faster than the car can go.
func _try_credit(m: Member, pos: Vector3) -> bool:
	var dt_s := float(elapsed_ms - m.last_credit_ms) / 1000.0
	var min_s := pos.distance_to(m.last_credit_pos) / (m.top_mps * MIN_TIME_FACTOR)
	if dt_s + 0.001 < min_s:
		Log.warn("missions", "%s: %s reached a checkpoint in %.2f s, minimum %.2f s — rejected" % [
			def.id, m.nickname, dt_s, min_s])
		m.rejected = true
		var s := room.find_by_identity(m.identity)
		if s != null:
			s.violations += 1
		_emit(Ev.REJECTED, m.slot_id, 0)
		_drop(m)
		return false
	m.last_credit_ms = elapsed_ms
	m.last_credit_pos = pos
	return true


## True if the segment prev→cur passes within `radius` of `center` (horizontal) and the
## height roughly matches.
static func passes(prev: Vector3, cur: Vector3, center: Vector3, radius: float) -> bool:
	if absf(cur.y - center.y) > ZONE_HEIGHT:
		return false
	var a := Vector2(prev.x, prev.z)
	var b := Vector2(cur.x, cur.z)
	var c := Vector2(center.x, center.z)
	var ab := b - a
	var t := 0.0
	if ab.length_squared() > 1e-6:
		t = clampf((c - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return (a + ab * t).distance_to(c) <= radius


func _finish(result: int) -> void:
	if phase != Phase.RUNNING:
		return
	outcome = result
	phase = Phase.FINISHING
	_phase_ms = 0
	dirty = true
	for m in members:
		m.reward = {}
		m.applied = {}
		if m.dropped:
			continue
		var success := outcome == Outcome.SUCCESS and (m.finished or def.is_rally())
		var q := quality_of(m)
		var r := Rewards.compute(def, q, party_size, success, _mode_progress(m))
		r["quality"] = q
		r["completed"] = success
		m.reward = r
		var nonce := "%s:%s:%d:%s" % [uid, room.code, run_id, m.identity]
		_pending_jobs[nonce] = m.identity
		reward_jobs.append({
			"nonce": nonce, "identity": m.identity, "profile_id": m.profile_id, "mission_id": def.id,
			"credits": int(r["credits"]), "xp": int(r["xp"]), "rep_type": String(r["rep_type"]),
			"rep": int(r["rep"]), "coop_rep": int(r["coop_rep"]), "completed": success,
			"time_ms": member_time_ms(m), "km": m.meters / 1000.0, "party_id": "%s:%d" % [room.code, run_id],
			"mode": def.type, "quality": float(r.get("quality", 0.0)), "party": party_size,
		})


func member_time_ms(m: Member) -> int:
	if def.is_rally():
		return elapsed_ms
	return m.finish_ms if m.finished else elapsed_ms


## {"time", "care", "teamwork", "route"} scores of one member (GDD §8.3).
func scores_of(m: Member) -> Dictionary:
	var sampled := float(maxi(m.sampled_ms, 1))
	var paired_total := 0
	for cp in def.checkpoints:
		if cp.paired:
			paired_total += 1
	var paired_frac := float(m.paired_taken) / float(paired_total) if paired_total > 0 else 0.0
	return {
		"time": Rewards.time_score(float(member_time_ms(m)) / 1000.0, def.gold_time_s, def.time_limit_s),
		"care": _mode_care(m),
		"teamwork": Rewards.teamwork_score(party_size, float(m.near_ms) / sampled, paired_frac),
		"route": _mode_route(m, float(m.offroad_ms) / sampled),
	}


func quality_of(m: Member) -> float:
	var s := scores_of(m)
	return Rewards.quality(float(s["time"]), float(s["care"]), float(s["teamwork"]), float(s["route"]))


func _enter_results() -> void:
	phase = Phase.RESULTS
	_phase_ms = 0
	dirty = true
	var rows := []
	for m in members:
		var status := Status.OK
		if m.rejected:
			status = Status.REJECTED
		elif bool(m.extra.get("broken", false)):
			status = Status.BROKEN
		elif m.quit or m.dropped:
			status = Status.QUIT
		elif not (m.finished or (def.is_rally() and outcome == Outcome.SUCCESS)):
			status = Status.DNF
		var s := scores_of(m)
		var r := m.reward
		var a := m.applied
		rows.append({
			"slot": m.slot_id, "nickname": m.nickname, "status": status, "time_ms": member_time_ms(m),
			"scores": [s["time"], s["care"], s["teamwork"], s["route"]],
			"quality": float(r.get("quality", 0.0)),
			# Without an answer from the lobby the computed reward is shown as "not saved".
			"credits": int(a.get("credits", r.get("credits", 0))), "xp": int(a.get("xp", r.get("xp", 0))),
			"rep": int(a.get("rep", r.get("rep", 0))), "farm": float(a.get("farm", 1.0)),
			"saved": bool(a.get("saved", false)), "level_up": bool(a.get("level_up", false)),
			"level": int(a.get("level", 0)), "credits_total": int(a.get("credits_total", 0)),
			"xp_now": int(a.get("xp_now", 0)), "xp_next": int(a.get("xp_next", 0)),
			"place": _mode_place(m), "record": bool(a.get("record", false)),
		})
	results = {
		"mission_id": def.id, "run_id": run_id, "outcome": outcome, "time_ms": elapsed_ms,
		"party": party_size, "rows": rows,
	}
	results_dirty = true


func _tick_results() -> void:
	var waiting := 0
	var retry := 0
	var connected := 0
	for m in members:
		var s := room.find_by_identity(m.identity)
		if s == null or not s.connected() or m.rejected:
			continue
		connected += 1
		if m.retry:
			retry += 1
		elif not m.dismissed:
			waiting += 1
	if connected >= def.min_players and connected > 0 and retry == connected:
		_retry()
		return
	# Everyone answered and not everyone wants a retry (or nobody is left): done.
	if _phase_ms >= RESULTS_MS or waiting == 0:
		phase = Phase.CLEANUP
		dirty = true


## Everyone voted "again": same team (those still here), back to the grid.
func _retry() -> void:
	var keep: Array[Member] = []
	var i := 0
	for m in members:
		var s := room.find_by_identity(m.identity)
		if s == null or not s.connected() or m.rejected:
			continue
		var n := Member.new()
		n.identity = m.identity
		n.slot_id = s.id
		n.nickname = m.nickname
		n.profile_id = m.profile_id
		n.top_mps = m.top_mps
		n.grid = i
		keep.append(n)
		i += 1
	members = keep
	run_id += 1
	_restart_countdown()


func _connected_active() -> Array[Member]:
	var out: Array[Member] = []
	for m in members:
		if m.dropped:
			continue
		var s := room.find_by_identity(m.identity)
		if s != null and s.connected():
			out.append(m)
	return out


func _active() -> Array[Member]:
	var out: Array[Member] = []
	for m in members:
		if not m.dropped:
			out.append(m)
	return out


func _slots_in_zone() -> Array[int]:
	var out: Array[int] = []
	for s in room.slots:
		if not s.connected() or s.last_state == null:
			continue
		var p := s.last_state.position
		var flat := Vector2(p.x - def.start_pos.x, p.z - def.start_pos.z).length()
		if flat <= def.start_radius and absf(p.y - def.start_pos.y) <= ZONE_HEIGHT:
			out.append(s.id)
	return out


func _emit(kind: int, slot_id: int, cp: int) -> void:
	events.append({"kind": kind, "slot": slot_id, "cp": cp, "ms": elapsed_ms})


# --- mode hooks (override) ----------------------------------------------------------

func _mode_reset() -> void:
	pass


func _mode_on_state(_m: Member, _prev: Vector3, _pos: Vector3) -> void:
	pass


func _mode_tick(_dt: int, _connected: Array[Member]) -> void:
	pass


func _mode_success(_connected: Array[Member]) -> bool:
	return false


func _mode_progress(m: Member) -> float:
	return progress_of(m)


func _mode_team_next() -> int:
	return 0


func _mode_hold_ms() -> int:
	return 0


func _mode_in_pair(_m: Member) -> bool:
	return false


func _mode_care(m: Member) -> float:
	return Rewards.care_score(m.resets)


## Cargo integrity 0..100 for the HUD (255 = no cargo).
func _mode_cargo(_m: Member) -> int:
	return 255


func _mode_route(_m: Member, offroad_fraction: float) -> float:
	return Rewards.route_score(offroad_fraction)


## A mission object to draw (rescue: the broken car), Vector3.INF = none.
func _mode_obj() -> Vector3:
	return Vector3.INF


## Slot that has the object (rescue: the tow car), 255 = nobody.
func _mode_obj_slot() -> int:
	return 255


## Survival chasers for the wire: world positions (y is ignored, M9).
func _mode_chasers() -> Array:
	return []


## NPC racers for the wire: [{"d": metres along the road, "v": m/s}] (circuit, M7).
func _mode_racers() -> Array:
	return []


## Finishing position (circuit), 0 = not ranked.
func _mode_place(_m: Member) -> int:
	return 0
