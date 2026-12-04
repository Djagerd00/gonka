class_name Hud
extends CanvasLayer
## In-drive HUD (GDD §12): speedometer + gear + nitro, touch controls, pause
## button, toast line, FPS overlay. No scrolling, nothing smaller than 48 dp.
## Mini-map, mission objective and partner status arrive in M2-M4.

signal pause_pressed
## The place button (garage / workshop / gas) was pressed (M4).
signal place_pressed

var car: CarController
var touch: TouchControls
var speedo: Speedometer
var debug: DebugOverlay
## Online missions (M3): panel, countdown, arrow. null offline.
var mission_hud: MissionHud
## M4: mini-map and the waypoint arrow (map screen marks).
var minimap: MapView
var waypoint := Vector3.INF
var _waypoint_arrow: MissionArrow
var _pause_btn: Button
var _place_btn: Button
var _toast: Label
var _toast_time := 0.0
var _root: Control
var _net_label: Label


func _ready() -> void:
	layer = 10
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UiTheme.get_theme()
	add_child(_root)

	touch = TouchControls.new()
	touch.name = "TouchControls"
	_root.add_child(touch)

	speedo = Speedometer.new()
	speedo.name = "Speedometer"
	_root.add_child(speedo)

	_pause_btn = Button.new()
	_pause_btn.name = "PauseButton"
	_pause_btn.text = tr("HUD_PAUSE")
	_pause_btn.focus_mode = Control.FOCUS_NONE
	_pause_btn.custom_minimum_size = Vector2(96, 76)
	_pause_btn.pressed.connect(func() -> void: pause_pressed.emit())
	_root.add_child(_pause_btn)
	touch.exclusions.append(_pause_btn)
	_place_btn = UiTheme.make_button("", 240)
	_place_btn.name = "PlaceButton"
	_place_btn.focus_mode = Control.FOCUS_NONE
	_place_btn.visible = false
	_place_btn.pressed.connect(func() -> void: place_pressed.emit())
	_root.add_child(_place_btn)
	touch.exclusions.append(_place_btn)

	_toast = UiTheme.make_label("", 26)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_toast.add_theme_constant_override("outline_size", 6)
	_toast.modulate.a = 0.0
	_root.add_child(_toast)

	debug = DebugOverlay.new()
	debug.name = "DebugOverlay"
	_root.add_child(debug)

	_net_label = UiTheme.make_label("", 22)
	_net_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_net_label.add_theme_constant_override("outline_size", 6)
	_net_label.visible = false
	_root.add_child(_net_label)

	Events.toast.connect(show_toast)
	get_viewport().size_changed.connect(_layout)
	_layout.call_deferred()


func set_car(c: CarController) -> void:
	car = c
	speedo.car = c
	debug.car = c
	if not TutorialHints.needed():
		show_toast(tr("HINT_CONTROLS"), 6.0)


func apply_settings() -> void:
	touch.configure(Settings.get_string("controls", "scheme"), Settings.get_float("controls", "button_scale"),
		Settings.get_value("controls", "layout"))
	debug.visible = Settings.get_bool("graphics", "show_fps")
	_layout()


## Online status line: nearest partner + link quality (GDD §12 HUD "статус напарника").
func set_net_info(partner: String, link: String) -> void:
	var text := partner
	if link != "":
		text = link if text == "" else "%s   %s" % [text, link]
	_net_label.visible = text != ""
	if _net_label.text != text:
		_net_label.text = text


## Shows the place button with `text`, or hides it when text is empty.
func set_place_action(text: String) -> void:
	_place_btn.visible = text != ""
	if text != "" and _place_btn.text != text:
		_place_btn.text = text


func setup_minimap(map: Dictionary, p_car: Node3D, cam: Camera3D) -> void:
	minimap = MapView.new()
	minimap.name = "MiniMap"
	minimap.minimap = true
	minimap.custom_minimum_size = Vector2(200, 200)
	minimap.size = Vector2(200, 200)
	minimap.cam = cam
	_root.add_child(minimap)
	_root.move_child(minimap, 0)
	minimap.setup(map, p_car)
	_waypoint_arrow = MissionArrow.new()
	_waypoint_arrow.visible = false
	_root.add_child(_waypoint_arrow)
	_layout()


func set_waypoint(pos: Vector3) -> void:
	waypoint = pos
	if minimap != null:
		minimap.waypoint = pos


func on_paused(paused: bool) -> void:
	touch.release_all()
	touch.visible = not paused
	_pause_btn.visible = not paused


func add_mission_hud(mh: MissionHud) -> void:
	mission_hud = mh
	_root.add_child(mh)
	_root.move_child(mh, 0) # below the touch pads and buttons


func show_toast(text: String, seconds: float = 2.5) -> void:
	_toast.text = text
	_toast.modulate.a = 1.0
	_toast_time = seconds


func _process(delta: float) -> void:
	if car != null and is_instance_valid(car):
		touch.set_nitro_fill(car.nitro / CarController.NITRO_MAX)
	if minimap != null and car != null and is_instance_valid(car):
		minimap.car = car
		var show := waypoint != Vector3.INF and (mission_hud == null or not mission_hud.panel_visible())
		_waypoint_arrow.visible = show
		if show:
			_waypoint_arrow.update_target(waypoint, car.global_position, get_viewport().get_camera_3d())
			if Vector2(waypoint.x - car.global_position.x, waypoint.z - car.global_position.z).length() < 25.0:
				set_waypoint(Vector3.INF)
				show_toast(tr("WAYPOINT_REACHED"))
	if mission_hud != null:
		# Toasts move below the mission panel while it is shown.
		var mt: float = UiTheme.safe_margins(get_viewport())["top"]
		_toast.position.y = (190.0 if mission_hud.panel_visible() else 24.0) + mt
	if _toast_time > 0.0:
		_toast_time -= delta
		if _toast_time < 0.5:
			_toast.modulate.a = clampf(_toast_time / 0.5, 0.0, 1.0)


func _layout() -> void:
	var vp := _root.get_viewport_rect().size
	var m := UiTheme.safe_margins(get_viewport())
	var ml: float = m["left"]
	var mr: float = m["right"]
	var mt: float = m["top"]
	var mb: float = m["bottom"]
	speedo.size = Vector2(230, 230)
	speedo.position = Vector2((vp.x - speedo.size.x) * 0.5, vp.y - speedo.size.y - 4.0 - mb)
	_pause_btn.size = _pause_btn.custom_minimum_size
	_pause_btn.position = Vector2(vp.x - _pause_btn.size.x - 24.0 - mr, 20.0 + mt)
	_place_btn.size = _place_btn.custom_minimum_size
	_place_btn.position = Vector2(vp.x - 264.0 - mr, 110.0 + mt)
	_toast.size = Vector2(vp.x * 0.7, 80)
	_toast.position = Vector2(vp.x * 0.15, 24.0 + mt)
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_net_label.position = Vector2(16.0 + ml, 12.0 + mt)
	debug.position = Vector2(16.0 + ml, 48.0 + mt)
	if minimap != null:
		minimap.position = Vector2(16.0 + ml, 44.0 + mt)
		debug.position = Vector2(16.0 + ml, 254.0 + mt)
		_waypoint_arrow.position = Vector2(vp.x * 0.5 - 40.0, 20.0 + mt)
	touch.layout()
