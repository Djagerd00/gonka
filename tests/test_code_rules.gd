extends "res://tests/base_test.gd"
## Project rules from the GDD that a machine can check:
## - no print() outside Log (GDD §14),
## - no user-facing text literals in code: Cyrillic only via CSV (GDD §12),
## - every tr("KEY") exists in ru.csv and en.csv; both files have the same keys
##   and the same %-placeholders.

const CODE_DIRS: Array[String] = ["res://scripts", "res://tools", "res://server/game"]
const LOG_SCRIPT := "res://scripts/core/log.gd"


func test_no_print_outside_log() -> void:
	var re := RegEx.new()
	re.compile("(^|[^A-Za-z_.])(print|printerr|prints|printt|print_rich)\\(")
	for path in _code_files():
		if path == LOG_SCRIPT:
			continue
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			var code := strip_comment(lines[i])
			check(re.search(code) == null, "%s:%d uses print — use Log" % [path, i + 1])


func test_no_cyrillic_literals_in_code() -> void:
	var re := RegEx.new()
	re.compile("[\\x{0400}-\\x{04FF}]")
	for path in _code_files():
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			var code := strip_comment(lines[i])
			check(re.search(code) == null, "%s:%d has a text literal — move it to data/localization" % [path, i + 1])


func test_translation_keys_exist() -> void:
	var ru := Localization.read_csv("res://data/localization/ru.csv")
	var en := Localization.read_csv("res://data/localization/en.csv")
	check(ru.size() > 20, "ru.csv looks empty")
	for k in ru:
		check(en.has(k), "key %s missing in en.csv" % k)
	for k in en:
		check(ru.has(k), "key %s missing in ru.csv" % k)
	var re := RegEx.new()
	re.compile("tr\\(\"([A-Z][A-Z0-9_]+)\"\\)")
	for path in _code_files():
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			for m in re.search_all(strip_comment(lines[i])):
				var key := m.get_string(1)
				check(ru.has(key), "%s:%d tr(\"%s\") not in ru.csv" % [path, i + 1, key])


func test_placeholders_match() -> void:
	var ru := Localization.read_csv("res://data/localization/ru.csv")
	var en := Localization.read_csv("res://data/localization/en.csv")
	var re := RegEx.new()
	re.compile("%[-+0-9.]*[sdf]")
	for k in ru:
		if not en.has(k):
			continue
		var a: Array[String] = []
		var b: Array[String] = []
		for m in re.search_all(String(ru[k])):
			a.append(m.get_string())
		for m in re.search_all(String(en[k])):
			b.append(m.get_string())
		check(a == b, "placeholders differ for %s: %s vs %s" % [k, str(a), str(b)])


## Returns the code part of a GDScript line (drops a trailing # comment outside strings).
static func strip_comment(line: String) -> String:
	var in_str := false
	var quote := ""
	var i := 0
	while i < line.length():
		var ch := line[i]
		if in_str:
			if ch == "\\":
				i += 2
				continue
			if ch == quote:
				in_str = false
		elif ch == "\"" or ch == "'":
			in_str = true
			quote = ch
		elif ch == "#":
			return line.substr(0, i)
		i += 1
	return line


static func _code_files() -> PackedStringArray:
	var out := PackedStringArray()
	var stack: Array[String] = []
	stack.append_array(CODE_DIRS)
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		if dir.ends_with("/sim"):
			continue
		for d in DirAccess.get_directories_at(dir):
			stack.append("%s/%s" % [dir, d])
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".gd"):
				out.append("%s/%s" % [dir, f])
	return out
