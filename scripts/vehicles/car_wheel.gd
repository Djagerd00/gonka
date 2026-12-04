class_name CarWheel
extends Node3D
## One wheel of the raycast car: suspension ray + visual. Placed by CarFactory at
## the suspension mount point (body space). CarController reads the cast result.

var is_front := true
var side := 1 # -1 = left, +1 = right
var driven := false
var radius := 0.3
var rest_length := 0.3

# Cast result (updated by cast()).
var hit := false
var hit_pos := Vector3.ZERO
var hit_normal := Vector3.UP
var distance := 0.0 # mount -> ground along the ray
var surface := "asphalt"
var load_n := 0.0 # suspension force, N (= tyre normal load)
var compression := 0.0

var _pivot: Node3D # steering + suspension travel
var _spin: Node3D # rolling rotation
var _spin_angle := 0.0


func setup(p_is_front: bool, p_side: int, p_driven: bool, p_radius: float, p_rest: float, visual: Node3D) -> void:
	is_front = p_is_front
	side = p_side
	driven = p_driven
	radius = p_radius
	rest_length = p_rest
	distance = rest_length + radius
	_pivot = Node3D.new()
	_pivot.name = "Pivot"
	add_child(_pivot)
	_spin = Node3D.new()
	_spin.name = "Spin"
	_pivot.add_child(_spin)
	if visual != null:
		if side < 0:
			visual.rotation.y = PI # hub cap faces outwards on the left side too
		_spin.add_child(visual)
	_pivot.position = Vector3(0.0, -rest_length, 0.0)


func cast(space: PhysicsDirectSpaceState3D, body_xf: Transform3D, exclude: Array[RID]) -> void:
	var from := body_xf * position
	var down := -body_xf.basis.y.normalized()
	var length := rest_length + radius
	var query := PhysicsRayQueryParameters3D.create(from, from + down * length, PhysicsLayers.WORLD, exclude)
	var res := space.intersect_ray(query)
	if res.is_empty():
		hit = false
		distance = length
		surface = "air"
		return
	hit = true
	hit_pos = res["position"]
	hit_normal = res["normal"]
	distance = from.distance_to(hit_pos)
	var collider: Object = res["collider"]
	surface = "asphalt"
	if collider != null and collider.has_meta("surface"):
		surface = String(collider.get_meta("surface"))


## wheel_speed: m/s along the tyre; steer_angle: radians (positive = right).
func update_visual(delta: float, wheel_speed: float, steer_angle: float) -> void:
	if _pivot == null:
		return
	var travel := clampf(distance - radius, 0.0, rest_length)
	_pivot.position.y = lerpf(_pivot.position.y, -travel, clampf(delta * 30.0, 0.0, 1.0))
	_pivot.rotation.y = -steer_angle if is_front else 0.0
	_spin_angle = wrapf(_spin_angle - wheel_speed / radius * delta, -TAU, TAU)
	_spin.rotation.x = _spin_angle
