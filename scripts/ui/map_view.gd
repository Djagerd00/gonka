class_name MapView
extends Control
## Map drawing shared by the HUD mini-map and the full map screen (GDD §5.1, §12):
## roads from data/maps (simplified polylines), places, mission starts, found secrets,
## the partner and the player. Mini-map mode: centred on the car, rotated with the
## camera, round. Full mode: the whole zone fits, north up; tapping a mission start
## marks it as the waypoint (the HUD arrow then points to it).

signal waypoint_chosen(pos: Vector3, label: String)

const ROAD_COLOR := Color(0.85, 0.85, 0.88)
const BG := Color(0.12, 0.2, 0.22, 0.78)
const LAND := Color(0.28, 0.42, 0.3, 0.9)

var minimap := true
var radius_m := 180.0 # mini-map: metres from the centre to the edge
var map: Dictionary = {}
var car: Node3D
var cam: Camera3D
var others: Array = [] # Array of Node3D (remote cars)
var missions: Array[MissionDef] = []
var show_missions := true
var found_secrets: Array = []
var waypoint := Vector3.INF
var _lines: Array[PackedVector2Array] = []
var _widths: PackedFloat32Array = PackedFloat32Array()
var _bounds := Rect2()


func setup(p_map: Dictionary, p_car: Node3D) -> void:
	map = p_map
	car = p_car
	missions = MissionRegistry.for_map(String(map.get("id", "")))
	_lines.clear()
	var idx := RoadIndex.from_map(map)
	for line in idx.roads:
		var pts := PackedVector2Array()
		var k := 0
		for s in line.samples:
			if k % 5 == 0:
				pts.append(Vector2(s.pos.x, s.pos.z))
			k += 1
		if line.closed and pts.size() > 0:
			pts.append(pts[0])
		elif line.samples.size() > 0:
			var last := line.samples[line.samples.size() - 1].pos
			pts.append(Vector2(last.x, last.z))
		_lines.append(pts)
		_widths.append(line.half_width * 2.0)
	var tp: Dictionary = map.get("terrain", {})
	var o: Array = tp.get("origin", [-256, -256])
	var sz: Array = tp.get("size", [512, 512])
	_bounds = Rect2(float(o[0]), float(o[1]), float(sz[0]), float(sz[1]))
	mouse_filter = Control.MOUSE_FILTER_IGNORE if minimap else Control.MOUSE_FILTER_STOP


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


## World xz -> local pixels.
func to_screen(p: Vector3) -> Vector2:
	if minimap:
		var c := car.global_position if car != null and is_instance_valid(car) else Vector3.ZERO
		var d := Vector2(p.x - c.x, p.z - c.z) * (size.x * 0.5 / radius_m)
		return size * 0.5 + d.rotated(-_heading())
	var scale := minf(size.x / _bounds.size.x, size.y / _bounds.size.y)
	var off := (size - _bounds.size * scale) * 0.5
	return off + (Vector2(p.x, p.z) - _bounds.position) * scale


func _heading() -> float:
	# Rotate so the camera looks "up" on the mini-map.
	var basis := cam.global_transform.basis if cam != null and is_instance_valid(cam) else Basis.IDENTITY
	var f := -basis.z
	return atan2(f.x, -f.z)


func _scale() -> float:
	if minimap:
		return size.x * 0.5 / radius_m
	return minf(size.x / _bounds.size.x, size.y / _bounds.size.y)


