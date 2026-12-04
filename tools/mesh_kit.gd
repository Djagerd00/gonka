class_name MeshKit
extends RefCounted
## Low-poly geometry helpers on top of SurfaceTool (flat normals, vertex colours).
## Winding is fixed automatically from an "outward" hint, so generators never
## have to think about Godot's clockwise front faces.


## Triangle a-b-c facing `out` (if out is ZERO the given order must already be clockwise from the front).
static func tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, color: Color, out: Vector3 = Vector3.ZERO) -> void:
	var n := (c - a).cross(b - a)
	if n.length_squared() < 1e-12:
		return
	if out != Vector3.ZERO and n.dot(out) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	st.set_color(color)
	st.set_normal(n.normalized())
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)


## Quad a-b-c-d (cyclic order, either direction) facing `out`.
static func quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, out: Vector3) -> void:
	tri(st, a, b, c, color, out)
	tri(st, a, c, d, color, out)


static func box(st: SurfaceTool, center: Vector3, size: Vector3, color: Color) -> void:
	var h := size * 0.5
	var p := [
		center + Vector3(-h.x, -h.y, -h.z), center + Vector3(h.x, -h.y, -h.z),
		center + Vector3(h.x, -h.y, h.z), center + Vector3(-h.x, -h.y, h.z),
		center + Vector3(-h.x, h.y, -h.z), center + Vector3(h.x, h.y, -h.z),
		center + Vector3(h.x, h.y, h.z), center + Vector3(-h.x, h.y, h.z),
	]
	quad(st, p[0], p[1], p[2], p[3], color, Vector3.DOWN)
	quad(st, p[4], p[5], p[6], p[7], color, Vector3.UP)
	quad(st, p[0], p[1], p[5], p[4], color, Vector3.FORWARD)
	quad(st, p[3], p[2], p[6], p[7], color, Vector3.BACK)
	quad(st, p[0], p[3], p[7], p[4], color, Vector3.LEFT)
	quad(st, p[1], p[2], p[6], p[5], color, Vector3.RIGHT)


## Horizontal ring (convex polygon) at height y: rectangle x in [-xh, xh], z in [zf, zr]
## with chamfered corners. Points go around in a consistent order.
static func ring(y: float, xh: float, zf: float, zr: float, chamfer: float = 0.0) -> PackedVector3Array:
	var r := PackedVector3Array()
	var c := minf(chamfer, minf(xh, (zr - zf) * 0.5) * 0.9)
	if c <= 0.001:
		r.append(Vector3(-xh, y, zf))
		r.append(Vector3(xh, y, zf))
		r.append(Vector3(xh, y, zr))
		r.append(Vector3(-xh, y, zr))
		return r
	r.append(Vector3(-xh + c, y, zf))
	r.append(Vector3(xh - c, y, zf))
	r.append(Vector3(xh, y, zf + c))
	r.append(Vector3(xh, y, zr - c))
	r.append(Vector3(xh - c, y, zr))
	r.append(Vector3(-xh + c, y, zr))
	r.append(Vector3(-xh, y, zr - c))
	r.append(Vector3(-xh, y, zf + c))
	return r


static func ring_center(r: PackedVector3Array) -> Vector3:
	var s := Vector3.ZERO
	for p in r:
		s += p
	return s / maxf(1.0, float(r.size()))


## Side walls between two rings with the same point count (convex shapes).
static func loft(st: SurfaceTool, a: PackedVector3Array, b: PackedVector3Array, color: Color) -> void:
	var n := mini(a.size(), b.size())
	var axis := (ring_center(a) + ring_center(b)) * 0.5
	for i in n:
		var j := (i + 1) % n
		var mid := (a[i] + a[j] + b[i] + b[j]) * 0.25
		var out := mid - axis
		out.y = 0.0
		if out.length_squared() < 1e-6:
			out = Vector3.UP
		quad(st, a[i], a[j], b[j], b[i], color, out)


## Fan cap over a ring, facing `out` (UP or DOWN).
static func cap(st: SurfaceTool, r: PackedVector3Array, color: Color, out: Vector3) -> void:
	var c := ring_center(r)
	var n := r.size()
	for i in n:
		tri(st, c, r[i], r[(i + 1) % n], color, out)


## Cylinder along X (wheels, trunks after rotation): radius, half width, sides.
static func cylinder_x(st: SurfaceTool, center: Vector3, radius: float, half_w: float, sides: int,
		band_color: Color, cap_color: Color, caps: bool = true) -> void:
	var outer := PackedVector3Array()
	var inner := PackedVector3Array()
	for k in sides:
		var t := TAU * float(k) / float(sides)
		var off := Vector3(0.0, cos(t) * radius, sin(t) * radius)
		outer.append(center + Vector3(half_w, 0.0, 0.0) + off)
		inner.append(center + Vector3(-half_w, 0.0, 0.0) + off)
	for k in sides:
		var j := (k + 1) % sides
		var mid := (outer[k] + outer[j]) * 0.5
		var out := mid - center
		out.x = 0.0
		quad(st, outer[k], outer[j], inner[j], inner[k], band_color, out)
	if caps:
		var c_out := center + Vector3(half_w, 0.0, 0.0)
		var c_in := center - Vector3(half_w, 0.0, 0.0)
		for k in sides:
			var j := (k + 1) % sides
			tri(st, c_out, outer[k], outer[j], cap_color, Vector3.RIGHT)
			tri(st, c_in, inner[k], inner[j], cap_color, Vector3.LEFT)


## Vertical cone/frustum along Y (trees, rocks, posts).
static func frustum_y(st: SurfaceTool, base: Vector3, r_bottom: float, r_top: float, height: float, sides: int,
		color: Color, top_color: Color, yaw: float = 0.0) -> void:
	var bot := PackedVector3Array()
	var top := PackedVector3Array()
	for k in sides:
		var t := yaw + TAU * float(k) / float(sides)
		var d := Vector3(cos(t), 0.0, sin(t))
		bot.append(base + d * r_bottom)
		top.append(base + Vector3(0.0, height, 0.0) + d * r_top)
	var axis := base + Vector3(0.0, height * 0.5, 0.0)
	for k in sides:
		var j := (k + 1) % sides
		var mid := (bot[k] + bot[j] + top[k] + top[j]) * 0.25
		var out := mid - axis
		out.y = 0.0
		if r_top <= 0.001:
			tri(st, bot[k], bot[j], top[k], color, out)
		else:
			quad(st, bot[k], bot[j], top[j], top[k], color, out)
	if r_top > 0.001:
		cap(st, top, top_color, Vector3.UP)


static func material(color: Color = Color.WHITE, vertex_colors: bool = true, roughness: float = 0.85) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.vertex_color_use_as_albedo = vertex_colors
	m.roughness = roughness
	m.metallic = 0.0
	return m


## Commits a SurfaceTool as a new surface of `mesh` with material `mat`.
static func commit(st: SurfaceTool, mesh: ArrayMesh, mat: Material) -> void:
	var before := mesh.get_surface_count()
	st.commit(mesh)
	if mesh.get_surface_count() > before:
		mesh.surface_set_material(before, mat)
