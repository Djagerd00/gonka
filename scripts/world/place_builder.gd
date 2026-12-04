class_name PlaceBuilder
extends RefCounted
## Low-poly places of the hub (GDD §5.2): garage, workshop, gas station, parking — a pad
## with a building and a sign. Pure geometry; the world turns them into stops (HUD
## button) and the map shows them.

const PAD := Color(0.42, 0.42, 0.44)
const LINES := Color(0.95, 0.95, 0.9)
const COLORS := {
	"garage": Color(0.26, 0.55, 0.85), "workshop": Color(0.95, 0.6, 0.2),
	"gas": Color(0.85, 0.2, 0.2), "parking": Color(0.3, 0.7, 0.45),
}


static func color_of(kind: String) -> Color:
	return COLORS.get(kind, Color(0.8, 0.8, 0.8))


static func build(kind: String, radius: float, label: String) -> Node3D:
	var root := StaticBody3D.new()
	root.collision_layer = PhysicsLayers.WORLD
	root.collision_mask = 0
	root.set_meta("surface", "asphalt")
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var solid := SurfaceTool.new()
	solid.begin(Mesh.PRIMITIVE_TRIANGLES)
	var accent := color_of(kind)
	# Pad: a flat octagon slightly above the terrain.
	var c := Vector3(0.0, 0.06, 0.0)
	for k in 8:
		var a0 := TAU * float(k) / 8.0
		var a1 := TAU * float(k + 1) / 8.0
		MeshKit.tri(st, c, c + Vector3(cos(a0), 0.0, sin(a0)) * radius, c + Vector3(cos(a1), 0.0, sin(a1)) * radius, PAD, Vector3.UP)
	match kind:
		"garage", "workshop":
			# Building behind the pad (north), open towards the road.
			var w := radius * 1.4
			MeshKit.box(solid, Vector3(0.0, 2.6, -radius - 3.0), Vector3(w, 5.2, 6.0), Color(0.92, 0.9, 0.86))
			MeshKit.box(solid, Vector3(0.0, 5.5, -radius - 3.0), Vector3(w + 0.6, 0.6, 6.6), accent)
			MeshKit.box(st, Vector3(0.0, 2.0, -radius + 0.05), Vector3(w * 0.55, 3.6, 0.1), accent.darkened(0.35))
		"gas":
			MeshKit.box(st, Vector3(0.0, 4.6, 0.0), Vector3(radius * 1.4, 0.5, radius * 0.9), accent)
			for x: float in [-radius * 0.5, radius * 0.5]:
				MeshKit.box(solid, Vector3(x, 2.2, 0.0), Vector3(0.4, 4.4, 0.4), Color(0.9, 0.9, 0.9))
				MeshKit.box(solid, Vector3(x, 0.7, 1.2), Vector3(0.6, 1.4, 0.5), accent.darkened(0.2))
		"parking":
			for k in range(-2, 3):
				var x := float(k) * 3.0
				MeshKit.box(st, Vector3(x, 0.08, 0.0), Vector3(0.15, 0.02, radius * 0.9), LINES)
	var mesh := ArrayMesh.new()
	MeshKit.commit(st, mesh, MeshKit.material(Color.WHITE, true, 0.8))
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)
	var solid_mesh := ArrayMesh.new()
	MeshKit.commit(solid, solid_mesh, MeshKit.material(Color.WHITE, true, 0.8))
	if solid_mesh.get_surface_count() > 0:
		var smi := MeshInstance3D.new()
		smi.mesh = solid_mesh
		root.add_child(smi)
		var cs := CollisionShape3D.new()
		cs.shape = solid_mesh.create_trimesh_shape()
		root.add_child(cs)
	var sign := Label3D.new()
	sign.text = label
	sign.position = Vector3(0.0, 8.0, -radius)
	sign.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sign.font_size = 64
	sign.pixel_size = 0.02
	sign.outline_size = 16
	sign.modulate = accent.lightened(0.4)
	root.add_child(sign)
	return root
