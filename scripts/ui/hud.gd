class_name Hud
extends CanvasLayer
## In-drive HUD (GDD §12): speedometer + gear + nitro, touch controls, pause
## button, toast line, FPS overlay. No scrolling, nothing smaller than 48 dp.
## Mini-map, mission objective and partner status arrive in M2-M4.

signal pause_pressed

var car: CarController
var touch: TouchControls
var speedo: Speedometer
var debug: DebugOverlay
var _pause_btn: Button
var _toast: Label
var _toast_time := 0.0
var _root: Control
var _net_label: Label
## Online missions (M3): panel, countdown, arrow. null offline.
var mission_hud: MissionHud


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
	show_toast(tr("HINT_CONTROLS"), 6.0)


func apply_settings() -> void:
	touch.configure(Settings.get_string("controls", "scheme"), Settings.get_float("controls", "button_scale"))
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
	_toast.size = Vector2(vp.x * 0.7, 80)
	_toast.position = Vector2(vp.x * 0.15, 24.0 + mt)
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_net_label.position = Vector2(16.0 + ml, 12.0 + mt)
	debug.position = Vector2(16.0 + ml, 48.0 + mt)
	touch.layout()
