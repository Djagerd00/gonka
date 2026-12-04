class_name SecretsView
extends Node3D
## Secrets of the map (GDD §5.2, M4): a small spinning star at each hidden spot, shown
## only within 70 m and only until it is found (profile "secrets" list or this session).
## The server decides when it is found and pays the reward; this only draws.

const SHOW_WITHIN := 70.0
const STAR := Color(1.0, 0.82, 0.25)

var _stars := {} # id -> Node3D
var _found := {}
var _car: Node3D


func setup(secrets: Array, heightfield: TerrainBuilder.Heightfield, car: Node3D, found: Array) -> void:
	_car = car
	for id in found:
		_found[String(id)] = true
	var mesh := _star_mesh()
	for s: Dictionary in secrets:
		var pos: Array = s["pos"]
		var x := float(pos[0])
		var z := float(pos[1])
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.position = Vector3(x, heightfield.get_height(x, z) + 1.6, z)
		mi.visible = false
		add_child(mi)
		_stars[String(s["id"])] = mi


func set_car(car: Node3D) -> void:
	_car = car


func mark_found(id: String) -> void:
	_found[id] = true
	if _stars.has(id):
		(_stars[id] as Node3D).visible = false


func is_found(id: String) -> bool:
	return _found.has(id)


func _process(delta: float) -> void:
	if _car == null or not is_instance_valid(_car):
		return
	var p := _car.global_position
	for id: String in _stars:
		var n: Node3D = _stars[id]
		n.visible = not _found.has(id) and n.position.distance_to(p) < SHOW_WITHIN
		if n.visible:
			n.rotate_y(delta * 2.0)


static func _star_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts := []
	for k in 10:
		var r := 0.9 if k % 2 == 0 else 0.4
		var a := TAU * float(k) / 10.0
		pts.append(Vector3(sin(a) * r, cos(a) * r, 0.0))
	for k in 10:
		var a: Vector3 = pts[k]
		var b: Vector3 = pts[(k + 1) % 10]
		MeshKit.tri(st, Vector3(0, 0, 0.18), a, b, STAR, Vector3.BACK)
		MeshKit.tri(st, Vector3(0, 0, -0.18), a, b, STAR.darkened(0.15), Vector3.FORWARD)
	var mesh := ArrayMesh.new()
	var mat := MeshKit.material(Color.WHITE, true, 0.3)
	mat.emission_enabled = true
	mat.emission = STAR
	mat.emission_energy_multiplier = 0.6
	MeshKit.commit(st, mesh, mat)
	return mesh
