class_name RacerAI
extends RefCounted
## NPC racer of a Circuit (GDD §9.2): follows the racing line (the road centre) by
## distance; target speed = skill x top speed, capped by what the next 50 m of corners
## allow (lateral 8.5 m/s^2 x surface grip x skill); every so often a mistake (half speed for 1.5 s);
## "rubber band" limited to ±8 % so the race stays fair. Runs on the server.

const A_LAT := 8.5
const ACCEL := 5.5
const BRAKE := 9.0
const LOOK := 50.0
const RUBBER := 0.08
const RUBBER_GAP := 80.0

var name := ""
var line: RoadIndex.RoadLine
var d := 0.0 # distance driven (unwrapped)
var v := 0.0
var top := 50.0 # m/s
var skill := 0.9
var aggression := 0.3
var mistake_every := 40.0 # s
var lateral := 0.0
var finish_ms := 0
var _mistake_left := 0.0
var _next_mistake := 0.0
var _vmax: PackedFloat32Array
var _rng := RandomNumberGenerator.new()


static func create(p_line: RoadIndex.RoadLine, start_d: float, p_name: String, p_skill: float, top_kmh: float,
		seed: int, grip: float = 1.0) -> RacerAI:
	var r := RacerAI.new()
	r.line = p_line
	r.d = start_d
	r.name = p_name
	r.skill = p_skill
	r.top = top_kmh / 3.6
	r._rng.seed = seed
	r.aggression = r._rng.randf_range(0.0, 1.0)
	r.mistake_every = r._rng.randf_range(25.0, 60.0)
	r._next_mistake = r.mistake_every
	r._vmax = corner_speeds(p_line, grip)
	return r


## Max corner speed (m/s) per road sample from the heading change over ±6 m.
static func corner_speeds(p_line: RoadIndex.RoadLine, grip: float = 1.0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := p_line.samples.size()
	out.resize(n)
	var step := p_line.length / float(n if p_line.closed else n - 1)
	for i in n:
		var dd := float(i) * step
		var h1 := p_line.heading_at(dd - 6.0)
		var h2 := p_line.heading_at(dd + 6.0)
		var ang := absf(h1.signed_angle_to(h2, Vector3.UP))
		var radius := 12.0 / maxf(ang, 0.001)
		out[i] = sqrt(A_LAT * grip * radius)
	return out


## One step; best_human_d = distance of the leading player (rubber band reference).
func step(dt: float, best_human_d: float) -> void:
	var target := top * skill
	var i0 := line.index_at(d)
	var n := _vmax.size()
	var ahead := ceili(LOOK / maxf(line.length / float(n), 0.5))
	for k in ahead:
		target = minf(target, _vmax[(i0 + k) % n] * skill)
	if best_human_d > -INF:
		var gap := d - best_human_d
		if gap > RUBBER_GAP:
			target *= 1.0 - RUBBER
		elif gap < -RUBBER_GAP:
			target *= 1.0 + RUBBER
	_next_mistake -= dt
	if _next_mistake <= 0.0:
		_next_mistake = mistake_every * _rng.randf_range(0.7, 1.3)
		_mistake_left = 1.5
	if _mistake_left > 0.0:
		_mistake_left -= dt
		target *= 0.5
	if v < target:
		v = minf(target, v + ACCEL * dt)
	else:
		v = maxf(target, v - BRAKE * dt)
	d += v * dt
