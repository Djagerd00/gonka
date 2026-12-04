class_name MissionRegistry
extends RefCounted
## Every MissionDef in res://data/missions/*.json (data-driven, GDD §0.3): a new
## mission is a new file. Positions given as road distances are resolved once per
## map with RoadIndex. Shared by the server and the client.

const DIR := "res://data/missions"

static var _by_id: Dictionary = {}
static var _roads: Dictionary = {} # map_id -> RoadIndex (or null)
static var _loaded := false


static func get_def(id: String) -> MissionDef:
	_ensure_loaded()
	return _by_id.get(id)


## Missions of one map, sorted by id (stable index for the wire format).
static func for_map(map_id: String) -> Array[MissionDef]:
	_ensure_loaded()
	var out: Array[MissionDef] = []
	for key: String in _by_id:
		var d: MissionDef = _by_id[key]
		if d.map_id == map_id:
			out.append(d)
	out.sort_custom(func(a: MissionDef, b: MissionDef) -> bool: return a.id < b.id)
	return out


static func all() -> Array[MissionDef]:
	_ensure_loaded()
	var out: Array[MissionDef] = []
	for key: String in _by_id:
		out.append(_by_id[key])
	out.sort_custom(func(a: MissionDef, b: MissionDef) -> bool: return a.id < b.id)
	return out


static func roads_for(map_id: String) -> RoadIndex:
	if not _roads.has(map_id):
		_roads[map_id] = RoadIndex.for_map(map_id)
	return _roads[map_id]


## Raw JSON of every mission file: {file_name: Dictionary or null}. For validation tests.
static func raw_files() -> Dictionary:
	var out := {}
	for f in DirAccess.get_files_at(DIR):
		if f.ends_with(".json"):
			out[f] = JSON.parse_string(FileAccess.get_file_as_string("%s/%s" % [DIR, f]))
	return out


static func reload() -> void:
	_by_id.clear()
	_roads.clear()
	_loaded = false
	_ensure_loaded()


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var files := raw_files()
	for f: String in files:
		var data: Variant = files[f]
		if not (data is Dictionary):
			Log.warn("missions", "%s is not a JSON object" % f)
			continue
		var raw: Dictionary = data
		var def := MissionDef.from_dict(raw, roads_for(String(raw.get("map", ""))))
		var problems := def.validate()
		if not problems.is_empty():
			Log.warn("missions", "%s skipped: %s" % [f, "; ".join(problems)])
			continue
		if _by_id.has(def.id):
			Log.warn("missions", "duplicate mission id %s in %s" % [def.id, f])
		_by_id[def.id] = def
