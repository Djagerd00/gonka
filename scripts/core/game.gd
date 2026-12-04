extends Node
## Autoload "Game": app-level flow (scene switching, audio buses, back button) and
## the long-lived online objects (NetClient, ProfileClient, optional LAN NetServer),
## which must survive scene changes.

const VERSION := "0.9.0-m9"
const SCENE_MENU := "res://scenes/ui/main_menu.tscn"
const SCENE_TEST_TRACK := "res://scenes/world/test_track.tscn"
## The drive world (M4): one scene, the map comes from world_map.
const SCENE_WORLD := "res://scenes/world/world.tscn"
const SCENE_ONLINE := "res://scenes/lobby/online_menu.tscn"
const SCENE_ROOM := "res://scenes/lobby/room.tscn"
const DEFAULT_MAP := "region"

## Bus layout from GDD §11. Engine and Ambient are mixed under SFX.
const AUDIO_BUSES := [
	["Music", "Master"],
	["SFX", "Master"],
	["Engine", "SFX"],
	["Ambient", "SFX"],
]

var selected_car_id := "pico_city"
## Map the world scene builds (data/maps/<id>.json).
var world_map := DEFAULT_MAP
var is_server := false
var net: NetClient
var profile: ProfileClient
## Server running inside this app ("host on this phone", LAN). Null otherwise.
var lan_server: NetServer
## M9: damage of each car this session (0..100), repaired in the garage.
var car_damage := {}
## Message for the online menu after a failed join / lost connection.
var online_notice := ""


func _ready() -> void:
	is_server = OS.has_feature("dedicated_server") or DisplayServer.get_name() == "headless"
	process_mode = Node.PROCESS_MODE_ALWAYS
	InputSetup.ensure_actions()
	var saved_car := Settings.get_string("general", "selected_car")
	if VehicleRegistry.get_def(saved_car) != null:
		selected_car_id = saved_car
	_ensure_audio_buses()
	Settings.apply_audio()
	net = NetClient.new()
	net.name = "NetClient"
	add_child(net)
	profile = ProfileClient.new()
	profile.name = "ProfileClient"
	add_child(profile)
	net.drive_started.connect(_on_drive_started)
	net.gave_up.connect(_on_net_gave_up)
	# M8: after a mission the lobby may have unlocked achievements; show them as toasts.
	net.results_received.connect(func(_r: Dictionary) -> void: profile.refresh())
	profile.achievements_unlocked.connect(_on_achievements_unlocked)
	Log.info("game", "Road Buddies %s, Godot %s, renderer=%s" % [
		VERSION,
		Engine.get_version_info().get("string", "?"),
		String(ProjectSettings.get_setting("rendering/renderer/rendering_method", "?")),
	])


func goto_menu() -> void:
	if net != null and net.status != NetClient.Status.IDLE:
		leave_online()
	get_tree().paused = false
	_change_scene(SCENE_MENU)


func goto_test_track() -> void:
	get_tree().paused = false
	_change_scene(SCENE_TEST_TRACK)


func goto_world(map_id: String = DEFAULT_MAP) -> void:
	world_map = map_id
	get_tree().paused = false
	_change_scene(SCENE_WORLD)


func goto_online_menu(notice: String = "") -> void:
	online_notice = notice
	get_tree().paused = false
	_change_scene(SCENE_ONLINE)


func goto_room() -> void:
	get_tree().paused = false
	_change_scene(SCENE_ROOM)


func quit_game() -> void:
	leave_online()
	get_tree().quit()


# --- online ---------------------------------------------------------------------

func device_id() -> String:
	return Settings.get_string("general", "device_id")


func nickname() -> String:
	var n := Settings.get_string("network", "nickname").strip_edges()
	if n == "":
		n = tr("NICK_DEFAULT") % device_id().substr(0, 4).to_upper()
	return n


## Garage choice: remembered locally; with a lobby profile the lobby has the last word.
func set_selected_car(car_id: String) -> void:
	if VehicleRegistry.get_def(car_id) == null:
		return
	selected_car_id = car_id
	Settings.set_value("general", "selected_car", car_id)


func car_color() -> Color:
	return Color(car_setup(selected_car_id)["paint"])


## CarFactory options for a car of this player: tuning, paint and rims from the lobby
## profile (M5), stock values otherwise.
func car_setup(car_id: String) -> Dictionary:
	var def := VehicleRegistry.get_def(car_id)
	var paint := def.color_slots[0] if def != null and def.color_slots.size() > 0 else Color.WHITE
	var out := {"tuning": {}, "paint": paint, "rims": 0, "fit": {}}
	if profile == null:
		return out
	for c: Dictionary in profile.profile.get("cars", []):
		if String(c.get("id", "")) == car_id:
			out["tuning"] = c.get("tuning", {})
			if String(c.get("paint", "")).begins_with("#"):
				out["paint"] = Color(String(c["paint"]))
			out["rims"] = int(c.get("rims", 0))
			out["fit"] = c.get("fit", {})
	return out


## Connects the NetClient; the caller listens to net.joined / net.join_failed.
func join_server(host: String, port: int, ticket: String, room_code: String) -> Error:
	var params := {
		"ticket": ticket,
		"identity": device_id(),
		"nickname": nickname(),
		"car_id": selected_car_id,
		"room_code": room_code,
		"color": car_color(),
	}
	Log.info("game", "joining %s:%d room %s" % [host, port, room_code if room_code != "" else NetProtocol.DIRECT_ROOM])
	return net.connect_to(host, port, params)


## "Create on this phone": starts a NetServer in this app and joins it (GDD §17 fallback).
func start_lan_host(port: int = NetProtocol.DEFAULT_PORT) -> Error:
	stop_lan_host()
	lan_server = NetServer.new()
	lan_server.name = "LanServer"
	add_child(lan_server)
	var err := lan_server.start_server(port, NetProtocol.MAX_PLAYERS + 2)
	if err != OK:
		stop_lan_host()
		return err
	return join_server("127.0.0.1", port, "", NetProtocol.DIRECT_ROOM)


func stop_lan_host() -> void:
	if lan_server != null:
		lan_server.stop()
		lan_server.queue_free()
		lan_server = null


func leave_online() -> void:
	if net != null:
		net.leave()
	stop_lan_host()


## IPv4 addresses of this device in private ranges (shown to the LAN guest).
static func local_ipv4() -> PackedStringArray:
	var out := PackedStringArray()
	for a in IP.get_local_addresses():
		if a.begins_with("192.168.") or a.begins_with("10.") or a.begins_with("172."):
			if a.count(".") == 3:
				out.append(a)
	return out


func _on_drive_started(map_id: String) -> void:
	# After a reconnect the server repeats STARTED; do not reload a world that is already running.
	var cur := get_tree().current_scene
	if cur == null or cur.scene_file_path != SCENE_WORLD or world_map != map_id:
		goto_world(map_id)


func _on_achievements_unlocked(ids: PackedStringArray) -> void:
	var credits := {}
	for a: Dictionary in ProfileClient.achievement_defs():
		credits[String(a["id"])] = int(a["credits"])
	for id in ids:
		Events.toast.emit(tr("ACH_UNLOCKED") % [tr("ACH_" + id.to_upper()), int(credits.get(id, 0))])
		Events.achievement_unlocked.emit(id)


func _on_net_gave_up() -> void:
	stop_lan_host()
	Events.toast.emit(tr("NET_GAVE_UP"))


# --- internals ------------------------------------------------------------------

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
