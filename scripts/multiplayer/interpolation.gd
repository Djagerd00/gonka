class_name NetInterpolator
extends RefCounted
## Snapshot buffer for one remote car (GDD §13.4): draw 100 ms in the past,
## interpolate between snapshots, extrapolate up to 250 ms when the buffer runs
## dry, then freeze (the HUD shows "connection"). Times are server milliseconds.
## Checked against jitter and loss in tests/test_net_sim.gd.

enum Mode { NONE, INTERPOLATE, EXTRAPOLATE, FROZEN }

const MAX_BUFFER := 40
const EXTRAPOLATE_MS := 250.0

var _times: Array[float] = []
var _states: Array[NetCarState] = []


func push(t_ms: float, s: NetCarState) -> void:
	if not _times.is_empty() and t_ms <= _times[_times.size() - 1]:
		return # late or duplicate packet
	_times.append(t_ms)
	_states.append(s)
	while _times.size() > MAX_BUFFER:
		_times.pop_front()
		_states.pop_front()


func clear() -> void:
	_times.clear()
	_states.clear()


func is_empty() -> bool:
	return _times.is_empty()


func latest() -> NetCarState:
	return null if _states.is_empty() else _states[_states.size() - 1]


func latest_time() -> float:
	return -INF if _times.is_empty() else _times[_times.size() - 1]


## {"mode", "position", "yaw", "pitch", "roll", "speed_kmh", "steer", "flags"}
func sample(t_ms: float) -> Dictionary:
	var n := _times.size()
	if n == 0:
		return {"mode": Mode.NONE}
	if t_ms <= _times[0]:
		return _pack(_states[0], Mode.INTERPOLATE)
	if t_ms >= _times[n - 1]:
		var last := _states[n - 1]
		var dt := t_ms - _times[n - 1]
		var cap := minf(dt, EXTRAPOLATE_MS) / 1000.0
		var sign_dir := -1.0 if last.has_flag(NetProtocol.Flag.REVERSE) else 1.0
		var out := _pack(last, Mode.EXTRAPOLATE if dt <= EXTRAPOLATE_MS else Mode.FROZEN)
		out["position"] = last.position + last.forward() * sign_dir * (last.speed_kmh / 3.6) * cap
		return out
	var i := n - 2
	while i > 0 and _times[i] > t_ms:
		i -= 1
	var a := _states[i]
	var b := _states[i + 1]
	if b.has_flag(NetProtocol.Flag.TELEPORT):
		return _pack(a, Mode.INTERPOLATE) # respawn: no sliding across the map, snap at b
	var k := clampf((t_ms - _times[i]) / maxf(_times[i + 1] - _times[i], 0.001), 0.0, 1.0)
	return {
		"mode": Mode.INTERPOLATE,
		"position": a.position.lerp(b.position, k),
		"yaw": lerp_angle(a.yaw, b.yaw, k),
		"pitch": lerpf(a.pitch, b.pitch, k),
		"roll": lerp_angle(a.roll, b.roll, k),
		"speed_kmh": lerpf(a.speed_kmh, b.speed_kmh, k),
		"steer": lerpf(a.steer, b.steer, k),
		"flags": b.flags,
	}


## Drops snapshots that are older than `t_ms - keep_ms`, keeping at least two.
func trim(t_ms: float, keep_ms: float = 1000.0) -> void:
	while _times.size() > 2 and _times[1] < t_ms - keep_ms:
		_times.pop_front()
		_states.pop_front()


static func _pack(s: NetCarState, mode: int) -> Dictionary:
	return {
		"mode": mode,
		"position": s.position,
		"yaw": s.yaw,
		"pitch": s.pitch,
		"roll": s.roll,
		"speed_kmh": s.speed_kmh,
		"steer": s.steer,
		"flags": s.flags,
	}
