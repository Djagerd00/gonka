class_name MapScreen
extends CanvasLayer
## Full map (GDD §12 "Карта"): the zone with roads, places, mission starts, found
## secrets, the partner and the player. Tap a mission or a place to mark it: the HUD
## arrow points there until you arrive.

signal closed

var view: MapView
var _hint: Label


func setup(map: Dictionary, car: Node3D, others: Array, found: Array, waypoint: Vector3) -> void:
	layer = 22
	process_mode = Node.PROCESS_MODE_ALWAYS
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.theme = UiTheme.get_theme()
	add_child(root)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.08, 0.1, 0.95)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var m := UiTheme.safe_margins(root.get_viewport())
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 24.0 + float(m["left"])
	v.offset_right = -24.0 - float(m["right"])
	v.offset_top = 12.0 + float(m["top"])
	v.offset_bottom = -12.0 - float(m["bottom"])
	root.add_child(v)
	var top := HBoxContainer.new()
	v.add_child(top)
	var title := UiTheme.make_label(tr("MAP_TITLE"), 34)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var close := UiTheme.make_button(tr("GARAGE_CLOSE"), 200)
	close.pressed.connect(func() -> void:
		closed.emit()
		queue_free()
	)
	top.add_child(close)
	view = MapView.new()
	view.minimap = false
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.setup(map, car)
	view.others = others
	view.found_secrets = found
	view.waypoint = waypoint
	v.add_child(view)
	_hint = UiTheme.make_label(tr("MAP_HINT"), 22, UiTheme.TEXT_DIM)
	v.add_child(_hint)
	view.waypoint_chosen.connect(func(_p: Vector3, label: String) -> void: _hint.text = tr("MAP_MARKED") % label)
