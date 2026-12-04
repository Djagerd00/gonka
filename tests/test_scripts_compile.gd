extends "res://tests/base_test.gd"
## Every script parses and every scene/resource loads (catches typos early in CI).

const SCRIPT_DIRS: Array[String] = ["res://scripts", "res://tools", "res://server/game"]
const RESOURCE_DIRS: Array[String] = ["res://scenes", "res://resources"]


func test_all_scripts_compile() -> void:
	var files := _collect(SCRIPT_DIRS, [".gd"])
	check(files.size() > 10, "expected many scripts, found %d" % files.size())
	for path in files:
		var s := load(path) as Script
		check(s != null and s.can_instantiate(), "script does not compile: %s" % path)


func test_all_scenes_and_resources_load() -> void:
	var files := _collect(RESOURCE_DIRS, [".tscn", ".tres", ".res"])
	check(files.size() >= 2, "expected scenes/resources, found %d" % files.size())
	for path in files:
		check(load(path) != null, "cannot load %s" % path)


func test_data_json_parses() -> void:
	for path in _collect(["res://data"], [".json"]):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		check(parsed is Dictionary, "bad JSON: %s" % path)


static func _collect(dirs: Array[String], exts: Array) -> PackedStringArray:
	var out := PackedStringArray()
	var stack: Array[String] = []
	stack.append_array(dirs)
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		if dir.ends_with("/sim"):
			continue
		for d in DirAccess.get_directories_at(dir):
			stack.append("%s/%s" % [dir, d])
		for f in DirAccess.get_files_at(dir):
			var file := f.trim_suffix(".remap")
			for e in exts:
				if file.ends_with(String(e)):
					out.append("%s/%s" % [dir, file])
					break
	return out
