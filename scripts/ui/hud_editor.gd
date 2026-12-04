class_name HudEditor
extends CanvasLayer
## Driving-button layout editor (GDD §7.1: size 50-150 % and position by dragging). The
## real TouchControls in edit mode: drag a pad to move it; size comes from the
## "button size" slider. Saved to controls/layout when closed with "Done".

signal closed

var touch: TouchControls


func _ready() -> void:
	layer = 40
	process_mode = Node.PROCESS_MODE_ALWAYS
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.theme = UiTheme.get_theme()
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.08, 0.1, 0.75)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	touch = TouchControls.new()
	root.add_child(touch)
	touch.configure(Settings.get_string("controls", "scheme"), Settings.get_float("controls", "button_scale"),
		Settings.get_value("controls", "layout"))
	touch.edit_mode = true
	var top := VBoxContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.offset_top = 40.0 + float(UiTheme.safe_margins(get_viewport())["top"])
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.alignment = BoxContainer.ALIGNMENT_CENTER
	top.add_theme_constant_override("separation", 14)
	root.add_child(top)
	var hint := UiTheme.make_label(tr("HUD_EDIT_HINT"), 28)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	top.add_child(hint)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 20)
	top.add_child(row)
	var reset := UiTheme.make_button(tr("HUD_EDIT_RESET"), 240)
	reset.pressed.connect(func() -> void:
		touch.offsets.clear()
		touch.layout())
	row.add_child(reset)
	var done := UiTheme.make_button(tr("HUD_EDIT_DONE"), 240)
	done.pressed.connect(close)
	row.add_child(done)
	touch.exclusions.append(reset)
	touch.exclusions.append(done)


func close() -> void:
	Settings.set_value("controls", "layout", touch.layout_to_setting())
	closed.emit()
	queue_free()
