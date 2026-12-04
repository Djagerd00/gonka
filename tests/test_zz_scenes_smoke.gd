extends "res://tests/base_test.gd"
## Smoke tests: the main menu and the test-track world open headless without
## script errors, and the player's car lands on the road. Runs last ("zz")
## because the world applies an FPS cap (the runner resets it afterwards).


func test_main_menu_opens() -> void:
	var scene := load("res://scenes/ui/main_menu.tscn") as PackedScene
	check(scene != null, "main menu scene loads")
	if scene == null:
		return
	var menu := scene.instantiate()
	add_child(menu)
	await get_tree().process_frame
	await get_tree().process_frame
	var buttons := menu.find_children("*", "Button", true, false)
	check(buttons.size() >= 3, "menu has buttons (%d)" % buttons.size())
	menu.queue_free()
	await get_tree().process_frame


## M8 screens open headless at 16:9 and 21:9 (GDD §16.11) with a lobby-like profile.
func test_achievements_and_hud_editor_open() -> void:
	var saved := Game.profile.profile
	Game.profile.profile = {"level": 4, "credits": 900, "achievements": ["first_mission"], "reputation": {"rally": 340},
		"stat_values": {"missions": 3, "km": 4.5}}
	for res: Vector2i in [Vector2i(1280, 720), Vector2i(1680, 720)]:
		get_window().size = res
		var a := AchievementsScreen.new()
		add_child(a)
		await get_tree().process_frame
		var labels := a.find_children("*", "Label", true, false)
		check(labels.size() > 60, "achievements screen lists rows at %s (%d labels)" % [res, labels.size()])
		a.close()
		var e := HudEditor.new()
		add_child(e)
		await get_tree().process_frame
		check(e.touch.edit_mode and e.touch.pads.size() == 6, "button editor shows the six pads")
		e.queue_free()
		await get_tree().process_frame
	Game.profile.profile = saved
	get_window().size = Vector2i(1280, 720)


func test_test_track_builds_and_car_lands_on_road() -> void:
	var scene := load("res://scenes/world/test_track.tscn") as PackedScene
	check(scene != null, "test track scene loads")
	if scene == null:
		return
	var world := scene.instantiate()
	add_child(world)
	var guard := 0
	while world.get("car") == null and guard < 600:
		await get_tree().process_frame
		guard += 1
	var car: CarController = world.get("car")
	check(car != null, "player car spawned")
	if car != null:
		await wait_physics(120)
		check_eq(car.grounded_wheels, 4, "all wheels on the road after spawn")
		check(car.linear_velocity.length() < 0.5, "car rests on the road (%.2f m/s)" % car.linear_velocity.length())
		check_eq(car.wheels[0].surface, "asphalt", "front-left wheel reads the road surface")
		var hud: Node = world.get("hud")
		check(hud != null, "HUD exists")
	world.queue_free()
	await get_tree().process_frame
	Engine.max_fps = 0
