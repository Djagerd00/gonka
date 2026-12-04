class_name PauseMenu
extends CanvasLayer
## Pause overlay: resume, put the car back on the road, settings, leave the mission
## (online, M3), main menu.

signal resume_requested
signal reset_requested
## Online: the player leaves the running mission (shown only while in one).
signal leave_mission_requested
signal map_requested

var _panel: Control
var _settings: SettingsPanel
var _leave_btn: Button
var _mission_active := false


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	Events.locale_changed.connect(func(_l: String) -> void: _build.call_deferred())
	_build()


func _build() -> void:
	if _panel != null:
		_panel.queue_free()
	_panel = Control.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.theme = UiTheme.get_theme()
	add_child(_panel)
	if is_instance_valid(_settings):
		move_child(_settings, get_child_count() - 1)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(center)
	var box := PanelContainer.new()
	center.add_child(box)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 16)
	box.add_child(v)
	var title := UiTheme.make_label(tr("PAUSE_TITLE"), 44)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)
	var items := [
		["PAUSE_RESUME", func() -> void: resume_requested.emit()],
		["PAUSE_RESET_CAR", func() -> void: reset_requested.emit()],
		["PAUSE_MAP", func() -> void: map_requested.emit()],
		["PAUSE_SETTINGS", _open_settings],
		["PAUSE_MAIN_MENU", Game.goto_menu],
	]
	for it in items:
		var b := UiTheme.make_button(tr(String(it[0])), 440)
		var cb: Callable = it[1]
		b.pressed.connect(cb)
		v.add_child(b)
	_leave_btn = UiTheme.make_button(tr("PAUSE_LEAVE_MISSION"), 440)
	_leave_btn.pressed.connect(func() -> void: leave_mission_requested.emit())
	_leave_btn.visible = _mission_active
	v.add_child(_leave_btn)
	v.move_child(_leave_btn, 4)


func set_mission_active(active: bool) -> void:
	_mission_active = active
	if is_instance_valid(_leave_btn):
		_leave_btn.visible = active


func set_open(open: bool) -> void:
	visible = open
	if not open and is_instance_valid(_settings):
		_settings.close()


func is_settings_open() -> bool:
	return is_instance_valid(_settings)


func close_settings() -> void:
	if is_instance_valid(_settings):
		_settings.close()


func _open_settings() -> void:
	if is_instance_valid(_settings):
		return
	_settings = SettingsPanel.new()
	add_child(_settings)
