class_name RemoteCar
extends Node3D
## Another player's car (GDD §3 "Столкновения между игроками"): purely visual and
## kinematic, driven by NetInterpolator samples. No rigid body, so there is no
## rigid-vs-rigid desync; contact is a soft push applied by NetCarSync.

const GHOST_ALPHA := 0.55

var slot := -1
var def: VehicleDef
var nickname := ""
var ghost := false

var _wheels: Array[Node3D] = [] # steering pivots, FL FR RL RR
var _spins: Array[Node3D] = []
var _spin_angle := 0.0
var _label: Label3D
var _meshes: Array[GeometryInstance3D] = []


func setup(p_slot: int, p_def: VehicleDef, color: Color, p_nickname: String) -> void:
	slot = p_slot
	def = p_def
	nickname = p_nickname
	name = "Remote_%d" % slot
	var body := CarMeshGen.build_body(def, color)
	add_child(body)
	var wheel_mesh := CarMeshGen.wheel_mesh(def.wheel_radius, def.wheel_width)
	# Wheel centre at rest: spring rest length minus static compression g / (2 pi f)^2.
	var static_comp := 9.81 / pow(TAU * def.suspension_stiffness, 2.0)
	var wheel_y := def.mount_height - (def.ride_height - static_comp)
	for i in 4:
		var front := i < 2
		var side := -1.0 if i % 2 == 0 else 1.0
		var pivot := Node3D.new()
		pivot.position = Vector3(side * def.track_width * 0.5, wheel_y, -def.wheelbase * 0.5 if front else def.wheelbase * 0.5)
		add_child(pivot)
		var spin := Node3D.new()
		pivot.add_child(spin)
		var mi := MeshInstance3D.new()
		mi.mesh = wheel_mesh
		if side < 0.0:
			mi.rotation.y = PI
		spin.add_child(mi)
		_wheels.append(pivot)
		_spins.append(spin)
	_label = Label3D.new()
	_label.text = nickname
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.position = Vector3(0.0, def.body_center.y + def.body_size.y * 0.5 + 0.9, 0.0)
	_label.font_size = 56
	_label.outline_size = 12
	_label.pixel_size = 0.01
	_label.no_depth_test = true
	add_child(_label)
	for n in find_children("*", "GeometryInstance3D", true, false):
		if n != _label:
			_meshes.append(n as GeometryInstance3D)


## sample: NetInterpolator.sample() result.
func apply(sample: Dictionary, is_ghost: bool, delta: float) -> void:
	var mode: int = sample.get("mode", NetInterpolator.Mode.NONE)
	visible = mode != NetInterpolator.Mode.NONE
	if not visible:
		return
	var pos: Vector3 = sample["position"]
	var b := Basis.from_euler(Vector3(float(sample["pitch"]), float(sample["yaw"]), float(sample["roll"])))
	global_transform = Transform3D(b, pos)
	var speed := float(sample["speed_kmh"]) / 3.6
	if (int(sample["flags"]) & NetProtocol.Flag.REVERSE) != 0:
		speed = -speed
	_spin_angle = wrapf(_spin_angle - speed / def.wheel_radius * delta, -TAU, TAU)
	var steer_angle := float(sample["steer"]) * deg_to_rad(def.steering_max_deg) * 0.6
	for i in 4:
		_spins[i].rotation.x = _spin_angle
		if i < 2:
			_wheels[i].rotation.y = -steer_angle
	var frozen := mode == NetInterpolator.Mode.FROZEN
	set_ghost(is_ghost or frozen)


func set_ghost(value: bool) -> void:
	if value == ghost:
		return
	ghost = value
	for m in _meshes:
		m.transparency = 1.0 - GHOST_ALPHA if ghost else 0.0
	_label.text = (tr("NET_NO_LINK_TAG") % nickname) if ghost else nickname
	_label.modulate = Color(1, 1, 1, 0.6) if ghost else Color.WHITE
