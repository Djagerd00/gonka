class_name CarMeshGen
extends RefCounted
## Procedural low-poly car bodies (GDD §0.4, §6.3). Each style has its own silhouette;
## recolouring one mesh does NOT count as a new car. M1 ships the "hatch" style
## (Pico City); M4 adds sedan (Vela: separate trunk), coupe (Kestrel: long nose, low
## roof, ducktail) and rally (Taiga: roof scoop, big wing, mud flaps) through shape keys.
##
## Body space: forward = -Z, up = +Y, origin = suspension mount plane.
## The body bottom matches the collision box (def.body_center/body_size).

const GLASS := Color(0.13, 0.19, 0.24)
const TRIM := Color(0.1, 0.1, 0.11)
const HEADLIGHT := Color(1.0, 0.95, 0.8)
const TAILLIGHT := Color(0.85, 0.08, 0.06)
const PLATE := Color(0.92, 0.92, 0.88)
const TYRE := Color(0.08, 0.08, 0.09)
const HUB := Color(0.75, 0.77, 0.8)
## Rim styles (GDD §6.6: 4 kinds): [spokes, hub colour, spoke colour, cap share].
const RIMS := [
	[5, Color(0.75, 0.77, 0.8), Color(0.45, 0.47, 0.5), 0.58],
	[8, Color(0.15, 0.15, 0.17), Color(0.35, 0.35, 0.38), 0.62],
	[3, Color(0.85, 0.7, 0.3), Color(0.6, 0.48, 0.2), 0.55],
	[10, Color(0.92, 0.92, 0.95), Color(0.7, 0.72, 0.76), 0.66],
]

static var _wheel_cache: Dictionary = {}


## Returns a Node3D with one MeshInstance3D. Material slots: 0 paint, 1 glass, 2 trim, 3 head, 4 tail.
static func build_body(def: VehicleDef, paint: Color, trim: Color = TRIM) -> Node3D:
	var mesh := ArrayMesh.new()
	var s_paint := _st()
	var s_glass := _st()
	var s_trim := _st()
	var s_head := _st()
	var s_tail := _st()
	var shape := _shape_for(def)
	match def.mesh_style:
		_:
			_build_hatch(shape, s_paint, s_glass, s_trim, s_head, s_tail)
	var paint_mat := MeshKit.material(paint, false, 0.45)
	paint_mat.metallic = 0.15
	MeshKit.commit(s_paint, mesh, paint_mat)
	var glass_mat := MeshKit.material(GLASS, false, 0.15)
	glass_mat.metallic = 0.3
	MeshKit.commit(s_glass, mesh, glass_mat)
	MeshKit.commit(s_trim, mesh, MeshKit.material(trim, false, 0.8))
	MeshKit.commit(s_head, mesh, _emissive(HEADLIGHT, 1.2))
	MeshKit.commit(s_tail, mesh, _emissive(TAILLIGHT, 0.8))
	var mi := MeshInstance3D.new()
	mi.name = "BodyMesh"
	mi.mesh = mesh
	var root := Node3D.new()
	root.add_child(mi)
	return root


## Recolours a body built by build_body (slot 0 = paint).
static func set_paint(body: Node3D, paint: Color) -> void:
	var mi := body.get_node_or_null("BodyMesh") as MeshInstance3D
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return
	var mat := mi.mesh.surface_get_material(0) as StandardMaterial3D
	if mat != null:
		mat.albedo_color = paint


## Shared wheel mesh (tyre + hub cap on +X). Cached per size and rim style.
static func wheel_mesh(radius: float, width: float, rims: int = 0) -> ArrayMesh:
	var rim: Array = RIMS[clampi(rims, 0, RIMS.size() - 1)]
	var key := "%.3f|%.3f|%d" % [radius, width, rims]
	if _wheel_cache.has(key):
		var cached: ArrayMesh = _wheel_cache[key]
		return cached
	var mesh := ArrayMesh.new()
	var st := _st()
	MeshKit.cylinder_x(st, Vector3.ZERO, radius, width * 0.5, 12, TYRE, TYRE)
	MeshKit.commit(st, mesh, MeshKit.material(Color.WHITE, true, 0.9))
	var hub := _st()
	MeshKit.cylinder_x(hub, Vector3(width * 0.5 + 0.005, 0.0, 0.0), radius * float(rim[3]), 0.012, 10, rim[1], rim[1])
	# spokes as small boxes for a readable spin
	var spokes := int(rim[0])
	for k in spokes:
		var t := TAU * float(k) / float(spokes)
		var c := Vector3(width * 0.5 + 0.02, cos(t) * radius * 0.3, sin(t) * radius * 0.3)
		MeshKit.box(hub, c, Vector3(0.02, radius * 0.16, radius * 0.12), rim[2])
	var hub_mat := MeshKit.material(Color.WHITE, true, 0.35)
	hub_mat.metallic = 0.6
	MeshKit.commit(hub, mesh, hub_mat)
	_wheel_cache[key] = mesh
	return mesh


