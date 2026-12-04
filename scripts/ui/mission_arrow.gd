class_name MissionArrow
extends Control
## Arrow under the mission panel pointing (relative to the camera) at the next
## checkpoint, with the distance below it.

var _angle := 0.0
var _distance := 0.0


func _ready() -> void:
	custom_minimum_size = Vector2(80, 96)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func update_target(target: Vector3, from: Vector3, cam: Camera3D) -> void:
	var dir := target - from
	_distance = Vector2(dir.x, dir.z).length()
	if cam != null:
		var local := cam.global_transform.basis.inverse() * dir
		_angle = atan2(local.x, -local.z)
	queue_redraw()


func _draw() -> void:
	var c := Vector2(size.x * 0.5, 34.0)
	var pts := PackedVector2Array([Vector2(0, -28), Vector2(20, 18), Vector2(0, 8), Vector2(-20, 18)])
	var rot := PackedVector2Array()
	for p in pts:
		rot.append(c + p.rotated(_angle))
	draw_colored_polygon(rot, Color(0, 0, 0, 0.45))
	var inner := PackedVector2Array()
	for p in pts:
		inner.append(c + (p * 0.82).rotated(_angle))
	draw_colored_polygon(inner, UiTheme.ACCENT)
	var font := get_theme_default_font()
	var text := tr("MISSION_DISTANCE") % _distance
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, 22).x
	draw_string_outline(font, Vector2(c.x - w * 0.5, 86), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, 6, Color(0, 0, 0, 0.7))
	draw_string(font, Vector2(c.x - w * 0.5, 86), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, UiTheme.TEXT)
