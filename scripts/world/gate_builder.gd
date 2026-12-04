class_name GateBuilder
extends RefCounted
## A zone gate (GDD §10.1): a sign with the zone and its level, and — while the zone is
## closed for this player — a striped boom across the road that blocks it.

const STRIPE_A := Color(0.95, 0.85, 0.2)
const STRIPE_B := Color(0.15, 0.15, 0.17)


static func build(half_width: float, level: int, zone_name: String, closed: bool) -> Node3D:
	var root := StaticBody3D.new()
	root.collision_layer = PhysicsLayers.WORLD
	root.collision_mask = 0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := half_width + 1.5
	for side: float in [-1.0, 1.0]:
		MeshKit.box(st, Vector3(side * w, 1.6, 0.0), Vector3(0.4, 3.2, 0.4), STRIPE_B)
	if closed:
		var n := 10
		for i in n:
			var x0 := -w + 2.0 * w * float(i) / float(n)
			MeshKit.box(st, Vector3(x0 + w / float(n), 1.1, 0.0), Vector3(2.0 * w / float(n), 0.35, 0.25),
				STRIPE_A if i % 2 == 0 else STRIPE_B)
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(w * 2.0, 2.2, 0.6)
		cs.shape = box
		cs.position = Vector3(0, 1.1, 0)
		root.add_child(cs)
	var mesh := ArrayMesh.new()
	MeshKit.commit(st, mesh, MeshKit.material(Color.WHITE, true, 0.7))
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)
	var sign := Label3D.new()
	sign.text = "%s\n%s" % [zone_name, TranslationServer.translate("ZONE_FROM_LEVEL") % level]
	sign.position = Vector3(0, 4.5, 0)
	sign.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sign.font_size = 64
	sign.pixel_size = 0.02
	sign.outline_size = 16
	sign.modulate = STRIPE_A if closed else Color(0.8, 1.0, 0.8)
	root.add_child(sign)
	return root
