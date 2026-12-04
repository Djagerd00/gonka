class_name WeatherController
extends Node
## Time of day, weather and the zone palette on the client (GDD §5.2-5.3, M6): sun
## angle and colour from game hours, sky/fog blended between the zone palettes and
## night, fog density and rain/snow particles from the weather, grip via car.weather,
## headlights at night. Online the hours and weather come from the server (WORLD);
## offline the same WeatherCycle runs locally.

const UPDATE_S := 0.2
const ZONE_BLEND := 160.0 # metres over which zone palettes cross-fade

var env: Environment
var sun: DirectionalLight3D
var car: CarController
var net: NetClient
var forest_x := INF
var mountain_x := INF
var hours := 10.0
var weather := "clear"
var effective := "clear"
var _sky: ProceduralSkyMaterial
var _acc := 0.0
var _clock_s := 0.0
var _seed := 0
var _particles: CPUParticles3D
var _particle_kind := ""
var _headlight: SpotLight3D


func setup(p_env: Environment, p_sun: DirectionalLight3D, p_car: CarController, terrain: Dictionary, p_net: NetClient) -> void:
	env = p_env
	sun = p_sun
	car = p_car
	net = p_net
	_sky = env.sky.sky_material as ProceduralSkyMaterial
	for zd: Dictionary in terrain.get("zones", []):
		if String(zd["id"]) == "forest":
			forest_x = float(zd["x"])
		elif String(zd["id"]) == "mountain":
			mountain_x = float(zd["x"])
	_seed = int(Time.get_unix_time_from_system()) / 3600
	_apply()


func set_car(c: CarController) -> void:
	car = c
	if _headlight != null:
		_headlight.queue_free()
		_headlight = null


func _process(delta: float) -> void:
	_clock_s += delta
	_acc += delta
	if _particles != null and car != null and is_instance_valid(car):
		_particles.global_position = car.global_position + Vector3.UP * 12.0
	if _acc < UPDATE_S:
		return
	_acc = 0.0
	_apply()


func zone_weights(x: float) -> Vector3:
	var f := smoothstep(forest_x - ZONE_BLEND, forest_x + ZONE_BLEND, x) if forest_x < INF else 0.0
	var m := smoothstep(mountain_x - ZONE_BLEND, mountain_x + ZONE_BLEND, x) if mountain_x < INF else 0.0
	return Vector3(1.0 - f, f - m, m)


## 0 = full day, 1 = full night (dawn/dusk blend around 6:00 and 19:00).
static func night_amount(h: float) -> float:
	if h >= 7.0 and h <= 18.0:
		return 0.0
	if h <= 5.0 or h >= 20.0:
		return 1.0
	if h < 7.0:
		return 1.0 - (h - 5.0) / 2.0
	return (h - 18.0) / 2.0


func _apply() -> void:
	if net != null and net.is_online():
		hours = net.world_time_h
		weather = WeatherCycle.STATES[clampi(net.weather, 0, WeatherCycle.STATES.size() - 1)]
	else:
		hours = WeatherCycle.hours(_clock_s)
		weather = WeatherCycle.STATES[WeatherCycle.at(_clock_s, _seed)]
	var x := car.global_position.x if car != null and is_instance_valid(car) else 0.0
	var w := zone_weights(x)
	effective = WeatherCycle.effective(weather, w.z > 0.5)
	if car != null and is_instance_valid(car):
		car.weather = effective
	var pal := _blend(w)
	var night := night_amount(hours)
	var overcast := 0.35 if effective in ["cloudy", "rain", "fog", "snow"] else 0.0
	var np: Dictionary = ZoneEnvironment.PALETTES["night"]
	var grey := Color(0.55, 0.58, 0.62)
	_sky.sky_top_color = _mix(_mix(pal["sky_top"], grey, overcast), np["sky_top"], night)
	_sky.sky_horizon_color = _mix(_mix(pal["sky_horizon"], grey.lightened(0.2), overcast), np["sky_horizon"], night)
	_sky.ground_bottom_color = _mix(pal["ground_bottom"], np["ground_bottom"], night)
	_sky.ground_horizon_color = _mix(pal["ground_horizon"], np["ground_horizon"], night)
	env.fog_light_color = _mix(_mix(pal["fog"], grey, overcast), np["fog"], night)
	var fogs: Dictionary = WeatherCycle.config().get("fog_density", {})
	env.fog_density = float(fogs.get(effective, 0.008))
	env.ambient_light_energy = lerpf(float(pal["ambient_energy"]) * (1.0 - overcast * 0.4), float(np["ambient_energy"]), night)
	# Sun path: rises at 6, highest at 12-13, sets at 19; at night a dim "moon" from above.
	var day_t := clampf((hours - 6.0) / 13.0, 0.0, 1.0)
	var elev := sin(day_t * PI) * 62.0 + 8.0
	sun.rotation_degrees = Vector3(-elev if night < 1.0 else -60.0, -38.0 + (day_t - 0.5) * 120.0, 0.0)
	sun.light_color = _mix(_mix(pal["sun_color"], Color(1.0, 0.6, 0.35), clampf(1.0 - absf(day_t - 0.5) * 6.0, 0.0, 0.0) + _dawn(hours)), np["sun_color"], night)
	sun.light_energy = lerpf(float(pal["sun_energy"]) * (1.0 - overcast), float(np["sun_energy"]), night)
	_update_particles()
	_update_headlight(night > 0.4 or effective == "fog")


