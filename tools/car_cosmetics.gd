class_name CarCosmetics
extends RefCounted
## Bought looks on top of a body (GDD §6.6 P2, M9): spoiler (lip / wing), decals
## (hood+roof stripes, side stripe, door number), body kit (skirts, splitter, diffuser)
## and neon underglow. Built from the same shape numbers as CarMeshGen so they sit on
## every silhouette. `fit` = {"spoiler": "wing", "decal": "stripes", "kit": "sport", "neon": "cyan"}.

const SLOTS: Array[String] = ["spoiler", "decal", "kit", "neon"]
const NEON := {"cyan": Color(0.2, 0.9, 1.0), "magenta": Color(1.0, 0.25, 0.85), "lime": Color(0.55, 1.0, 0.2),
	"orange": Color(1.0, 0.55, 0.15)}


static func build(def: VehicleDef, fit: Dictionary, paint: Color) -> Node3D:
	var root := Node3D.new()
	root.name = "Cosmetics"
	var s := CarMeshGen._shape_for(def)
	var length: float = s["length"]
	var width: float = s["width"]
	var bottom: float = s["bottom"]
	var hood: float = s["hood"]
	var roof: float = s["roof"]
	var hl := length * 0.5
	var hw := width * 0.5
	var trim := CarMeshGen._st()
	var deco := CarMeshGen._st()
	var body := CarMeshGen._st()
	var w := Color.WHITE
	# Decal colour contrasts with the paint.
	var deco_col := Color(0.95, 0.95, 0.92) if paint.get_luminance() < 0.55 else Color(0.08, 0.08, 0.1)
	match String(fit.get("spoiler", "")):
		"lip":
			MeshKit.box(body, Vector3(0.0, hood + 0.06, hl - 0.12), Vector3(width - 0.3, 0.08, 0.22), w)
		"wing":
			MeshKit.box(trim, Vector3(0.0, hood + 0.42, hl - 0.2), Vector3(width - 0.05, 0.05, 0.36), w)
			for side: float in [-1.0, 1.0]:
				MeshKit.box(trim, Vector3(side * (hw - 0.3), hood + 0.21, hl - 0.2), Vector3(0.05, 0.42, 0.18), w)
				MeshKit.box(trim, Vector3(side * (hw - 0.04), hood + 0.4, hl - 0.2), Vector3(0.03, 0.16, 0.4), w)
	match String(fit.get("decal", "")):
		"stripes":
			for side: float in [-1.0, 1.0]:
				MeshKit.box(deco, Vector3(side * 0.16, hood + 0.006, -hl * 0.45), Vector3(0.14, 0.01, hl * 0.9), w)
				MeshKit.box(deco, Vector3(side * 0.16, roof + 0.066, (float(s["roof_front_z"]) + hl - float(s["roof_back"])) * 0.5),
					Vector3(0.14, 0.01, hl - float(s["roof_back"]) - float(s["roof_front_z"])), w)
		"side":
			for side: float in [-1.0, 1.0]:
				MeshKit.box(deco, Vector3(side * (hw + 0.006), bottom + 0.32, 0.0), Vector3(0.01, 0.1, length * 0.8), w)
		"number":
			for side: float in [-1.0, 1.0]:
				MeshKit.box(deco, Vector3(side * (hw + 0.006), (bottom + float(s["belt"])) * 0.5 + 0.1, 0.0),
					Vector3(0.01, 0.42, 0.42), w)
				var num := Label3D.new()
				num.text = "%d" % (def.id.hash() % 90 + 10)
				num.font_size = 96
				num.pixel_size = 0.0028
				num.modulate = paint if deco_col.get_luminance() > 0.5 else Color(0.95, 0.95, 0.92)
				num.outline_size = 0
				num.position = Vector3(side * (hw + 0.015), (bottom + float(s["belt"])) * 0.5 + 0.1, 0.0)
				num.rotation_degrees.y = 90.0 * side
				root.add_child(num)
	if String(fit.get("kit", "")) == "sport":
		for side: float in [-1.0, 1.0]:
			MeshKit.box(trim, Vector3(side * (hw + 0.02), bottom + 0.06, 0.0), Vector3(0.08, 0.1, length * 0.62), w)
		MeshKit.box(trim, Vector3(0.0, bottom + 0.03, -hl - 0.04), Vector3(width - 0.2, 0.04, 0.22), w)
		MeshKit.box(trim, Vector3(0.0, bottom + 0.08, hl + 0.02), Vector3(width - 0.5, 0.12, 0.12), w)
	var mesh := ArrayMesh.new()
	MeshKit.commit(trim, mesh, MeshKit.material(CarMeshGen.TRIM, false, 0.6))
	MeshKit.commit(deco, mesh, MeshKit.material(deco_col, false, 0.5))
	var pm := MeshKit.material(paint, false, 0.45)
	MeshKit.commit(body, mesh, pm)
	if mesh.get_surface_count() > 0:
		var mi := MeshInstance3D.new()
		mi.name = "CosmeticMesh"
		mi.mesh = mesh
		root.add_child(mi)
	var neon := String(fit.get("neon", ""))
	if NEON.has(neon):
		var c: Color = NEON[neon]
		var strip := MeshInstance3D.new()
		strip.name = "Neon"
		var bm := BoxMesh.new()
		bm.size = Vector3(width - 0.3, 0.03, length - 0.6)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = c
		mat.emission_enabled = true
		mat.emission = c
		mat.emission_energy_multiplier = 3.0
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		bm.material = mat
		strip.mesh = bm
		strip.position = Vector3(0.0, bottom - 0.02, 0.0)
		strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(strip)
		var light := OmniLight3D.new()
		light.name = "NeonLight"
		light.light_color = c
		light.light_energy = 3.0
		light.omni_range = 3.2
		light.shadow_enabled = false
		light.position = Vector3(0.0, bottom - 0.1, 0.0)
		root.add_child(light)
	return root
