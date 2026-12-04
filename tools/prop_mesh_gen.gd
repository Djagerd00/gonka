class_name PropMeshGen
extends RefCounted
## Procedural low-poly props: palms, bushes, rocks, pines, houses (GDD §0.4, §5.1).
## Scattered with MultiMeshInstance3D; only houses/large rocks get colliders.

const TRUNK := Color(0.55, 0.42, 0.3)
const PALM_LEAF := Color(0.3, 0.6, 0.32)
const BUSH := Color(0.36, 0.56, 0.28)
const ROCK := Color(0.6, 0.57, 0.52)
const PINE := Color(0.2, 0.42, 0.28)
const WALL_COLORS: Array[Color] = [Color(0.95, 0.9, 0.8), Color(0.45, 0.78, 0.8), Color(0.93, 0.72, 0.55), Color(0.98, 0.96, 0.92)]
const ROOF := Color(0.78, 0.36, 0.24)


static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


static func _finish(st: SurfaceTool) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	MeshKit.commit(st, mesh, MeshKit.material(Color.WHITE, true, 0.9))
	return mesh


static func palm() -> ArrayMesh:
	var st := _begin()
	# Slightly bent trunk from 3 frustums.
	var base := Vector3.ZERO
	var lean := Vector3(0.35, 0.0, 0.1)
	for i in 3:
		var r0 := 0.22 - 0.04 * i
		var r1 := 0.2 - 0.04 * i
		MeshKit.frustum_y(st, base, r0, r1, 2.0, 6, TRUNK, TRUNK)
		base += Vector3(0.0, 2.0, 0.0) + lean * float(i + 1) * 0.5
	var top := base + Vector3(0.0, 0.1, 0.0)
	# 6 drooping leaves: two triangles each.
	for k in 6:
		var t := TAU * float(k) / 6.0 + 0.3
		var d := Vector3(cos(t), 0.0, sin(t))
		var side := d.cross(Vector3.UP) * 0.45
		var tip := top + d * 2.6 + Vector3(0.0, -1.1, 0.0)
		var mid := top + d * 1.3 + Vector3(0.0, 0.25, 0.0)
		MeshKit.tri(st, top, mid + side, mid - side, PALM_LEAF, Vector3.UP)
		MeshKit.tri(st, mid + side, tip, mid - side, PALM_LEAF, Vector3.UP + d * 0.5)
	return _finish(st)


static func bush() -> ArrayMesh:
	var st := _begin()
	MeshKit.frustum_y(st, Vector3.ZERO, 0.9, 0.6, 0.7, 6, BUSH, BUSH.lightened(0.08), 0.2)
	MeshKit.frustum_y(st, Vector3(0.0, 0.7, 0.0), 0.6, 0.0, 0.6, 6, BUSH.lightened(0.05), BUSH, 0.6)
	return _finish(st)


static func rock() -> ArrayMesh:
	var st := _begin()
	MeshKit.frustum_y(st, Vector3(0.0, -0.3, 0.0), 1.0, 0.55, 1.1, 5, ROCK, ROCK.lightened(0.1), 0.4)
	return _finish(st)


static func pine() -> ArrayMesh:
	var st := _begin()
	MeshKit.frustum_y(st, Vector3.ZERO, 0.18, 0.14, 1.2, 5, TRUNK, TRUNK)
	MeshKit.frustum_y(st, Vector3(0.0, 1.0, 0.0), 1.5, 0.0, 2.6, 7, PINE, PINE)
	MeshKit.frustum_y(st, Vector3(0.0, 2.6, 0.0), 1.1, 0.0, 2.2, 7, PINE.lightened(0.05), PINE)
	return _finish(st)


## A small house: walls + gabled roof + door/windows. Returns a StaticBody3D with a box collider.
static func house(size: Vector3, wall: Color, yaw: float) -> StaticBody3D:
	var st := _begin()
	var w := size.x
	var d := size.z
	var h := size.y
	MeshKit.box(st, Vector3(0.0, h * 0.5, 0.0), Vector3(w, h, d), wall)
	# Gabled roof along X.
	var ov := 0.35
	var y0 := h
	var y1 := h + w * 0.35
	var a := Vector3(-w * 0.5 - ov, y0, -d * 0.5 - ov)
	var b := Vector3(w * 0.5 + ov, y0, -d * 0.5 - ov)
	var c := Vector3(w * 0.5 + ov, y0, d * 0.5 + ov)
	var e := Vector3(-w * 0.5 - ov, y0, d * 0.5 + ov)
	var r1 := Vector3(-w * 0.5 - ov, y1, 0.0)
	var r2 := Vector3(w * 0.5 + ov, y1, 0.0)
	MeshKit.quad(st, a, b, r2, r1, ROOF, Vector3(0.0, 1.0, -1.0))
	MeshKit.quad(st, e, c, r2, r1, ROOF, Vector3(0.0, 1.0, 1.0))
	MeshKit.tri(st, Vector3(-w * 0.5, y0, -d * 0.5), Vector3(-w * 0.5, y0, d * 0.5), Vector3(-w * 0.5, y1, 0.0), wall, Vector3.LEFT)
	MeshKit.tri(st, Vector3(w * 0.5, y0, -d * 0.5), Vector3(w * 0.5, y0, d * 0.5), Vector3(w * 0.5, y1, 0.0), wall, Vector3.RIGHT)
	MeshKit.quad(st, a, b, c, e, ROOF.darkened(0.3), Vector3.DOWN)
	# Door and windows on the +Z side.
	var dark := Color(0.2, 0.25, 0.3)
	MeshKit.box(st, Vector3(0.0, 1.0, d * 0.5 + 0.03), Vector3(1.0, 2.0, 0.06), Color(0.45, 0.3, 0.2))
	for sx: float in [-1.0, 1.0]:
		MeshKit.box(st, Vector3(sx * w * 0.3, h * 0.55, d * 0.5 + 0.03), Vector3(0.9, 0.8, 0.06), dark)
	var body := StaticBody3D.new()
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	body.set_meta("surface", "asphalt")
	body.rotation.y = yaw
	var mi := MeshInstance3D.new()
	mi.mesh = _finish(st)
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(w, h + w * 0.2, d)
	cs.shape = box
	cs.position = Vector3(0.0, (h + w * 0.2) * 0.5, 0.0)
	body.add_child(cs)
	return body


## MultiMesh of `mesh` at the given transforms (+ optional per-instance tint).
static func multimesh(mesh: Mesh, transforms: Array[Transform3D], tints: PackedColorArray = PackedColorArray()) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = tints.size() == transforms.size() and not tints.is_empty()
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, tints[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mmi
