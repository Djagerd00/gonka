class_name ChaseCamera
extends Node3D
## Third-person spring camera (GDD §7.3): 6-8 m behind, ~2.5 m high, FOV 65->80
## with speed, +10 deg on nitro, collides with the world, orbit by finger drag,
## returns behind the car 2 s after the last touch.

const FOV_MIN := 65.0
const FOV_MAX := 80.0
const FOV_NITRO := 10.0
const PITCH_DEG := -14.0
const PIVOT_HEIGHT := 1.0
const ORBIT_SENS := 0.006 # rad per pixel
const RETURN_DELAY := 2.0

var target: CarController
var distance := 7.0
var auto_return := true
## M9: view from the hood (no orbit, follows the body's pitch and roll).
var hood := false
var camera: Camera3D

var _arm: SpringArm3D
var _yaw := 0.0
var _orbit_yaw := 0.0
var _orbit_pitch := 0.0
var _since_drag := 100.0
var _fov := FOV_MIN


func _ready() -> void:
	top_level = true
	_arm = SpringArm3D.new()
	_arm.name = "Arm"
	_arm.spring_length = distance
	_arm.margin = 0.3
	_arm.collision_mask = PhysicsLayers.WORLD
	var sphere := SphereShape3D.new()
	sphere.radius = 0.35
	_arm.shape = sphere
	add_child(_arm)
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = FOV_MIN
	camera.near = 0.1
	camera.far = 400.0
	camera.current = true
	_arm.add_child(camera)
	Events.camera_drag.connect(_on_drag)
	if target != null:
		snap()


func set_target(car: CarController) -> void:
	target = car
	_arm.clear_excluded_objects()
	_arm.add_excluded_object(car.get_rid())
	snap()


## Jump behind the target instantly (spawn / respawn).
func snap() -> void:
	if target == null or _arm == null:
		return
	_yaw = _heading_yaw()
	_orbit_yaw = 0.0
	_orbit_pitch = 0.0
	global_position = target.global_position + Vector3(0.0, PIVOT_HEIGHT, 0.0)
	_apply_rotation()


func _physics_process(delta: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	if hood:
		_hood_view(delta)
		return
	var want_pos := target.global_position + Vector3(0.0, PIVOT_HEIGHT, 0.0)
	global_position = global_position.lerp(want_pos, clampf(delta * 14.0, 0.0, 1.0))
	if target.forward_speed > -1.0 or target.speed_kmh < 4.0:
		_yaw = lerp_angle(_yaw, _heading_yaw(), clampf(delta * 5.0, 0.0, 1.0))
	else:
		_yaw = lerp_angle(_yaw, _heading_yaw(), clampf(delta * 2.0, 0.0, 1.0))
	_since_drag += delta
	if auto_return and _since_drag > RETURN_DELAY:
		var k := clampf(delta * 2.5, 0.0, 1.0)
		_orbit_yaw = lerp_angle(_orbit_yaw, 0.0, k)
		_orbit_pitch = lerpf(_orbit_pitch, 0.0, k)
	_arm.spring_length = lerpf(_arm.spring_length, distance, clampf(delta * 3.0, 0.0, 1.0))
	_apply_rotation()
	var speed_ratio := clampf(target.speed_kmh / maxf(target.def.top_speed_kph, 1.0), 0.0, 1.0)
	var want_fov := lerpf(FOV_MIN, FOV_MAX, speed_ratio)
	if target.nitro_active:
		want_fov += FOV_NITRO
	_fov = lerpf(_fov, want_fov, clampf(delta * 3.0, 0.0, 1.0))
	camera.fov = _fov


func _hood_view(delta: float) -> void:
	var b := target.def.body_size
	var c := target.def.body_center
	var eye := Vector3(0.0, c.y + b.y * 0.5 + 0.05, -b.z * 0.18)
	global_transform = target.global_transform.translated_local(eye)
	_arm.spring_length = 0.0
	_arm.rotation = Vector3.ZERO
	var speed_ratio := clampf(target.speed_kmh / maxf(target.def.top_speed_kph, 1.0), 0.0, 1.0)
	_fov = lerpf(_fov, lerpf(FOV_MIN, FOV_MAX, speed_ratio) + (FOV_NITRO if target.nitro_active else 0.0),
		clampf(delta * 3.0, 0.0, 1.0))
	camera.fov = _fov


func _apply_rotation() -> void:
	rotation = Vector3(0.0, _yaw + _orbit_yaw, 0.0)
	_arm.rotation = Vector3(deg_to_rad(PITCH_DEG) + _orbit_pitch, 0.0, 0.0)


func _heading_yaw() -> float:
	var f := -target.global_transform.basis.z
	f.y = 0.0
	if f.length_squared() < 0.0001:
		return _yaw
	return atan2(-f.x, -f.z)


func _on_drag(relative: Vector2) -> void:
	_since_drag = 0.0
	_orbit_yaw -= relative.x * ORBIT_SENS
	_orbit_pitch = clampf(_orbit_pitch - relative.y * ORBIT_SENS, deg_to_rad(-35.0), deg_to_rad(25.0))
