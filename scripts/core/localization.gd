class_name Localization
extends RefCounted
## Loads data/localization/<locale>.csv into Translation objects at runtime.
## CSV format (Godot style): first row "keys,<locale>", then "KEY,Text".
## The CSV files use the "keep" importer, so they ship inside the APK as-is.

const DIR := "res://data/localization"
const LOCALES: Array[String] = ["ru", "en"]


## Parses one CSV into {KEY: text}. Returns an empty dictionary on error.
static func read_csv(path: String) -> Dictionary:
	var out := {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		Log.error("i18n", "cannot open %s" % path)
		return out
	var header := f.get_csv_line()
	if header.size() < 2 or header[0].trim_prefix("\ufeff").strip_edges() != "keys":
		Log.error("i18n", "bad header in %s" % path)
		return out
	while not f.eof_reached():
		var row := f.get_csv_line()
		if row.size() < 2 or row[0].strip_edges() == "" or row[0].begins_with("#"):
			continue
		out[row[0].strip_edges()] = row[1].replace("\\n", "\n")
	return out


static func build_translation(locale: String, messages: Dictionary) -> Translation:
	var t := Translation.new()
	t.locale = locale
	for key in messages:
		t.add_message(StringName(key), StringName(messages[key]))
	return t


static func load_all() -> Array[Translation]:
	var result: Array[Translation] = []
	for loc in LOCALES:
		var msgs := read_csv("%s/%s.csv" % [DIR, loc])
		if msgs.is_empty():
			continue
		result.append(build_translation(loc, msgs))
	return result
