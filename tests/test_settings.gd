extends "res://tests/base_test.gd"
## SettingsStore: defaults, validation, save/load round trip, corrupt file.

const PATH := "user://settings_unit_test.cfg"


func test_defaults_and_validation() -> void:
	var s := SettingsStore.new(PATH)
	s.reset_to_defaults()
	check_eq(s.get_value("controls", "scheme"), "buttons", "default scheme")
	check_eq(s.get_value("camera", "distance"), 7.0, "default camera distance")
	check(not s.set_value("controls", "no_such_key", 1, false), "unknown key must be rejected")
	check(not s.set_value("controls", "scheme", 5, false), "wrong type must be rejected")
	check(s.set_value("camera", "distance", 6, false), "int accepted for float setting")
	check_eq(typeof(s.get_value("camera", "distance")), TYPE_FLOAT, "stored as float")


func test_round_trip() -> void:
	var s := SettingsStore.new(PATH)
	s.reset_to_defaults()
	s.set_value("controls", "scheme", "tilt", false)
	s.set_value("audio", "master", 0.4, false)
	check_eq(s.save_file(), OK, "save")
	var s2 := SettingsStore.new(PATH)
	check_eq(s2.load_file(), OK, "load")
	check_eq(s2.get_value("controls", "scheme"), "tilt", "scheme persisted")
	check_near(float(s2.get_value("audio", "master")), 0.4, 0.0001, "volume persisted")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))


func test_corrupt_file_falls_back_to_defaults() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	f.store_string("[[[ this is not a config file")
	f.close()
	var s := SettingsStore.new(PATH)
	s.load_file()
	check_eq(s.get_value("controls", "scheme"), "buttons", "defaults after corrupt file")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
