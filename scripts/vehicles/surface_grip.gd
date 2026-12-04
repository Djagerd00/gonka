class_name SurfaceGrip
extends RefCounted
## Grip multiplier for (surface, weather, tyre) from data/surfaces.json + data/tires.json.
## GDD §5.3 / §6.5: a tyre that suits the surface (multiplier >= 1) halves the
## weather loss; the final grip never drops below min_grip (0.2).

const SURFACES_PATH := "res://data/surfaces.json"
const TIRES_PATH := "res://data/tires.json"

static var _surfaces: Dictionary = {}
static var _tires: Dictionary = {}


static func factor(surface: String, weather: String = "clear", tyre: String = "road") -> float:
	_ensure_loaded()
	var grip_table: Dictionary = _surfaces.get("grip", {})
	var min_grip: float = float(_surfaces.get("min_grip", 0.2))
	var weather_classes: Dictionary = _surfaces.get("weather_class", {})
	var wclass: String = String(weather_classes.get(weather, "dry"))
	var row: Dictionary = grip_table.get(surface, grip_table.get("asphalt", {}))
	var base: float = float(row.get(wclass, 1.0))

	var tyre_classes: Dictionary = _surfaces.get("tyre_class", {})
	var tclass: String = String(tyre_classes.get(surface, "asphalt"))
	if tclass == "asphalt" and wclass == "rain":
		tclass = "wet"
	var tyre_row: Dictionary = _tires.get(tyre, _tires.get("road", {}))
	var tyre_mult: float = float(tyre_row.get(tclass, 1.0))
	if tyre_mult >= 1.0:
		base = 1.0 - (1.0 - base) * 0.5
	return maxf(min_grip, base * tyre_mult)


static func tyre_top_speed_bonus_kmh(tyre: String) -> float:
	_ensure_loaded()
	var row: Dictionary = _tires.get(tyre, {})
	return float(row.get("top_kmh", 0.0))


static func _ensure_loaded() -> void:
	if _surfaces.is_empty():
		_surfaces = _load_json(SURFACES_PATH)
	if _tires.is_empty():
		_tires = _load_json(TIRES_PATH)


static func _load_json(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	var data: Variant = JSON.parse_string(text)
	if data is Dictionary:
		return data
	Log.error("grip", "cannot parse %s" % path)
	return {}
