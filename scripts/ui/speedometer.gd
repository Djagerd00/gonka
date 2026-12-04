class_name Speedometer
extends Control
## Speed digits + arc, gear and nitro bar (GDD §12 HUD). Custom-drawn, no textures.

const START := PI * 0.75 # 135 deg (bottom-left)
const SWEEP := PI * 1.5 # 270 deg

var car: CarController
var _shown_speed := -1
var _shown_gear := 0
var _shown_nitro := -1.0
var _arc := 0.0
var _shown_draft := false
var _shown_damage := 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(230, 230)


func _process(delta: float) -> void:
	if car == null or not is_instance_valid(car):
		return
	var speed := int(roundf(car.speed_kmh))
	var arc_target := clampf(car.speed_kmh / maxf(car.def.top_speed_kph * 1.1, 1.0), 0.0, 1.0)
	_arc = lerpf(_arc, arc_target, clampf(delta * 10.0, 0.0, 1.0))
	var nitro := car.nitro / CarController.NITRO_MAX
	var draft := car.draft > 0.3
	var dmg := int(car.damage / 10.0) * 10
	if (speed != _shown_speed or car.gear != _shown_gear or absf(nitro - _shown_nitro) > 0.01 or absf(_arc - arc_target) > 0.002
			or draft != _shown_draft or dmg != _shown_damage):
		_shown_draft = draft
		_shown_damage = dmg
		_shown_speed = speed
		_shown_gear = car.gear
		_shown_nitro = nitro
		queue_redraw()


func _draw() -> void:
	if car == null:
		return
	var c := Vector2(size.x * 0.5, size.y * 0.5)
	var r := minf(size.x, size.y) * 0.42
	draw_circle(c, r + 10.0, Color(0.03, 0.05, 0.07, 0.45))
	draw_arc(c, r, START, START + SWEEP, 64, Color(1, 1, 1, 0.18), 12.0, true)
	var col := Color(0.98, 0.55, 0.24).lerp(Color(1.0, 0.25, 0.2), clampf((_arc - 0.7) / 0.3, 0.0, 1.0))
	if car.nitro_active:
		col = Color(0.35, 0.85, 1.0)
	if _arc > 0.003:
		draw_arc(c, r, START, START + SWEEP * _arc, 64, col, 12.0, true)
	var font := get_theme_default_font()
	draw_string(font, Vector2(0.0, c.y + 14.0), str(_shown_speed), HORIZONTAL_ALIGNMENT_CENTER, size.x, 56, Color.WHITE)
	draw_string(font, Vector2(0.0, c.y + 40.0), tr("HUD_KMH"), HORIZONTAL_ALIGNMENT_CENTER, size.x, 18, Color(1, 1, 1, 0.75))
	var gear_text := tr("HUD_GEAR_R") if car.gear < 0 else str(car.gear)
	draw_string(font, Vector2(0.0, c.y - 34.0), gear_text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 26, Color(1, 1, 1, 0.85))
	# Nitro bar under the dial.
	var bw := r * 1.3
	var bar := Rect2(c.x - bw * 0.5, c.y + r * 0.78, bw, 10.0)
	draw_rect(bar, Color(1, 1, 1, 0.15))
	var fill := bar
	fill.size.x = bw * clampf(_shown_nitro, 0.0, 1.0)
	draw_rect(fill, Color(0.35, 0.85, 1.0, 0.95))
	# M9: slipstream and damage notes above the dial.
	if _shown_draft:
		draw_string(font, Vector2(0.0, c.y - r - 18.0), tr("HUD_SLIPSTREAM"), HORIZONTAL_ALIGNMENT_CENTER, size.x, 20,
			Color(0.35, 0.85, 1.0))
	if _shown_damage >= 30:
		draw_string(font, Vector2(0.0, c.y + r + 34.0), tr("HUD_DAMAGE") % _shown_damage, HORIZONTAL_ALIGNMENT_CENTER, size.x, 18,
			Color(1.0, 0.55, 0.4))
