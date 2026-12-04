class_name ZoneEnvironment
extends RefCounted
## Sky, sun, fog and sea per zone palette (GDD §5.2). Day/night and weather (M6)
## will drive the same nodes from server time.

const PALETTES := {
	"coastal": {
		"sky_top": Color(0.22, 0.52, 0.82),
		"sky_horizon": Color(0.78, 0.88, 0.92),
		"ground_bottom": Color(0.32, 0.42, 0.45),
		"ground_horizon": Color(0.72, 0.82, 0.84),
		"sun_color": Color(1.0, 0.94, 0.84),
		"sun_energy": 1.15,
		"sun_rotation_deg": Vector3(-48.0, -38.0, 0.0),
		"fog": Color(0.75, 0.86, 0.9),
		"ambient_energy": 0.9,
	},
	"forest": {
		"sky_top": Color(0.25, 0.5, 0.72),
		"sky_horizon": Color(0.72, 0.84, 0.8),
		"ground_bottom": Color(0.22, 0.32, 0.25),
		"ground_horizon": Color(0.6, 0.72, 0.66),
		"sun_color": Color(1.0, 0.92, 0.78),
		"sun_energy": 1.05,
		"sun_rotation_deg": Vector3(-48.0, -38.0, 0.0),
		"fog": Color(0.66, 0.78, 0.72),
		"ambient_energy": 0.8,
	},
	"mountain": {
		"sky_top": Color(0.3, 0.42, 0.75),
		"sky_horizon": Color(0.82, 0.84, 0.92),
		"ground_bottom": Color(0.4, 0.42, 0.5),
		"ground_horizon": Color(0.8, 0.82, 0.9),
		"sun_color": Color(0.95, 0.95, 1.0),
		"sun_energy": 1.2,
		"sun_rotation_deg": Vector3(-48.0, -38.0, 0.0),
		"fog": Color(0.82, 0.84, 0.92),
		"ambient_energy": 0.95,
	},
	"night": {
		"sky_top": Color(0.02, 0.03, 0.08),
		"sky_horizon": Color(0.1, 0.12, 0.2),
		"ground_bottom": Color(0.03, 0.04, 0.06),
		"ground_horizon": Color(0.08, 0.1, 0.15),
		"sun_color": Color(0.55, 0.62, 0.85),
		"sun_energy": 0.12,
		"sun_rotation_deg": Vector3(-48.0, -38.0, 0.0),
		"fog": Color(0.08, 0.1, 0.16),
		"ambient_energy": 0.25,
	},
}


## Returns {"environment": WorldEnvironment, "sun": DirectionalLight3D, "env": Environment}.
static func build(zone: String) -> Dictionary:
	var p: Dictionary = PALETTES.get(zone, PALETTES["coastal"])
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = p["sky_top"]
	sky_mat.sky_horizon_color = p["sky_horizon"]
	sky_mat.ground_bottom_color = p["ground_bottom"]
	sky_mat.ground_horizon_color = p["ground_horizon"]
	sky_mat.sun_angle_max = 30.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_32

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = float(p["ambient_energy"])
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 6.0
	env.fog_enabled = true
	env.fog_light_color = p["fog"]
	env.fog_density = 0.009
	env.fog_sky_affect = 0.25

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = p["sun_color"]
	sun.light_energy = float(p["sun_energy"])
	var rot: Vector3 = p["sun_rotation_deg"]
	sun.rotation_degrees = rot
	sun.shadow_enabled = true
	sun.shadow_bias = 0.05
	sun.directional_shadow_blend_splits = false
	sun.directional_shadow_fade_start = 0.8
	return {"environment": we, "sun": sun, "env": env}


static func sea(center: Vector3, size: float) -> MeshInstance3D:
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/water.gdshader") as Shader
	plane.material = mat
	var mi := MeshInstance3D.new()
	mi.name = "Sea"
	mi.mesh = plane
	mi.position = center
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
