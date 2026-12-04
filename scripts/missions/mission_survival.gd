class_name MissionSurvival
extends MissionSprint
## Survival Drive (GDD §8.2, P2, M9): 2-4 players drive the route to the safe zone while
## interceptor drones chase them. A drone within CATCH_RADIUS for CATCH_MS (sum, it
## slowly forgives) catches the player; the run fails when every connected player is
## caught, succeeds when every one who is not caught reached the safe zone.
## Drones fly (no road, no terrain on the server): straight at the nearest free player,
## limited speed and acceleration, released one by one after a head start.

const CATCH_RADIUS := 7.0
const CATCH_MS := 3000
const STATE_MS := 250

var chasers: Array[Dictionary] = [] # {"pos": Vector3, "vel": Vector3, "release_ms": int}
var _acc := 0


func _mode_reset() -> void:
	super._mode_reset()
	chasers.clear()
	for m in members:
		m.extra["caught"] = false
		m.extra["caught_ms"] = 0
	var count := clampi(int(def.params.get("chasers", party_size + 1)), 1, 5)
	var head := int(def.params.get("head_start_ms", 5000))
	var back := -def.start_heading.normalized()
	var side := back.cross(Vector3.UP).normalized()
	for k in count:
		var off := float(k - (count - 1) * 0.5) * 12.0
		chasers.append({
			"pos": def.start_pos + back * float(def.params.get("spawn_back", 140.0)) + side * off,
			"vel": Vector3.ZERO, "release_ms": head + k * int(def.params.get("release_every_ms", 6000)),
		})


func _mode_tick(dt: int, connected: Array[Member]) -> void:
	var sec := float(dt) / 1000.0
	var top := float(def.params.get("chaser_top", 31.0))
	var accel := float(def.params.get("chaser_accel", 6.0))
	var targets := {} # member -> position
	for m in connected:
		if not m.finished and not bool(m.extra.get("caught", false)):
			var s := room.find_by_identity(m.identity)
			if s != null and s.last_state != null:
				targets[m] = s.last_state.position
	for c in chasers:
		if elapsed_ms < int(c["release_ms"]):
			continue
		if elapsed_ms - dt < int(c["release_ms"]):
			_emit(Ev.CHASE, 255, chasers.find(c))
		var pos: Vector3 = c["pos"]
		var best := INF
		var goal := pos
		for m: Member in targets:
			var p: Vector3 = targets[m]
			var dd := _flat(p - pos).length()
			if dd < best:
				best = dd
				goal = p
		var want := _flat(goal - pos)
		var desired := want.normalized() * top if want.length() > 1.0 else Vector3.ZERO
		var vel: Vector3 = c["vel"]
		vel = vel.move_toward(desired, accel * sec)
		c["vel"] = vel
		c["pos"] = pos + vel * sec
	for m: Member in targets:
		var p: Vector3 = targets[m]
		var near := false
		for c in chasers:
			if elapsed_ms >= int(c["release_ms"]) and _flat(p - (c["pos"] as Vector3)).length() <= CATCH_RADIUS:
				near = true
				break
		var ms := int(m.extra.get("caught_ms", 0))
		ms = ms + dt if near else maxi(0, ms - dt / 2)
		m.extra["caught_ms"] = ms
		if ms >= CATCH_MS:
			m.extra["caught"] = true
			_emit(Ev.CAUGHT, m.slot_id, 0)
			dirty = true
	var free := 0
	for m in connected:
		if not bool(m.extra.get("caught", false)):
			free += 1
	if not connected.is_empty() and free == 0:
		_finish(Outcome.FAIL_CAUGHT)
		return
	_acc += dt
	if _acc >= STATE_MS:
		_acc = 0
		dirty = true


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	if bool(m.extra.get("caught", false)):
		return
	super._mode_on_state(m, prev, pos)


func _mode_success(connected: Array[Member]) -> bool:
	if connected.is_empty():
		return false
	var any := false
	for m in connected:
		if bool(m.extra.get("caught", false)):
			continue
		if not m.finished:
			return false
		any = true
	return any


func _mode_chasers() -> Array:
	var out := []
	for c in chasers:
		if elapsed_ms >= int(c["release_ms"]) or phase != Phase.RUNNING:
			out.append(c["pos"])
	return out


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)