static func _dawn(h: float) -> float:
	return clampf(1.0 - absf(h - 6.5) / 1.5, 0.0, 1.0) * 0.6 + clampf(1.0 - absf(h - 18.5) / 1.5, 0.0, 1.0) * 0.6


func _blend(w: Vector3) -> Dictionary:
	var a: Dictionary = ZoneEnvironment.PALETTES["coastal"]
	var b: Dictionary = ZoneEnvironment.PALETTES["forest"]
	var c: Dictionary = ZoneEnvironment.PALETTES["mountain"]
	var out := {}
	for k: String in a:
		var va: Variant = a[k]
		if va is Color:
			out[k] = (va as Color) * w.x + (b[k] as Color) * w.y + (c[k] as Color) * w.z
		elif va is float:
			out[k] = float(va) * w.x + float(b[k]) * w.y + float(c[k]) * w.z
		else:
			out[k] = va
	return out


static func _mix(a: Color, b: Color, t: float) -> Color:
	return a.lerp(b, clampf(t, 0.0, 1.0))


func _update_particles() -> void:
	var kind := effective if effective == "rain" or effective == "snow" else ""
	var quality := String(Settings.get_value("graphics", "quality"))
	if quality == "low":
		kind = ""
	if kind == _particle_kind:
		return
	_particle_kind = kind
	if _particles != null:
		_particles.queue_free()
		_particles = null
	if kind == "":
		return
	_particles = CPUParticles3D.new()
	_particles.amount = 500 if kind == "rain" else 350
	_particles.lifetime = 1.2 if kind == "rain" else 4.0
	_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_particles.emission_box_extents = Vector3(22, 1, 22)
	_particles.direction = Vector3(0.1, -1, 0)
	_particles.spread = 4.0 if kind == "rain" else 25.0
	_particles.gravity = Vector3(0, -30 if kind == "rain" else -2, 0)
	_particles.initial_velocity_min = 14.0 if kind == "rain" else 1.0
	_particles.initial_velocity_max = 18.0 if kind == "rain" else 2.5
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.02, 0.5, 0.02) if kind == "rain" else Vector3(0.08, 0.08, 0.08)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.7, 0.78, 0.9, 0.55) if kind == "rain" else Color(1, 1, 1, 0.9)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.material = mat
	_particles.mesh = mesh
	_particles.local_coords = false
	add_child(_particles)


func _update_headlight(on: bool) -> void:
	if car == null or not is_instance_valid(car):
		return
	if on and _headlight == null:
		_headlight = SpotLight3D.new()
		_headlight.spot_range = 45.0
		_headlight.spot_angle = 32.0
		_headlight.light_energy = 3.0
		_headlight.light_color = Color(1.0, 0.95, 0.85)
		_headlight.shadow_enabled = false
		_headlight.position = Vector3(0, 0.6, -car.def.body_size.z * 0.5)
		_headlight.rotation_degrees = Vector3(-6, 0, 0)
		car.add_child(_headlight)
	elif not on and _headlight != null:
		_headlight.queue_free()
		_headlight = null
