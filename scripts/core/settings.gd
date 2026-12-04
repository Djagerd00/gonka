extends Node
## Autoload "Settings": thin wrapper around SettingsStore + applies audio volumes.

signal changed(section: String, key: String, value: Variant)

var store := SettingsStore.new()


func _ready() -> void:
	store.load_file()
	store.changed.connect(_on_store_changed)
	if String(store.get_value("general", "device_id")) == "":
		# Anonymous account id (GDD §3). Profile token arrives from the lobby in M2.
		store.set_value("general", "device_id", _make_uuid())
	apply_audio()


## Switches to another settings file (tests use this so they never touch the player's file).
func use_path(p: String) -> void:
	if store.changed.is_connected(_on_store_changed):
		store.changed.disconnect(_on_store_changed)
	store = SettingsStore.new(p)
	store.load_file()
	store.changed.connect(_on_store_changed)


func get_value(section: String, key: String) -> Variant:
	return store.get_value(section, key)


func set_value(section: String, key: String, value: Variant) -> bool:
	return store.set_value(section, key, value)


func get_float(section: String, key: String) -> float:
	return float(store.get_value(section, key))


func get_bool(section: String, key: String) -> bool:
	return bool(store.get_value(section, key))


func get_string(section: String, key: String) -> String:
	return String(store.get_value(section, key))


func apply_audio() -> void:
	_set_bus_linear("Master", get_float("audio", "master"))
	var music := get_float("audio", "music") if get_bool("audio", "music_on") else 0.0
	_set_bus_linear("Music", music)
	_set_bus_linear("SFX", get_float("audio", "sfx"))


func _on_store_changed(section: String, key: String, value: Variant) -> void:
	if section == "audio":
		apply_audio()
	changed.emit(section, key, value)
	Events.setting_changed.emit(section, key, value)


static func _set_bus_linear(bus_name: String, linear: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return
	AudioServer.set_bus_mute(idx, linear <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.001)))


static func _make_uuid() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var b := PackedByteArray()
	b.resize(16)
	for i in 16:
		b[i] = rng.randi_range(0, 255)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]
