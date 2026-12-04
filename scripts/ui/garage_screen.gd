class_name GarageScreen
extends CanvasLayer
## Garage (GDD §12, M4): a 3D showroom with the car turning, the list of cars, five
## stat bars compared with the current car, buy / select / sell. Every purchase goes
## through the lobby (GDD §6.5: the client cannot fake it). Without a lobby only the
## cars already owned can be chosen. Used from the main menu and at the garage in the world.

signal closed(car_changed: bool)

const STATS: Array[String] = ["GARAGE_STAT_SPEED", "GARAGE_STAT_ACCEL", "GARAGE_STAT_HANDLING",
	"GARAGE_STAT_BRAKES", "GARAGE_STAT_OFFROAD"]

var _viewing := ""
var _start_car := ""
var _busy := false
var _root: Control
var _viewport: SubViewport
var _turntable: Node3D
var _info: VBoxContainer
var _header: Label
var _status: Label
var _list: HBoxContainer


func _ready() -> void:
	layer = 25
	process_mode = Node.PROCESS_MODE_ALWAYS
	_start_car = Game.selected_car_id
	_viewing = Game.selected_car_id
	_build()
	_show_car(_viewing)


## Stat bars 0..1 for the garage (GDD §6.2: five scales).
static func stat_values(def: VehicleDef) -> Array[float]:
	var handling := def.steering_speed * 0.35 + (def.grip_front + def.grip_rear) * 0.25 + (1.0 - def.drift_assist) * 0.15
	return [
		clampf((def.top_speed_kph - 140.0) / 180.0, 0.05, 1.0),
		clampf((10.0 - def.accel_0_100_s) / 7.4, 0.05, 1.0),
		clampf((handling - 0.75) / 0.75, 0.05, 1.0),
		clampf((def.brake_force - 0.7) / 0.8, 0.05, 1.0),
		clampf(def.offroad_ability, 0.05, 1.0),
	]


func _owned() -> PackedStringArray:
	return Game.profile.owned_cars() if Game.profile != null else PackedStringArray(["pico_city"])


func _has_lobby() -> bool:
	return Game.profile != null and Game.profile.base_url != "" and not Game.profile.profile.is_empty()


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.theme = UiTheme.get_theme()
	add_child(_root)
	var bg := UiTheme.make_background()
	_root.add_child(bg)
	var m := UiTheme.safe_margins(get_viewport())
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", int(32.0 + float(m["left"])))
	margin.add_theme_constant_override("margin_right", int(32.0 + float(m["right"])))
	margin.add_theme_constant_override("margin_top", int(20.0 + float(m["top"])))
	margin.add_theme_constant_override("margin_bottom", int(16.0 + float(m["bottom"])))
	_root.add_child(margin)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	margin.add_child(outer)

	var top := HBoxContainer.new()
	outer.add_child(top)
	var title := UiTheme.make_label(tr("GARAGE_TITLE"), 40)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	_header = UiTheme.make_label("", 26, UiTheme.ACCENT)
	top.add_child(_header)
	var close := UiTheme.make_button(tr("GARAGE_CLOSE"), 200)
	close.pressed.connect(_close)
	top.add_child(close)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 20)
	outer.add_child(body)
	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	svc.size_flags_stretch_ratio = 1.3
	body.add_child(svc)
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	svc.add_child(_viewport)
	_build_showroom()
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(panel)
	_info = VBoxContainer.new()
	_info.add_theme_constant_override("separation", 8)
	panel.add_child(_info)

	_list = HBoxContainer.new()
	_list.add_theme_constant_override("separation", 10)
	outer.add_child(_list)
	_status = UiTheme.make_label("", 22, UiTheme.TEXT_DIM)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(_status)
	_refresh_list()


func _build_showroom() -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 30, 0)
	light.light_energy = 1.2
	_viewport.add_child(light)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.7, 0.75, 0.85)
	env.environment.ambient_light_energy = 0.6
	_viewport.add_child(env)
	var floor_mi := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 3.6
	disc.bottom_radius = 3.6
	disc.height = 0.12
	disc.radial_segments = 40
	floor_mi.mesh = disc
	floor_mi.material_override = MeshKit.material(Color(0.32, 0.34, 0.38), false, 0.6)
	floor_mi.position = Vector3(0, -0.06, 0)
	_viewport.add_child(floor_mi)
	_turntable = Node3D.new()
	_viewport.add_child(_turntable)
	var cam := Camera3D.new()
	cam.position = Vector3(5.4, 2.4, 5.4)
	cam.fov = 42.0
	_viewport.add_child(cam)
	cam.look_at(Vector3(0, 0.5, 0), Vector3.UP)


func _process(delta: float) -> void:
	if _turntable != null:
		_turntable.rotate_y(delta * 0.45)


