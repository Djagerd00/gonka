class_name RoadBuilder
extends RefCounted
## Road from a spline in data/maps/*.json (GDD §5.1): mesh, lane markings,
## collider and evenly spaced samples (used for terrain flattening, respawn,
## mini-map and — from M7 — the NPC navigation graph).
##
## JSON: {"id", "closed", "width", "surface", "speed_limit", "points": [[x,y,z], ...],
##        "layer": 0, "structures": [{"type": "bridge"|"tunnel", "from": m, "to": m}]}
## layer lifts the whole road by 2 cm per step so overlapping junctions do not flicker.
## Points are Catmull-Rom control points (tools/sim/track_check.py checks radii).

const SAMPLE_STEP := 2.0
const SHOULDER := 1.0
const SKIRT_OUT := 2.5
const SKIRT_DOWN := 1.6
const DASH_LEN := 3.0
const DASH_GAP := 4.0
const LINE_W := 0.15
const ASPHALT := Color(0.25, 0.26, 0.28)
const SHOULDER_COLOR := Color(0.36, 0.36, 0.37)
const SKIRT_COLOR := Color(0.66, 0.58, 0.43)
const LINE_WHITE := Color(0.95, 0.95, 0.92)
const LINE_YELLOW := Color(0.98, 0.78, 0.22)
## Road colour by surface (M6: gravel and dirt in the forest, snow and ice in the mountains).
const SURFACE_COLORS := {
	"asphalt": Color(0.25, 0.26, 0.28), "gravel": Color(0.56, 0.52, 0.46), "dirt": Color(0.5, 0.38, 0.26),
	"snow": Color(0.9, 0.92, 0.95), "ice": Color(0.72, 0.86, 0.95),
}


class RoadSample:
	var pos: Vector3
	var tangent: Vector3 # unit, along the driving direction
	var right: Vector3 # unit, horizontal
	var dist: float
	var structure := "" # "bridge" / "tunnel" / ""


## Result of build(): everything the world needs to know about one road.
class Road:
	var id: String
	var node: StaticBody3D
	var curve: Curve3D
	var samples: Array[RoadSample] = []
	var length: float
	var half_width: float
	var closed: bool
	var surface: String
	var structures: Array = []

	## Index of the sample closest to `p` (horizontal distance).
	func nearest_index(p: Vector3) -> int:
		var best := 0
		var best_d := INF
		for i in samples.size():
			var s := samples[i]
			var d := Vector2(s.pos.x - p.x, s.pos.z - p.z).length_squared()
			if d < best_d:
				best_d = d
				best = i
		return best

	## Transform on the road centre at sample `i`, facing the driving direction, raised by `lift`.
	func transform_at(i: int, lift: float = 1.0) -> Transform3D:
		var s := samples[clampi(i, 0, samples.size() - 1)]
		var flat := Vector3(s.tangent.x, 0.0, s.tangent.z).normalized()
		return Transform3D(Basis.looking_at(flat, Vector3.UP), s.pos + Vector3.UP * lift)

	func index_at_distance(d: float) -> int:
		if samples.is_empty():
			return 0
		var step := length / float(samples.size())
		if closed:
			d = fposmod(d, length)
		return clampi(roundi(d / step), 0, samples.size() - 1)


static func make_curve(points: Array, closed: bool) -> Curve3D:
	var pts: Array[Vector3] = []
	for p in points:
		pts.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	var curve := Curve3D.new()
	curve.bake_interval = 0.5
	var n := pts.size()
	if n < 2:
		return curve
	var count := n + 1 if closed else n
	for i in count:
		var idx := i % n
		var prev := pts[(idx - 1 + n) % n] if (closed or idx > 0) else pts[idx]
		var next := pts[(idx + 1) % n] if (closed or idx < n - 1) else pts[idx]
		var t := (next - prev) / 6.0
		curve.add_point(pts[idx], -t, t)
	return curve


static func sample_curve(curve: Curve3D, closed: bool, step: float = SAMPLE_STEP) -> Array[RoadSample]:
	var out: Array[RoadSample] = []
	var length := curve.get_baked_length()
	if length <= 0.0:
		return out
	var count := maxi(2, ceili(length / step))
	var real_step := length / float(count)
	var total := count if closed else count + 1
	for i in total:
		var d := minf(float(i) * real_step, length)
		var s := RoadSample.new()
		s.dist = d
		s.pos = curve.sample_baked(d, true)
		var da := d - 1.0
		var db := d + 1.0
		if closed:
			da = fposmod(da, length)
			db = fposmod(db, length)
		else:
			da = maxf(da, 0.0)
			db = minf(db, length)
		var tan := curve.sample_baked(db, true) - curve.sample_baked(da, true)
		if tan.length_squared() < 1e-6:
			tan = Vector3.FORWARD
		s.tangent = tan.normalized()
		var flat := Vector3(s.tangent.x, 0.0, s.tangent.z)
		if flat.length_squared() < 1e-6:
			flat = Vector3.FORWARD
		s.right = flat.normalized().cross(Vector3.UP).normalized()
		out.append(s)
	return out


