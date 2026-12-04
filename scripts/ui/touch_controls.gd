class_name TouchControls
extends Control
## Multitouch driving controls (GDD §7). Every finger is tracked by its index,
## so steering, pedals and the camera work at the same time. Pads press the
## same input actions as the keyboard; CarInput only reads actions.
## Schemes: "buttons" (default), "tilt" (steer by accelerometer), "stick"
## (left half of the screen is a horizontal virtual stick).
## M8: each pad can be moved (`offsets`, saved as controls/layout); in `edit_mode` a
## finger drags the pad instead of pressing it (HudEditor).

signal layout_edited

const BASE := {
	"steer": 150.0, "steer_gap": 26.0,
	"gas_w": 150.0, "gas_h": 210.0,
	"brake": 124.0, "nitro": 112.0, "handbrake": 112.0,
	"edge": 30.0, "gap": 22.0,
}
const STICK_RANGE := 90.0

var scheme := "buttons"
var button_scale := 1.0
## Controls that must not start a camera drag (pause button...).
var exclusions: Array[Control] = []
## action -> Vector2 offset from the default place (GDD §7.1 "позиция перетаскиванием").
var offsets := {}
var edit_mode := false

var pads := {} # action -> TouchPad
var _fingers := {} # finger index -> Dictionary
var _action_count := {} # action -> fingers holding it
var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _stick_active := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_make_pad("steer_left", "", TouchPad.Shape.CIRCLE, TouchPad.Icon.LEFT, Color(0.8, 0.9, 1.0))
	_make_pad("steer_right", "", TouchPad.Shape.CIRCLE, TouchPad.Icon.RIGHT, Color(0.8, 0.9, 1.0))
	_make_pad("throttle", "CTRL_GAS", TouchPad.Shape.RECT, TouchPad.Icon.NONE, Color(0.45, 0.95, 0.5))
	_make_pad("brake", "CTRL_BRAKE", TouchPad.Shape.CIRCLE, TouchPad.Icon.NONE, Color(1.0, 0.45, 0.4))
	_make_pad("nitro", "CTRL_NITRO", TouchPad.Shape.CIRCLE, TouchPad.Icon.NONE, Color(0.35, 0.85, 1.0))
	_make_pad("handbrake", "CTRL_HANDBRAKE", TouchPad.Shape.CIRCLE, TouchPad.Icon.NONE, Color(1.0, 0.8, 0.3))
	resized.connect(layout)
	layout()


func _make_pad(action: String, label_key: String, shape: int, icon: int, tint: Color) -> void:
	var p := TouchPad.new()
	p.name = "Pad_" + action
	p.action = action
	p.label_key = label_key
	p.shape = shape
	p.icon = icon
	p.tint = tint
	add_child(p)
	pads[action] = p


func configure(p_scheme: String, p_scale: float, p_layout: Dictionary = {}) -> void:
	release_all()
	scheme = p_scheme
	button_scale = clampf(p_scale, 0.5, 1.5)
	offsets = layout_from_setting(p_layout)
	layout()


## Settings keep [x, y] lists (ConfigFile-friendly); the pads use Vector2.
static func layout_from_setting(d: Dictionary) -> Dictionary:
	var out := {}
	for k: String in d:
		var v: Variant = d[k]
		if v is Array and (v as Array).size() == 2:
			out[k] = Vector2(float(v[0]), float(v[1]))
	return out


func layout_to_setting() -> Dictionary:
	var out := {}
	for k: String in offsets:
		var v: Vector2 = offsets[k]
		if v.length() > 0.5:
			out[k] = [roundf(v.x), roundf(v.y)]
	return out


func set_nitro_fill(v: float) -> void:
	var p: TouchPad = pads.get("nitro")
	if p != null:
		p.fill = v


func layout() -> void:
	if pads.is_empty():
		return
	var s := button_scale
	var m := UiTheme.safe_margins(get_viewport())
	var ml: float = float(m["left"]) + float(BASE["edge"])
	var mr: float = float(m["right"]) + float(BASE["edge"])
	var mb: float = float(m["bottom"]) + float(BASE["edge"])
	var w := size.x
	var h := size.y
	var gap: float = float(BASE["gap"]) * s

	var d_steer: float = float(BASE["steer"]) * s
	var show_steer := scheme == "buttons"
	_place("steer_left", Vector2(ml, h - mb - d_steer), Vector2(d_steer, d_steer), show_steer)
	_place("steer_right", Vector2(ml + d_steer + float(BASE["steer_gap"]) * s, h - mb - d_steer),
		Vector2(d_steer, d_steer), show_steer)

	var gw: float = float(BASE["gas_w"]) * s
	var gh: float = float(BASE["gas_h"]) * s
	var gas_pos := Vector2(w - mr - gw, h - mb - gh)
	_place("throttle", gas_pos, Vector2(gw, gh), true)
	var db: float = float(BASE["brake"]) * s
	var brake_pos := Vector2(gas_pos.x - gap - db, h - mb - db)
	_place("brake", brake_pos, Vector2(db, db), true)
	var dn: float = float(BASE["nitro"]) * s
	_place("nitro", Vector2(gas_pos.x + (gw - dn) * 0.5, gas_pos.y - gap - dn), Vector2(dn, dn), true)
	var dh: float = float(BASE["handbrake"]) * s
	_place("handbrake", Vector2(brake_pos.x + (db - dh) * 0.5, brake_pos.y - gap - dh), Vector2(dh, dh), true)
	queue_redraw()


