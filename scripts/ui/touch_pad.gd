class_name TouchPad
extends Control
## One on-screen control (steer arrow, pedal, nitro...). Purely visual: input is
## handled by TouchControls with per-finger tracking (GDD §7.2).

enum Shape { CIRCLE, RECT }
enum Icon { NONE, LEFT, RIGHT }

var action := ""
var label_key := ""
var shape: int = Shape.CIRCLE
var icon: int = Icon.NONE
var tint := Color(1, 1, 1)
var pressed := false:
	set(value):
		if pressed != value:
			pressed = value
			queue_redraw()
## 0..1 fill (nitro charge); < 0 = no fill bar.
var fill := -1.0:
	set(value):
		if not is_equal_approx(fill, value):
			fill = value
			queue_redraw()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	var bg := Color(0.05, 0.08, 0.1, 0.42)
	var edge := Color(tint.r, tint.g, tint.b, 0.75)
	if pressed:
		bg = Color(tint.r, tint.g, tint.b, 0.55)
		edge = Color(1, 1, 1, 0.95)
	var c := size * 0.5
	if shape == Shape.CIRCLE:
		var radius := minf(size.x, size.y) * 0.5
		draw_circle(c, radius, bg)
		draw_arc(c, radius - 2.0, 0.0, TAU, 48, edge, 4.0, true)
		if fill >= 0.0:
			draw_arc(c, radius - 9.0, -PI * 0.5, -PI * 0.5 + TAU * clampf(fill, 0.0, 1.0), 40,
				Color(0.35, 0.85, 1.0, 0.95), 7.0, true)
	else:
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.set_corner_radius_all(int(minf(size.x, size.y) * 0.18))
		sb.border_color = edge
		sb.set_border_width_all(4)
		sb.anti_aliasing = true
		draw_style_box(sb, r)
	if icon == Icon.LEFT or icon == Icon.RIGHT:
		var s := minf(size.x, size.y) * 0.22
		var dir := -1.0 if icon == Icon.LEFT else 1.0
		var pts := PackedVector2Array([
			c + Vector2(dir * s, 0.0),
			c + Vector2(-dir * s * 0.7, -s),
			c + Vector2(-dir * s * 0.7, s),
		])
		draw_colored_polygon(pts, Color(1, 1, 1, 0.92))
	if label_key != "":
		var font := get_theme_default_font()
		var fs := int(clampf(minf(size.x, size.y) * 0.2, 14.0, 30.0))
		var text := tr(label_key)
		var y := c.y + float(fs) * 0.35
		draw_string(font, Vector2(0.0, y), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs, Color(1, 1, 1, 0.95))


## Hit test in canvas coordinates with a forgiving margin for thumbs.
func hit(pos: Vector2, margin: float = 14.0) -> bool:
	return visible and get_global_rect().grow(margin).has_point(pos)


func center_global() -> Vector2:
	return get_global_rect().get_center()
