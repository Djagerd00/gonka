class_name QualityProfiles
extends RefCounted
## Quality profiles Low/Medium/High (GDD §3) from data/quality_profiles.json.

const PATH := "res://data/quality_profiles.json"
const NAMES: Array[String] = ["low", "medium", "high"]

static var _data: Dictionary = {}


static func get_profile(profile_name: String) -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		if parsed is Dictionary:
			_data = parsed
		else:
			Log.error("quality", "cannot parse %s" % PATH)
	if not NAMES.has(profile_name):
		profile_name = "medium"
	var p: Dictionary = _data.get(profile_name, {})
	return p


## Picks a profile from a measured average FPS of the uncapped 2-second benchmark.
static func pick_from_benchmark(avg_fps: float) -> String:
	if avg_fps >= 55.0:
		return "high"
	if avg_fps >= 28.0:
		return "medium"
	return "low"


## Applies a profile to the scene parts that exist. Any argument may be null.
static func apply(profile_name: String, viewport: Viewport, light: DirectionalLight3D,
		camera: Camera3D, env: Environment, fps_override: int = 0) -> Dictionary:
	var p := get_profile(profile_name)
	var fps: int = int(p.get("fps", 30))
	if fps_override > 0:
		fps = fps_override
	Engine.max_fps = fps
	var view_distance: float = float(p.get("view_distance", 250.0))
	if viewport != null:
		viewport.scaling_3d_scale = float(p.get("render_scale", 1.0))
		var msaa: int = int(p.get("msaa", 0))
		viewport.msaa_3d = Viewport.MSAA_2X if msaa >= 2 else Viewport.MSAA_DISABLED
	if light != null:
		var shadows: bool = bool(p.get("shadows", false))
		light.shadow_enabled = shadows
		if shadows:
			var splits: int = int(p.get("shadow_splits", 1))
			light.directional_shadow_mode = (DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
				if splits >= 2 else DirectionalLight3D.SHADOW_ORTHOGONAL)
			light.directional_shadow_max_distance = float(p.get("shadow_distance", 60.0))
	if camera != null:
		camera.far = view_distance * 1.25
	if env != null:
		env.fog_density = 2.3 / view_distance
	return p