func _place(action: String, pos: Vector2, sz: Vector2, is_shown: bool) -> void:
	var p: TouchPad = pads[action]
	pos += offsets.get(action, Vector2.ZERO)
	if size.x > sz.x and size.y > sz.y:
		pos = pos.clamp(Vector2.ZERO, size - sz)
	p.position = pos
	p.size = sz
	p.visible = is_shown
	p.queue_redraw()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_finger_down(t.index, t.position)
		else:
			_finger_up(t.index)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		_finger_move(d.index, d.position, d.relative)


func _finger_down(idx: int, pos: Vector2) -> void:
	if _fingers.has(idx):
		_finger_up(idx)
	for c in exclusions:
		if is_instance_valid(c) and c.is_visible_in_tree() and c.get_global_rect().has_point(pos):
			return
	var pad := _pad_at(pos)
	if pad != null and edit_mode:
		_fingers[idx] = {"kind": "edit", "pad": pad}
		pad.pressed = true
		pad.queue_redraw()
		return
	if edit_mode:
		return
	if pad != null:
		_fingers[idx] = {"kind": "pad", "pad": pad}
		_press(pad)
		return
	if scheme == "stick" and pos.x < size.x * 0.45 and not _stick_active:
		_fingers[idx] = {"kind": "stick"}
		_stick_active = true
		_stick_origin = pos
		_stick_pos = pos
		queue_redraw()
		return
	_fingers[idx] = {"kind": "camera"}


func _finger_move(idx: int, pos: Vector2, rel: Vector2) -> void:
	if not _fingers.has(idx):
		return
	var f: Dictionary = _fingers[idx]
	var kind: String = f["kind"]
	if kind == "edit":
		var moved: TouchPad = f["pad"]
		offsets[moved.action] = offsets.get(moved.action, Vector2.ZERO) + rel
		layout()
		layout_edited.emit()
	elif kind == "pad":
		# Sliding a thumb from one pad to another switches (e.g. left <-> right, gas <-> brake).
		var pad := _pad_at(pos)
		var cur: TouchPad = f["pad"]
		if pad != null and pad != cur:
			_release(cur)
			f["pad"] = pad
			_press(pad)
	elif kind == "camera":
		Events.camera_drag.emit(rel)
	elif kind == "stick":
		_stick_pos = pos
		_update_stick()
		queue_redraw()


func _finger_up(idx: int) -> void:
	if not _fingers.has(idx):
		return
	var f: Dictionary = _fingers[idx]
	_fingers.erase(idx)
	var kind: String = f["kind"]
	if kind == "edit":
		var moved: TouchPad = f["pad"]
		moved.pressed = false
		moved.queue_redraw()
	elif kind == "pad":
		var cur: TouchPad = f["pad"]
		_release(cur)
	elif kind == "stick":
		_stick_active = false
		Input.action_release("steer_left")
		Input.action_release("steer_right")
		queue_redraw()


func _pad_at(pos: Vector2) -> TouchPad:
	var best: TouchPad = null
	var best_d := INF
	for key in pads:
		var p: TouchPad = pads[key]
		if not p.hit(pos):
			continue
		var d := p.center_global().distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = p
	return best


func _press(p: TouchPad) -> void:
	var n: int = int(_action_count.get(p.action, 0)) + 1
	_action_count[p.action] = n
	p.pressed = true
	Input.action_press(p.action)


func _release(p: TouchPad) -> void:
	var n: int = maxi(0, int(_action_count.get(p.action, 0)) - 1)
	_action_count[p.action] = n
	if n == 0:
		p.pressed = false
		Input.action_release(p.action)


func _update_stick() -> void:
	var v := clampf((_stick_pos.x - _stick_origin.x) / (STICK_RANGE * button_scale), -1.0, 1.0)
	if v > 0.03:
		Input.action_release("steer_left")
		Input.action_press("steer_right", v)
	elif v < -0.03:
		Input.action_release("steer_right")
		Input.action_press("steer_left", -v)
	else:
		Input.action_release("steer_left")
		Input.action_release("steer_right")


## Drops every finger and releases all actions (pause, scheme change, focus loss).
func release_all() -> void:
	_fingers.clear()
	_action_count.clear()
	_stick_active = false
	for key in pads:
		var p: TouchPad = pads[key]
		p.pressed = false
	InputSetup.release_all()
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		release_all()


func _draw() -> void:
	if scheme != "stick":
		return
	var r := STICK_RANGE * button_scale
	if _stick_active:
		draw_circle(_stick_origin, r, Color(0.05, 0.08, 0.1, 0.35))
		draw_arc(_stick_origin, r, 0.0, TAU, 48, Color(0.8, 0.9, 1.0, 0.6), 3.0, true)
		var knob := Vector2(clampf(_stick_pos.x, _stick_origin.x - r, _stick_origin.x + r), _stick_origin.y)
		draw_circle(knob, r * 0.42, Color(0.8, 0.9, 1.0, 0.7))
	else:
		# Hint where the stick lives.
		var y := size.y * 0.72
		var x := size.x * 0.2
		draw_arc(Vector2(x, y), r, 0.0, TAU, 48, Color(1, 1, 1, 0.18), 3.0, true)