func _show_car(car_id: String) -> void:
	_viewing = car_id
	for c in _turntable.get_children():
		c.queue_free()
	var def := VehicleRegistry.get_def(car_id)
	if def == null:
		return
	var car := CarFactory.create(def, {"input_source": CarInput.Source.SCRIPTED})
	car.freeze = true
	car.process_mode = Node.PROCESS_MODE_DISABLED
	_turntable.add_child(car)
	car.position = Vector3(0, def.wheel_radius + def.ride_height * 0.5, 0)
	_refresh_info()


func _refresh_list() -> void:
	for c in _list.get_children():
		c.queue_free()
	var owned := _owned()
	for def in VehicleRegistry.all():
		var mark := " ✓" if owned.has(def.id) else ""
		var b := UiTheme.make_button(tr(def.display_name_key) + mark, 230)
		if def.id == Game.selected_car_id:
			b.add_theme_color_override("font_color", UiTheme.ACCENT)
		var id := def.id
		b.pressed.connect(func() -> void: _show_car(id))
		_list.add_child(b)
	var p: Dictionary = Game.profile.profile if Game.profile != null else {}
	_header.text = tr("MENU_PROFILE") % [int(p.get("level", 1)), int(p.get("xp", 0)), int(p.get("xp_next", 100)),
		int(p.get("credits", 0))] if not p.is_empty() else tr("GARAGE_OFFLINE")


func _refresh_info() -> void:
	for c in _info.get_children():
		c.queue_free()
	var def := VehicleRegistry.get_def(_viewing)
	var cur := VehicleRegistry.get_def(Game.selected_car_id)
	if def == null:
		return
	_info.add_child(UiTheme.make_label(tr(def.display_name_key), 36))
	_info.add_child(UiTheme.make_label(tr("GARAGE_SPEC") % [tr("CAT_" + def.category.to_upper()), def.drive,
		roundi(def.top_speed_kph), def.accel_0_100_s, roundi(def.mass_kg)], 20, UiTheme.TEXT_DIM))
	var vals := stat_values(def)
	var cur_vals := stat_values(cur) if cur != null else vals
	for i in STATS.size():
		var row := HBoxContainer.new()
		var name_l := UiTheme.make_label(tr(STATS[i]), 22)
		name_l.custom_minimum_size = Vector2(190, 0)
		row.add_child(name_l)
		var bar := ProgressBar.new()
		bar.max_value = 1.0
		bar.value = vals[i]
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 18)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(bar)
		var diff := vals[i] - cur_vals[i]
		var dl := UiTheme.make_label("" if absf(diff) < 0.01 else ("+%d" % roundi(diff * 100.0) if diff > 0 else "%d" % roundi(diff * 100.0)),
			20, Color(0.5, 0.95, 0.5) if diff > 0 else Color(1.0, 0.55, 0.5))
		dl.custom_minimum_size = Vector2(60, 0)
		row.add_child(dl)
		_info.add_child(row)
	var owned := _owned().has(def.id)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	_info.add_child(buttons)
	if owned:
		if def.id != Game.selected_car_id:
			var sel := UiTheme.make_button(tr("GARAGE_SELECT"), 220)
			sel.pressed.connect(_select.bind(def.id))
			buttons.add_child(sel)
		else:
			buttons.add_child(UiTheme.make_label(tr("GARAGE_CURRENT"), 24, UiTheme.ACCENT))
		if def.price > 0 and _owned().size() > 1 and _has_lobby():
			var sell := UiTheme.make_button(tr("GARAGE_SELL") % roundi(def.price * 0.5), 260)
			sell.pressed.connect(_garage.bind("sell", def.id))
			buttons.add_child(sell)
	else:
		var buy := UiTheme.make_button(tr("GARAGE_BUY") % def.price, 300)
		buy.disabled = not _has_lobby()
		buy.pressed.connect(_garage.bind("buy", def.id))
		buttons.add_child(buy)
		var need := UiTheme.make_label(tr("GARAGE_NEED_LEVEL") % def.unlock_level, 20, UiTheme.TEXT_DIM)
		_info.add_child(need)
		if not _has_lobby():
			_status.text = tr("GARAGE_NEED_LOBBY")


func _select(car_id: String) -> void:
	if _has_lobby():
		await _garage("select", car_id)
	else:
		Game.set_selected_car(car_id)
		_refresh_list()
		_refresh_info()


func _garage(action: String, car_id: String) -> void:
	if _busy:
		return
	_busy = true
	_status.text = tr("GARAGE_WAIT")
	var r: Dictionary = await Game.profile.garage(action, car_id)
	_busy = false
	if bool(r["ok"]):
		Game.set_selected_car(String(Game.profile.profile.get("selected_car", Game.selected_car_id)))
		_status.text = tr("GARAGE_DONE_" + action.to_upper())
	else:
		var key := "GARAGE_ERR_" + String(r.get("error", "generic")).to_upper()
		_status.text = tr(key) if tr(key) != key else tr("LOBBY_ERR_GENERIC") % String(r.get("error", "?"))
	_refresh_list()
	_refresh_info()


func _close() -> void:
	closed.emit(Game.selected_car_id != _start_car)
	queue_free()
