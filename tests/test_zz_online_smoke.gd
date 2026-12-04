extends "res://tests/base_test.gd"
## Online UI smoke: the online menu opens; "host on this phone" (LAN) creates a room,
## the room screen lists the player, START loads the world in online mode with
## NetCarSync, and leaving goes back cleanly. Runs after the offline smoke test.

const PORT := 17790


func _until(cond: Callable, timeout_ms: int = 8000) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if Time.get_ticks_msec() - t0 > timeout_ms:
			return false
		await get_tree().process_frame
	return true


func test_online_menu_opens() -> void:
	var scene := load("res://scenes/lobby/online_menu.tscn") as PackedScene
	check(scene != null, "online menu scene loads")
	var menu := scene.instantiate()
	add_child(menu)
	await get_tree().process_frame
	var buttons := menu.find_children("*", "Button", true, false)
	check(buttons.size() >= 4, "online menu has its buttons (%d)" % buttons.size())
	menu.queue_free()
	await get_tree().process_frame


func test_lan_host_room_and_online_world() -> void:
	check_eq(Game.start_lan_host(PORT), OK, "LAN server starts inside the app")
	check(await _until(func() -> bool: return Game.net.is_in_room()), "host joined its own room")
	check(Game.net.is_host(), "host is host")

	var room := (load("res://scenes/lobby/room.tscn") as PackedScene).instantiate()
	add_child(room)
	check(await _until(func() -> bool: return Game.net.players.size() == 1), "roster arrived")
	await get_tree().process_frame
	var labels := room.find_children("*", "Label", true, false)
	var found_self := false
	for l in labels:
		if (l as Label).text.contains(Game.nickname()):
			found_self = true
	check(found_self, "room screen lists the local player")
	room.queue_free()
	await get_tree().process_frame

	Game.net.send_start(Game.DEFAULT_MAP)
	var world_loaded := func() -> bool:
		var cur := get_tree().current_scene
		return cur != null and cur.scene_file_path == Game.SCENE_TEST_TRACK and cur.get("car") != null
	check(await _until(world_loaded, 15000), "START loads the driving world")
	var world := get_tree().current_scene
	if world != null and world.scene_file_path == Game.SCENE_TEST_TRACK:
		check(bool(world.get("online")), "world runs in online mode")
		check(world.get("sync") != null, "NetCarSync attached")
		await wait_physics(30)
		check(Game.net.is_in_room(), "still connected while driving")
		var lan_room: NetRoom = Game.lan_server.rooms.get(NetProtocol.DIRECT_ROOM)
		check(lan_room != null and lan_room.slots.size() == 1 and lan_room.slots[0].last_state != null,
			"the server receives the car state")

	Game.goto_menu()
	check(await _until(func() -> bool: return Game.lan_server == null and Game.net.status == NetClient.Status.IDLE), "left online")
	await get_tree().process_frame
	get_tree().unload_current_scene()
	await get_tree().process_frame
	Engine.max_fps = 0