static func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


static func _emissive(color: Color, energy: float) -> StandardMaterial3D:
	var m := MeshKit.material(color, false, 0.4)
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


## Dimensions shared by all styles, overridable per car via def.body_shape.
static func _shape_for(def: VehicleDef) -> Dictionary:
	var s := {
		"length": def.body_size.z + 0.1,
		"width": def.body_size.x + 0.04,
		"bottom": def.body_center.y - def.body_size.y * 0.5,
		"belt": 0.28,
		"hood": 0.34,
		"roof": 0.9,
		"windshield_z": -0.45,
		"roof_front_z": 0.1,
		"roof_back": 0.32, # roof ends this far before the rear (hatch); larger = trunk
		"glass_back": 0.16,
		"hood_front": 0.28,
		"wing": 0.0, # rear wing height above the deck (0 = none)
		"ducktail": 0.0,
		"scoop": false,
		"flaps": false,
		"bed": false, # pickup bed behind the cab (M6)
		"rack": false, # roof rack
		"bullbar": false,
		"hood_scoop": false,
	}
	for k in def.body_shape:
		s[k] = def.body_shape[k]
	return s


static func _build_hatch(s: Dictionary, paint: SurfaceTool, glass: SurfaceTool, trim: SurfaceTool,
		head: SurfaceTool, tail: SurfaceTool) -> void:
	var length: float = s["length"]
	var width: float = s["width"]
	var bottom: float = s["bottom"]
	var belt: float = s["belt"]
	var hood: float = s["hood"]
	var roof: float = s["roof"]
	var ws_z: float = s["windshield_z"]
	var roof_fz: float = s["roof_front_z"]
	var hl := length * 0.5
	var hw := width * 0.5
	var col := Color.WHITE # paint comes from the material

	# Lower body: bottom -> widest -> belt line -> hood/trunk top.
	var r0 := MeshKit.ring(bottom, hw - 0.06, -hl + 0.14, hl - 0.1, 0.16)
	var r1 := MeshKit.ring(bottom + 0.22, hw, -hl, hl, 0.24)
	var r2 := MeshKit.ring(belt, hw - 0.03, -hl + 0.1, hl - 0.03, 0.26)
	var r3 := MeshKit.ring(hood, hw - 0.1, -hl + float(s["hood_front"]), hl - 0.09, 0.26)
	MeshKit.cap(paint, r0, col, Vector3.DOWN)
	MeshKit.loft(paint, r0, r1, col)
	MeshKit.loft(paint, r1, r2, col)
	MeshKit.loft(paint, r2, r3, col)
	MeshKit.cap(paint, r3, col, Vector3.UP)

	# Greenhouse: glass sides, painted roof slab.
	var roof_back: float = s["roof_back"]
	var c0 := MeshKit.ring(hood - 0.01, hw - 0.13, ws_z, hl - float(s["glass_back"]), 0.12)
	var c1 := MeshKit.ring(roof, hw - 0.25, roof_fz, hl - roof_back, 0.1)
	var c2 := MeshKit.ring(roof + 0.06, hw - 0.27, roof_fz + 0.03, hl - roof_back - 0.02, 0.1)
	MeshKit.loft(glass, c0, c1, col)
	MeshKit.loft(paint, c1, c2, col)
	MeshKit.cap(paint, c2, col, Vector3.UP)

	# Style details: ducktail, wing, roof scoop, mud flaps.
	var duck: float = s["ducktail"]
	if duck > 0.0:
		MeshKit.box(paint, Vector3(0.0, hood + duck * 0.5, hl - 0.2), Vector3(width - 0.3, duck, 0.3), col)
	var wing: float = s["wing"]
	if wing > 0.0:
		var wy := hood + wing
		MeshKit.box(trim, Vector3(0.0, wy, hl - 0.18), Vector3(width - 0.1, 0.05, 0.34), Color.WHITE)
		for side: float in [-1.0, 1.0]:
			MeshKit.box(trim, Vector3(side * (hw - 0.35), hood + wing * 0.5, hl - 0.18), Vector3(0.05, wing, 0.16), Color.WHITE)
	if bool(s["scoop"]):
		MeshKit.box(trim, Vector3(0.0, roof + 0.12, roof_fz + 0.25), Vector3(0.36, 0.1, 0.4), Color.WHITE)
	if bool(s["bed"]):
		var bed_len := roof_back - 0.25
		for side: float in [-1.0, 1.0]:
			MeshKit.box(paint, Vector3(side * (hw - 0.06), hood + 0.18, hl - 0.12 - bed_len * 0.5), Vector3(0.1, 0.36, bed_len), col)
		MeshKit.box(paint, Vector3(0.0, hood + 0.18, hl - 0.07), Vector3(width - 0.12, 0.36, 0.1), col)
		MeshKit.box(trim, Vector3(0.0, hood + 0.01, hl - 0.12 - bed_len * 0.5), Vector3(width - 0.3, 0.02, bed_len), Color.WHITE)
	if bool(s["rack"]):
		for z: float in [roof_fz + 0.15, hl - roof_back - 0.25]:
			MeshKit.box(trim, Vector3(0.0, roof + 0.16, z), Vector3(width - 0.5, 0.05, 0.06), Color.WHITE)
		for side: float in [-1.0, 1.0]:
			MeshKit.box(trim, Vector3(side * (hw - 0.3), roof + 0.16, (roof_fz + hl - roof_back) * 0.5),
				Vector3(0.05, 0.05, hl - roof_back - roof_fz), Color.WHITE)
	if bool(s["bullbar"]):
		MeshKit.box(trim, Vector3(0.0, bottom + 0.45, -hl - 0.12), Vector3(width - 0.4, 0.5, 0.08), Color.WHITE)
	if bool(s["hood_scoop"]):
		MeshKit.box(trim, Vector3(0.0, hood + 0.08, -hl * 0.45), Vector3(0.5, 0.14, 0.7), Color.WHITE)
	if bool(s["flaps"]):
		for side: float in [-1.0, 1.0]:
			MeshKit.box(trim, Vector3(side * (hw - 0.2), bottom + 0.05, hl * 0.55), Vector3(0.3, 0.22, 0.02), Color.WHITE)

	# Bumpers, grille, plate, mirrors.
	var bumper_y := bottom + 0.12
	MeshKit.box(trim, Vector3(0.0, bumper_y, -hl - 0.02), Vector3(width - 0.12, 0.16, 0.12), Color.WHITE)
	MeshKit.box(trim, Vector3(0.0, bumper_y, hl + 0.02), Vector3(width - 0.12, 0.16, 0.12), Color.WHITE)
	MeshKit.box(trim, Vector3(0.0, bottom + 0.34, -hl + 0.02), Vector3(0.62, 0.12, 0.06), Color.WHITE)
	MeshKit.box(head, Vector3(0.0, bumper_y + 0.12, hl + 0.035), Vector3(0.42, 0.11, 0.03), PLATE)
	for side: float in [-1.0, 1.0]:
		MeshKit.box(paint, Vector3(side * (hw + 0.04), hood + 0.16, ws_z + 0.12), Vector3(0.1, 0.08, 0.15), col)
		# lights
		MeshKit.box(head, Vector3(side * (hw - 0.3), bottom + 0.38, -hl + 0.04), Vector3(0.32, 0.12, 0.08), HEADLIGHT)
		MeshKit.box(tail, Vector3(side * (hw - 0.22), bottom + 0.42, hl - 0.02), Vector3(0.26, 0.12, 0.08), TAILLIGHT)
		# dark wheel arches hint (sill strip)
		MeshKit.box(trim, Vector3(side * (hw - 0.01), bottom + 0.06, 0.0), Vector3(0.04, 0.1, length * 0.42), Color.WHITE)
