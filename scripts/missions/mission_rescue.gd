class_name MissionRescue
extends Mission
## Rescue (GDD §1 "Буксир", §8.2): a broken car waits somewhere; a player stops next to
## it (within 7 m, slower than 10 km/h for 1 s) to hook the tow rope, then drives it to the
## workshop (the last checkpoint). Faster than the rope allows (70 km/h, 90 for off-road
## cars) or a hard hit breaks the rope: the car stays where it is. More than 3 breaks or
## the time limit = fail. The server keeps where the broken car is; clients draw it.

const HOOK_DIST := 7.0
const HOOK_KMH := 10.0
const HOOK_MS := 1000
const ROPE := 6.0
const MAX_BREAKS := 3
const ROPE_KMH := 70.0
const ROPE_KMH_OFFROAD := 90.0
const IMPACT_KMH := 20.0

var wreck := Vector3.ZERO
var tower := "" # identity of the tow car, "" = lying
var breaks := 0
var delivered := false
var _hook_ms := 0
var _last_v := {} # identity -> m/s
var _last_ms := {}


func _mode_reset() -> void:
	wreck = def.wreck_pos
	tower = ""
	breaks = 0
	delivered = false
	_hook_ms = 0
	for m in members:
		m.next_cp = 0
		m.finished = false


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	var t0 := int(_last_ms.get(m.identity, -1))
	var dt := elapsed_ms - t0
	if t0 >= 0 and dt > 0:
		var v := prev.distance_to(pos) / (float(dt) / 1000.0)
		var drop := (float(_last_v.get(m.identity, 0.0)) - v) * 3.6
		_last_v[m.identity] = v
		if tower == m.identity:
			var limit := ROPE_KMH_OFFROAD if _offroad_car(m) else ROPE_KMH
			if v * 3.6 > limit + 5.0 or (dt <= 250 and drop > IMPACT_KMH):
				_break_rope(m)
				return
	if dt > 0 or t0 < 0:
		_last_ms[m.identity] = elapsed_ms
	if tower == m.identity:
		var back := (prev - pos)
		back.y = 0.0
		var dir := back.normalized() if back.length() > 0.05 else (wreck - pos).normalized()
		var target := pos + dir * ROPE
		target.y = pos.y
		if wreck.distance_to(target) > 0.5:
			wreck = wreck.lerp(target, 0.6)
			dirty = true
		var dest := def.checkpoints[def.checkpoints.size() - 1]
		if passes(prev, pos, dest.pos, dest.radius) and _try_credit(m, pos):
			delivered = true
			for o in members:
				o.next_cp = def.checkpoints.size()
				o.finished = true
				o.finish_ms = elapsed_ms
			dirty = true


func _mode_tick(dt: int, connected: Array[Member]) -> void:
	if tower != "" or delivered:
		return
	var hooking: Member = null
	for m in connected:
		var s := room.find_by_identity(m.identity)
		if s != null and s.last_state != null and s.last_state.position.distance_to(wreck) < HOOK_DIST \
				and s.last_state.speed_kmh < HOOK_KMH:
			hooking = m
	_hook_ms = _hook_ms + dt if hooking != null else 0
	if hooking != null and _hook_ms >= HOOK_MS:
		tower = hooking.identity
		_hook_ms = 0
		_last_ms.erase(hooking.identity)
		_emit(Ev.TOW_ATTACHED, hooking.slot_id, breaks)
		dirty = true


func _break_rope(m: Member) -> void:
	tower = ""
	breaks += 1
	_emit(Ev.TOW_BROKEN, m.slot_id, breaks)
	dirty = true
	if breaks > MAX_BREAKS:
		_finish(Outcome.FAIL_TEAM)


func _offroad_car(m: Member) -> bool:
	var s := room.find_by_identity(m.identity)
	var d := VehicleRegistry.get_def(s.car_id) if s != null else null
	return d != null and d.category == "offroad"


func _mode_success(_connected: Array[Member]) -> bool:
	return delivered


func _mode_progress(_m: Member) -> float:
	return 1.0 if delivered else (0.5 if tower != "" else 0.0)


func _mode_care(m: Member) -> float:
	return clampf(Rewards.care_score(m.resets) - 0.2 * float(breaks), 0.0, 1.0)


func _mode_obj() -> Vector3:
	return wreck


func _mode_obj_slot() -> int:
	if tower == "":
		return 255
	var s := room.find_by_identity(tower)
	return s.id if s != null else 255
