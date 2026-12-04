extends Node
## Autoload "Game": app-level flow (scene switching, audio buses, back button).

const VERSION := "0.1.0-m1"
const SCENE_MENU := "res://scenes/ui/main_menu.tscn"
const SCENE_TEST_TRACK := "res://scenes/world/test_track.tscn"

## Bus layout from GDD §11. Engine and Ambient are mixed under SFX.
const AUDIO_BUSES := [
	["Music", "Master"],
	["SFX", "Master"],
	["Engine", "SFX"],
	["Ambient", "SFX"],
]

var selected_car_id := "pico_city"
var is_server := false


func _ready() -> void:
	is_server = OS.has_feature("dedicated_server") or DisplayServer.get_name() == "headless"
	process_mode = Node.PROCESS_MODE_ALWAYS
	InputSetup.ensure_actions()
	_ensure_audio_buses()
	Settings.apply_audio()
	Log.info("game", "Road Buddies %s, Godot %s, renderer=%s" % [
		VERSION,
		Engine.get_version_info().get("string", "?"),
		String(ProjectSettings.get_setting("rendering/renderer/rendering_method", "?")),
	])


func goto_menu() -> void:
	get_tree().paused = false
	_change_scene(SCENE_MENU)


func goto_test_track() -> void:
	get_tree().paused = false
	_change_scene(SCENE_TEST_TRACK)


func quit_game() -> void:
	get_tree().quit()


func _change_scene(path: String) -> void:
	InputSetup.release_all()
	var err := get_tree().change_scene_to_file(path)
	if err != OK:
		Log.error("game", "cannot open scene %s: %s" % [path, error_string(err)])


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		Events.back_requested.emit()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		Events.back_requested.emit()
		get_viewport().set_input_as_handled()


static func _ensure_audio_buses() -> void:
	for spec in AUDIO_BUSES:
		var bus_name: String = spec[0]
		if AudioServer.get_bus_index(bus_name) >= 0:
			continue
		AudioServer.add_bus()
		var idx := AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, StringName(spec[1]))
