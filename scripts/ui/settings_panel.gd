class_name SettingsPanel
extends Control
## Modal settings overlay (main menu + pause menu). Every change is written to
## user://settings.cfg immediately; open screens react via Events.setting_changed.

signal closed

const QUALITY_IDS: Array[String] = ["", "low", "medium", "high"]
const QUALITY_KEYS: Array[String] = ["SET_QUALITY_AUTO", "SET_QUALITY_LOW", "SET_QUALITY_MEDIUM", "SET_QUALITY_HIGH"]
const SCHEME_IDS: Array[String] = ["buttons", "tilt", "stick"]
const SCHEME_KEYS: Array[String] = ["SET_SCHEME_BUTTONS", "SET_SCHEME_TILT", "SET_SCHEME_STICK"]
const FPS_IDS: Array[int] = [0, 30, 45, 60]
const FPS_KEYS: Array[String] = ["SET_FPS_AUTO", "30", "45", "60"]
const LANG_IDS: Array[String] = ["ru", "en"]
const LANG_KEYS: Array[String] = ["LANG_RU", "LANG_EN"]

var _rows: VBoxContainer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = UiTheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	Events.locale_changed.connect(_on_locale_changed)
	_build()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(940, 620)
	center.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	panel.add_child(vbox)

	var header := HBoxContainer.new()
	vbox.add_child(header)
	var title := UiTheme.make_label(tr("SET_TITLE"), 40)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := UiTheme.make_button(tr("SET_CLOSE"), 220)
	close.pressed.connect(_on_close)
	header.add_child(close)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 12)
	scroll.add_child(_rows)

	_section("SET_GRAPHICS")
	_option_row("SET_QUALITY", QUALITY_KEYS, QUALITY_IDS.find(Settings.get_string("graphics", "quality")),
		func(i: int) -> void: Settings.set_value("graphics", "quality", QUALITY_IDS[i]))
	_check_row("SET_SHOW_FPS", Settings.get_bool("graphics", "show_fps"),
		func(on: bool) -> void: Settings.set_value("graphics", "show_fps", on))
	_option_row("SET_FPS_LIMIT", FPS_KEYS, FPS_IDS.find(int(Settings.get_value("graphics", "fps_limit"))),
		func(i: int) -> void: Settings.set_value("graphics", "fps_limit", FPS_IDS[i]))

	_section("SET_CONTROLS")
	_option_row("SET_SCHEME", SCHEME_KEYS, SCHEME_IDS.find(Settings.get_string("controls", "scheme")),
		func(i: int) -> void: Settings.set_value("controls", "scheme", SCHEME_IDS[i]))
	_slider_row("SET_BUTTON_SCALE", 0.5, 1.5, 0.05, Settings.get_float("controls", "button_scale"),
		func(v: float) -> void: Settings.set_value("controls", "button_scale", v))
	_button_row("SET_HUD_EDIT", func() -> void: add_child(HudEditor.new()))
	_slider_row("SET_STEER_SPEED", 0.5, 2.0, 0.1, Settings.get_float("controls", "steer_speed"),
		func(v: float) -> void: Settings.set_value("controls", "steer_speed", v))
	_check_row("SET_AUTO_GAS", Settings.get_bool("controls", "auto_gas"),
		func(on: bool) -> void: Settings.set_value("controls", "auto_gas", on))
	_check_row("SET_TILT_INVERT", Settings.get_bool("controls", "tilt_invert"),
		func(on: bool) -> void: Settings.set_value("controls", "tilt_invert", on))
	_button_row("SET_TILT_CALIBRATE", _on_calibrate_tilt)

	_section("SET_CAMERA")
	_slider_row("SET_CAMERA_DISTANCE", 6.0, 8.0, 0.1, Settings.get_float("camera", "distance"),
		func(v: float) -> void: Settings.set_value("camera", "distance", v))
	_check_row("SET_CAMERA_AUTO", Settings.get_bool("camera", "auto_return"),
		func(on: bool) -> void: Settings.set_value("camera", "auto_return", on))
	_check_row("SET_CAMERA_HOOD", Settings.get_bool("camera", "hood"),
		func(on: bool) -> void: Settings.set_value("camera", "hood", on))

	_section("SET_SOUND")
	_slider_row("SET_MASTER_VOLUME", 0.0, 1.0, 0.05, Settings.get_float("audio", "master"),
		func(v: float) -> void: Settings.set_value("audio", "master", v))
	_slider_row("SET_SFX_VOLUME", 0.0, 1.0, 0.05, Settings.get_float("audio", "sfx"),
		func(v: float) -> void: Settings.set_value("audio", "sfx", v))
	_slider_row("SET_MUSIC_VOLUME", 0.0, 1.0, 0.05, Settings.get_float("audio", "music"),
		func(v: float) -> void: Settings.set_value("audio", "music", v))
	_check_row("SET_MUSIC_ON", Settings.get_bool("audio", "music_on"),
		func(on: bool) -> void: Settings.set_value("audio", "music_on", on))

	var tut := _button_row("SET_TUTORIAL", func() -> void: Settings.set_value("general", "tutorial_done", false))
	tut.pressed.connect(func() -> void:
		tut.text = tr("SET_TUTORIAL_DONE")
		tut.disabled = true)

	_section("SET_DEV")
	_text_row("SET_LOBBY_URL", Settings.get_string("network", "lobby_url"), "https://lobby.example.com",
		func(t: String) -> void: Settings.set_value("network", "lobby_url", t.strip_edges()))

	_section("SET_LANGUAGE")
	_option_row("SET_LANGUAGE", LANG_KEYS, LANG_IDS.find(I18n.get_locale().substr(0, 2)),
		func(i: int) -> void: I18n.set_locale.call_deferred(LANG_IDS[i]))