static func build(spec: Dictionary) -> Road:
	var road := Road.new()
	road.id = String(spec.get("id", "road"))
	road.closed = bool(spec.get("closed", false))
	road.half_width = float(spec.get("width", 9.0)) * 0.5
	road.surface = String(spec.get("surface", "asphalt"))
	var points: Array = spec.get("points", [])
	road.curve = make_curve(points, road.closed)
	road.samples = sample_curve(road.curve, road.closed)
	road.length = road.curve.get_baked_length()
	road.structures = spec.get("structures", [])
	var lift := 0.02 * float(spec.get("layer", 0))
	for smp in road.samples:
		smp.pos.y += lift
		for st_v: Dictionary in road.structures:
			if smp.dist >= float(st_v.get("from", 0.0)) and smp.dist <= float(st_v.get("to", -1.0)):
				smp.structure = String(st_v.get("type", ""))

	var body := StaticBody3D.new()
	body.name = "Road_%s" % road.id
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	body.set_meta("surface", road.surface)
	road.node = body
	if road.samples.size() < 2:
		return road

	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_build_surface(st, road)
	MeshKit.commit(st, mesh, MeshKit.material(Color.WHITE, true, 0.92))

	var lines := ArrayMesh.new()
	var ls := SurfaceTool.new()
	ls.begin(Mesh.PRIMITIVE_TRIANGLES)
	if road.surface == "asphalt":
		_build_lines(ls, road)
	MeshKit.commit(ls, lines, MeshKit.material(Color.WHITE, true, 0.6))

	var mi := MeshInstance3D.new()
	mi.name = "Surface"
	mi.mesh = mesh
	body.add_child(mi)
	var li := MeshInstance3D.new()
	li.name = "Markings"
	li.mesh = lines
	li.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(li)

	var shape := mesh.create_trimesh_shape()
	shape.backface_collision = true
	var cs := CollisionShape3D.new()
	cs.name = "Collider"
	cs.shape = shape
	body.add_child(cs)
	if not road.structures.is_empty():
		StructureBuilder.build(road, body)
	return road


static func _pair_count(road: Road) -> int:
	return road.samples.size() if road.closed else road.samples.size() - 1


static func _build_surface(st: SurfaceTool, road: Road) -> void:
	var hw := road.half_width
	var n := road.samples.size()
	for i in _pair_count(road):
		var a := road.samples[i]
		var b := road.samples[(i + 1) % n]
		var a_l := a.pos - a.right * hw
		var a_r := a.pos + a.right * hw
		var b_l := b.pos - b.right * hw
		var b_r := b.pos + b.right * hw
		MeshKit.quad(st, a_l, a_r, b_r, b_l, SURFACE_COLORS.get(road.surface, ASPHALT), Vector3.UP)
		for side: float in [-1.0, 1.0]:
			var a_in := a.pos + a.right * hw * side
			var b_in := b.pos + b.right * hw * side
			var a_sh := a.pos + a.right * (hw + SHOULDER) * side + Vector3(0.0, -0.04, 0.0)
			var b_sh := b.pos + b.right * (hw + SHOULDER) * side + Vector3(0.0, -0.04, 0.0)
			var shoulder: Color = SHOULDER_COLOR if road.surface == "asphalt" else SURFACE_COLORS.get(road.surface, SHOULDER_COLOR).darkened(0.1)
			MeshKit.quad(st, a_in, a_sh, b_sh, b_in, shoulder, Vector3.UP)
			var a_sk := a.pos + a.right * (hw + SHOULDER + SKIRT_OUT) * side + Vector3(0.0, -SKIRT_DOWN, 0.0)
			var b_sk := b.pos + b.right * (hw + SHOULDER + SKIRT_OUT) * side + Vector3(0.0, -SKIRT_DOWN, 0.0)
			var out := a.right * side + Vector3.UP * 0.6
			MeshKit.quad(st, a_sh, a_sk, b_sk, b_sh, SKIRT_COLOR, out)


static func _build_lines(st: SurfaceTool, road: Road) -> void:
	var hw := road.half_width
	var n := road.samples.size()
	var lift := Vector3(0.0, 0.035, 0.0)
	# Solid edge lines.
	for i in _pair_count(road):
		var a := road.samples[i]
		var b := road.samples[(i + 1) % n]
		for side: float in [-1.0, 1.0]:
			var o1 := (hw - 0.35) * side
			var o2 := (hw - 0.35 - LINE_W) * side
			MeshKit.quad(st, a.pos + a.right * o1 + lift, a.pos + a.right * o2 + lift,
				b.pos + b.right * o2 + lift, b.pos + b.right * o1 + lift, LINE_WHITE, Vector3.UP)
	# Dashed centre line.
	var d := 0.0
	var end_d := road.length - (0.0 if road.closed else DASH_LEN)
	while d < end_d:
		var p1 := road.curve.sample_baked(d, true)
		var p2 := road.curve.sample_baked(minf(d + DASH_LEN, road.length), true)
		var dir := p2 - p1
		dir.y = 0.0
		if dir.length_squared() > 0.01:
			var r := dir.normalized().cross(Vector3.UP) * (LINE_W * 0.5)
			MeshKit.quad(st, p1 - r + lift, p1 + r + lift, p2 + r + lift, p2 - r + lift, LINE_YELLOW, Vector3.UP)
		d += DASH_LEN + DASH_GAP
