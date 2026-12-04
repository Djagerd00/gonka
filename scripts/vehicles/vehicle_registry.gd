class_name VehicleRegistry
extends RefCounted
## Finds every VehicleDef in res://resources/vehicles (data-driven, GDD §0.3).

const DIR := "res://resources/vehicles"

static var _defs: Dictionary = {}


static func all() -> Array[VehicleDef]:
	_ensure_loaded()
	var out: Array[VehicleDef] = []
	for key in _defs:
		var d: VehicleDef = _defs[key]
		out.append(d)
	out.sort_custom(func(a: VehicleDef, b: VehicleDef) -> bool: return a.price < b.price)
	return out


static func get_def(id: String) -> VehicleDef:
	_ensure_loaded()
	if _defs.has(id):
		var d: VehicleDef = _defs[id]
		return d
	return null


static func reload() -> void:
	_defs.clear()
	_ensure_loaded()


static func _ensure_loaded() -> void:
	if not _defs.is_empty():
		return
	for f in DirAccess.get_files_at(DIR):
		# Exported builds list "x.tres.remap"; load() follows the remap.
		var file := f.trim_suffix(".remap")
		if not (file.ends_with(".tres") or file.ends_with(".res")):
			continue
		var res := load("%s/%s" % [DIR, file])
		if res is VehicleDef:
			var d := res as VehicleDef
			if _defs.has(d.id):
				Log.warn("cars", "duplicate vehicle id %s in %s" % [d.id, file])
			_defs[d.id] = d
		else:
			Log.warn("cars", "%s is not a VehicleDef" % file)