func _draw() -> void:
	var r := size.x * 0.5
	if minimap:
		draw_circle(size * 0.5, r, BG)
	else:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.1, 0.35, 0.45))
		var a := to_screen(Vector3(_bounds.position.x, 0, _bounds.position.y))
		var b := to_screen(Vector3(_bounds.end.x, 0, _bounds.end.y))
		draw_rect(Rect2(a, b - a), LAND)
	var sc := _scale()
	var center := size * 0.5
	for i in _lines.size():
		var w := maxf(2.0, _widths[i] * sc)
		var prev := Vector2.INF
		for p in _lines[i]:
			var cur := to_screen(Vector3(p.x, 0.0, p.y))
			if prev != Vector2.INF:
				if minimap:
					var seg := _clip(prev, cur, center, r - 2.0)
					if not seg.is_empty():
						draw_line(seg[0], seg[1], ROAD_COLOR, w, true)
				else:
					draw_line(prev, cur, ROAD_COLOR, w, true)
			prev = cur
	for pl: Dictionary in map.get("places", []):
		var pos: Array = pl["pos"]
		_dot(Vector3(float(pos[0]), 0, float(pos[1])), PlaceBuilder.color_of(String(pl["type"])), 7.0)
	if show_missions:
		for d in missions:
			_dot(d.start_pos, MissionView.COLOR_RALLY if d.is_rally() else MissionView.COLOR_SPRINT, 6.0)
	for s: Dictionary in map.get("secrets", []):
		if found_secrets.has(String(s["id"])):
			var pos: Array = s["pos"]
			_dot(Vector3(float(pos[0]), 0, float(pos[1])), SecretsView.STAR, 4.0)
	if waypoint != Vector3.INF:
		_dot(waypoint, Color(1, 1, 1), 8.0)
	# M9: the room's world event (GDD §9.3: shown on the map).
	if Game.net != null and not Game.net.world_event.is_empty():
		var pulse := 7.0 + 2.0 * sin(float(Time.get_ticks_msec()) / 200.0)
		_dot(Game.net.world_event["pos"], Color(1.0, 0.55, 0.1), pulse)
	for o in others:
		if is_instance_valid(o) and (o as Node3D).visible:
			_dot((o as Node3D).global_position, Color(0.4, 0.8, 1.0), 6.0)
	if car != null and is_instance_valid(car):
		var c := to_screen(car.global_position)
		var f := -car.global_transform.basis.z
		var ang := atan2(f.x, -f.z) - (_heading() if minimap else 0.0)
		var tri := PackedVector2Array([Vector2(0, -10), Vector2(7, 8), Vector2(-7, 8)])
		var pts := PackedVector2Array()
		for p in tri:
			pts.append(c + p.rotated(ang))
		draw_colored_polygon(pts, UiTheme.ACCENT)
	if minimap:
		draw_arc(size * 0.5, r, 0.0, TAU, 48, Color(1, 1, 1, 0.5), 2.0)


## Segment a-b clipped to the circle (c, r); [] if it lies outside.
static func _clip(a: Vector2, b: Vector2, c: Vector2, r: float) -> Array:
	var ina := a.distance_to(c) <= r
	var inb := b.distance_to(c) <= r
	if ina and inb:
		return [a, b]
	var d := b - a
	var f := a - c
	var qa := d.dot(d)
	if qa < 1e-6:
		return []
	var qb := 2.0 * f.dot(d)
	var qc := f.dot(f) - r * r
	var disc := qb * qb - 4.0 * qa * qc
	if disc < 0.0:
		return []
	var sq := sqrt(disc)
	var t0 := clampf((-qb - sq) / (2.0 * qa), 0.0, 1.0)
	var t1 := clampf((-qb + sq) / (2.0 * qa), 0.0, 1.0)
	if t1 <= t0:
		return []
	return [a + d * t0, a + d * t1]


func _dot(p: Vector3, color: Color, radius: float) -> void:
	var s := to_screen(p)
	if minimap and s.distance_to(size * 0.5) > size.x * 0.5 - radius:
		return
	draw_circle(s, radius + 1.5, Color(0, 0, 0, 0.6))
	draw_circle(s, radius, color)


func _gui_input(event: InputEvent) -> void:
	if minimap:
		return
	var pressed := (event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed) \
		or (event is InputEventMouseButton and (event as InputEventMouseButton).pressed)
	if not pressed:
		return
	var pos: Vector2 = event.position
	for d in missions:
		if to_screen(d.start_pos).distance_to(pos) < 28.0:
			waypoint = d.start_pos
			waypoint_chosen.emit(d.start_pos, tr(d.name_key))
			return
	for pl: Dictionary in map.get("places", []):
		var pp: Array = pl["pos"]
		var w := Vector3(float(pp[0]), 0, float(pp[1]))
		if to_screen(w).distance_to(pos) < 28.0:
			waypoint = w
			waypoint_chosen.emit(w, tr("PLACE_" + String(pl["type"]).to_upper()))
			return
