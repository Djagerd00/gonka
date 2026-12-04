class_name VehicleModel
extends RefCounted
## Longitudinal model of a car (engine, drag, rev limiter, nitro).
## Physics constants are solved from the GDD table (top speed, 0-100) so every
## car meets its numbers on flat asphalt. Mirrors tools/sim/vehicle_model_ref.py —
## keep both in sync (the reference is what the constants were tuned with).

const G := 9.81
const KMH := 1.0 / 3.6
const V100 := 100.0 / 3.6
## Launch force cap = mass * LAUNCH_FACTOR * (average 0-100 acceleration).
const LAUNCH_FACTOR := 1.45
## Drag is sized so that without the limiter the car would reach 1.06 * v_top.
const NATURAL_TOP_FACTOR := 1.06
## Drive force fades to zero over the last 4% before v_lim.
const LIMITER_BAND := 0.04
const LIMITER_OVER := 1.03
const ROLL_COEF := 0.012
const NITRO_FORCE := 1.3
const NITRO_TOP := 1.09
## Extra normal load at top speed, as a share of weight.
const DOWNFORCE_AT_TOP := 0.25
const SOLVER_DT := 1.0 / 60.0

static var _cache: Dictionary = {}

var mass := 1200.0
var v_top := 44.0 # m/s, after tuning
var t100 := 9.0 # s, after tuning
var f_max := 5000.0 # N
var v_lim := 45.0 # m/s
var power := 60000.0 # W
var c_drag := 0.5 # N / (m/s)^2
var c_downforce := 0.0 # N / (m/s)^2


## tuning: {"engine": 0..5, "transmission": 0..5, "bias": -1..1, "tyre": "road"} (GDD §6.5).
## bias is the transmission slider: +1 = acceleration (+5 %, top -3 %), -1 = top speed.
static func create(def: VehicleDef, tuning: Dictionary = {}) -> VehicleModel:
	var engine_lvl: int = clampi(int(tuning.get("engine", 0)), 0, 5)
	var trans_lvl: int = clampi(int(tuning.get("transmission", 0)), 0, 5)
	var bias: float = clampf(float(tuning.get("bias", 0.0)), -1.0, 1.0)
	var tyre_bonus_kmh: float = 0.0
	if tuning.has("tyre"):
		tyre_bonus_kmh = SurfaceGrip.tyre_top_speed_bonus_kmh(String(tuning["tyre"]))
	var key := "%s|%.1f|%.1f|%.2f|%d|%d|%.1f|%.2f" % [def.id, def.mass_kg, def.top_speed_kph, def.accel_0_100_s,
		engine_lvl, trans_lvl, tyre_bonus_kmh, bias]
	if _cache.has(key):
		var cached: VehicleModel = _cache[key]
		return cached
	var m := VehicleModel.new()
	m.setup(def.mass_kg, def.top_speed_kph + tyre_bonus_kmh, def.accel_0_100_s,
		1.0 + 0.04 * engine_lvl, (1.0 + 0.02 * engine_lvl) * (1.0 - 0.03 * bias), (1.0 + 0.03 * trans_lvl) * (1.0 + 0.05 * bias))
	_cache[key] = m
	return m


func setup(p_mass: float, top_kmh: float, p_t100: float, power_mult: float = 1.0,
		top_mult: float = 1.0, accel_mult: float = 1.0) -> void:
	mass = p_mass
	v_top = top_kmh * KMH * top_mult
	t100 = p_t100 / accel_mult
	f_max = mass * LAUNCH_FACTOR * (V100 / t100)
	v_lim = v_top * LIMITER_OVER
	power = _solve_power() * power_mult
	var vn := v_top * NATURAL_TOP_FACTOR
	c_drag = maxf(0.0, (power / vn - ROLL_COEF * mass * G) / (vn * vn))
	c_downforce = DOWNFORCE_AT_TOP * mass * G / (v_top * v_top)


static func limiter(v: float, limit: float) -> float:
	return clampf((limit - v) / (LIMITER_BAND * limit), 0.0, 1.0)


## Forward drive force (N) at speed v >= 0.
func drive_force(v: float, throttle: float, nitro: bool = false) -> float:
	var p := power * (NITRO_FORCE if nitro else 1.0)
	var fm := f_max * (NITRO_FORCE if nitro else 1.0)
	var vl := v_lim * (NITRO_TOP if nitro else 1.0)
	var f := minf(fm, p / maxf(v, 1.0))
	return f * throttle * limiter(v, vl)


func aero_drag(v: float) -> float:
	return c_drag * v * absf(v)


func rolling_resistance(v: float) -> float:
	return ROLL_COEF * mass * G * minf(1.0, absf(v) / 0.5)


## Straight-line acceleration on flat ground (no tyre slip): {"t100": s, "v_max_kmh": , "t95": s}.
func simulate_straight(seconds: float = 60.0) -> Dictionary:
	var v := 0.0
	var t := 0.0
	var t_100 := -1.0
	var t_95 := -1.0
	var v_max := 0.0
	while t < seconds:
		var a := (drive_force(v, 1.0) - aero_drag(v) - rolling_resistance(v)) / mass
		v += a * SOLVER_DT
		t += SOLVER_DT
		v_max = maxf(v_max, v)
		if t_100 < 0.0 and v >= V100:
			t_100 = t
		if t_95 < 0.0 and v >= 0.95 * v_top:
			t_95 = t
	return {"t100": t_100, "v_max_kmh": v_max / KMH, "t95": t_95}


func _t100_for_power(p: float) -> float:
	var vn := v_top * NATURAL_TOP_FACTOR
	var cd := maxf(0.0, (p / vn - ROLL_COEF * mass * G) / (vn * vn))
	var v := 0.0
	var t := 0.0
	while v < V100 and t < 60.0:
		var f := minf(f_max, p / maxf(v, 1.0)) * limiter(v, v_lim)
		var a := (f - cd * v * v - ROLL_COEF * mass * G * minf(1.0, v / 0.5)) / mass
		v += a * SOLVER_DT
		t += SOLVER_DT
	return t


## Bisection for the power that gives the target 0-100 time. Above f_max * V100
## extra power no longer helps (force cap), while drag sized from power grows,
## so t100(P) is monotonic only below that bound.
func _solve_power() -> float:
	var lo := 1000.0
	var hi := f_max * V100
	for _i in 40:
		var mid := 0.5 * (lo + hi)
		if _t100_for_power(mid) > t100:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)
