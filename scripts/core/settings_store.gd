class_name SettingsStore
extends RefCounted
## Local settings stored in user://settings.cfg (GDD §3: only settings + cache are local).
## Plain object so tests can use it with a temporary path; the autoload "Settings" wraps it.

signal changed(section: String, key: String, value: Variant)

const DEFAULT_PATH := "user://settings.cfg"
const SCHEMA_VERSION := 1

## Every known setting with its default. Unknown keys are rejected by set_value().
const DEFAULTS := {
	"meta": {"schema_version": SCHEMA_VERSION},
	"graphics": {
		"quality": "", # "" = not chosen yet -> benchmark on first drive
		"show_fps": false,
		"fps_limit": 0, # 0 = from quality profile
	},
	"audio": {
		"master": 1.0,
		"music": 0.7,
		"sfx": 1.0,
		"music_on": true,
	},
	"controls": {
		"scheme": "buttons", # buttons | tilt | stick
		"button_scale": 1.0, # 0.5 .. 1.5
		"tilt_invert": false,
		"tilt_zero_deg": 0.0,
		"tilt_sensitivity": 1.0,
		"steer_speed": 1.0,
		"auto_gas": false,
		"layout": {}, # M8: moved pads {action: [dx, dy]} (HudEditor)
	},
	"camera": {
		"distance": 7.0, # 6..8 m (GDD §7.3)
		"auto_return": true,
		"hood": false, # M9: view from the hood (GDD §7.3 P2)
	},
	"general": {
		"language": "ru",
		"device_id": "",
		"selected_car": "pico_city", # last chosen car (the lobby profile wins when online)
		"tutorial_done": false, # M8: first-drive hints shown
	},
	"network": {
		"lobby_url": "", # e.g. https://lobby.example.com (developer setting, GDD §3)
		"profile_token": "", # cache of the lobby token
		"nickname": "",
		"last_direct": "", # last "IP:port" used for a direct / LAN connection
		"last_code": "",
	},
}

var path: String = DEFAULT_PATH
var _cfg := ConfigFile.new()


func _init(p_path: String = DEFAULT_PATH) -> void:
	path = p_path


## Loads the file (missing file = defaults). Returns OK or the load error.
func load_file() -> Error:
	_cfg = ConfigFile.new()
	if not FileAccess.file_exists(path):
		return OK
	var err := _cfg.load(path)
	if err != OK:
		Log.warn("settings", "cannot read %s (%s), using defaults" % [path, error_string(err)])
		_cfg = ConfigFile.new()
		return err
	_migrate()
	return OK


func save_file() -> Error:
	_cfg.set_value("meta", "schema_version", SCHEMA_VERSION)
	var err := _cfg.save(path)
	if err != OK:
		Log.error("settings", "cannot write %s: %s" % [path, error_string(err)])
	return err


func has_key(section: String, key: String) -> bool:
	return DEFAULTS.has(section) and (DEFAULTS[section] as Dictionary).has(key)


func get_default(section: String, key: String) -> Variant:
	if not has_key(section, key):
		return null
	return (DEFAULTS[section] as Dictionary)[key]


func get_value(section: String, key: String) -> Variant:
	var def_value: Variant = get_default(section, key)
	return _cfg.get_value(section, key, def_value)


## Sets a known key. Returns false for unknown keys or wrong value types.
func set_value(section: String, key: String, value: Variant, autosave: bool = true) -> bool:
	if not has_key(section, key):
		Log.warn("settings", "unknown setting %s/%s" % [section, key])
		return false
	var def_value: Variant = get_default(section, key)
	if not _type_compatible(def_value, value):
		Log.warn("settings", "wrong type for %s/%s: %s" % [section, key, type_string(typeof(value))])
		return false
	if typeof(def_value) == TYPE_FLOAT:
		value = float(value)
	_cfg.set_value(section, key, value)
	if autosave:
		save_file()
	changed.emit(section, key, value)
	return true


func reset_to_defaults() -> void:
	_cfg = ConfigFile.new()


static func _type_compatible(def_value: Variant, value: Variant) -> bool:
	var a := typeof(def_value)
	var b := typeof(value)
	if a == b:
		return true
	return a == TYPE_FLOAT and b == TYPE_INT


func _migrate() -> void:
	var v: int = int(_cfg.get_value("meta", "schema_version", 0))
	if v < 1:
		# v0 had no schema marker; nothing to convert yet.
		_cfg.set_value("meta", "schema_version", SCHEMA_VERSION)