func _section(key: String) -> void:
	var l := UiTheme.make_label(tr(key), 30, UiTheme.ACCENT)
	_rows.add_child(l)


func _row(key: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	var l := UiTheme.make_label(tr(key))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(l)
	_rows.add_child(h)
	return h


func _option_row(key: String, item_keys: Array[String], selected: int, on_select: Callable) -> void:
	var h := _row(key)
	var ob := OptionButton.new()
	ob.custom_minimum_size = Vector2(380, 64)
	ob.focus_mode = Control.FOCUS_NONE
	for i in item_keys.size():
		ob.add_item(tr(item_keys[i]), i)
	ob.select(maxi(selected, 0))
	ob.item_selected.connect(on_select)
	h.add_child(ob)


func _check_row(key: String, value: bool, on_toggle: Callable) -> void:
	var h := _row(key)
	var cb := CheckButton.new()
	cb.custom_minimum_size = Vector2(120, 64)
	cb.focus_mode = Control.FOCUS_NONE
	cb.button_pressed = value
	cb.toggled.connect(on_toggle)
	h.add_child(cb)


func _slider_row(key: String, lo: float, hi: float, step: float, value: float, on_change: Callable) -> void:
	var h := _row(key)
	var s := HSlider.new()
	s.custom_minimum_size = Vector2(380, 64)
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.focus_mode = Control.FOCUS_NONE
	s.value_changed.connect(on_change)
	h.add_child(s)


func _text_row(key: String, value: String, placeholder: String, on_change: Callable) -> void:
	var h := _row(key)
	var e := LineEdit.new()
	e.custom_minimum_size = Vector2(460, 64)
	e.text = value
	e.placeholder_text = placeholder
	e.text_changed.connect(on_change)
	h.add_child(e)


func _button_row(key: String, on_press: Callable) -> Button:
	var h := _row(key)
	var b := UiTheme.make_button(tr("SET_DO"), 220)
	b.pressed.connect(on_press)
	h.add_child(b)
	return b


func _on_calibrate_tilt() -> void:
	Settings.set_value("controls", "tilt_zero_deg", CarInput.raw_tilt_deg())
	Events.toast.emit(tr("TOAST_TILT_CALIBRATED"))


## Owners call this on Android "back" while the panel is open.
func close() -> void:
	_on_close()


func _on_close() -> void:
	closed.emit()
	queue_free()


func _on_locale_changed(_locale: String) -> void:
	_build.call_deferred()
