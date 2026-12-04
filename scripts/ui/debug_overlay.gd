class_name DebugOverlay
extends Label
## FPS / frame time / draw calls overlay (GDD §14), toggled in settings or by F3.
## Logs drops below 20 FPS (at most once per 5 s).

const DROP_FPS := 20.0
const DROP_LOG_INTERVAL := 5.0

var car: CarController
var quality := ""
var _accum := 0.0
var _since_drop_log := DROP_LOG_INTERVAL


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_font_size_override("font_size", 18)
	add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
	add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	add_theme_constant_override("outline_size", 4)
	Events.quality_applied.connect(func(p: String) -> void: quality = p)


func _process(delta: float) -> void:
	var fps := Engine.get_frames_per_second()
	_since_drop_log += delta
	if fps > 0.0 and fps < DROP_FPS and _since_drop_log >= DROP_LOG_INTERVAL:
		_since_drop_log = 0.0
		Log.warn("perf", "FPS drop: %.0f (quality=%s)" % [fps, quality])
	if not visible:
		return
	_accum += delta
	if _accum < 0.25:
		return
	_accum = 0.0
	var ms := 1000.0 / maxf(fps, 1.0)
	var draws := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var prims := int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var line := tr("DBG_STATS") % [fps, ms, draws, prims / 1000, quality]
	if car != null and is_instance_valid(car):
		line += "\n" + tr("DBG_CAR") % [car.speed_kmh, car.rpm, car.body_slip_deg, car.grounded_wheels]
	text = line


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_debug"):
		visible = not visible
