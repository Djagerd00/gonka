class_name CarFx
extends Node3D
## Player-car extras of M9 (P2): slipstream detection (GDD §15 M9 "слипстрим"), damage
## smoke and hit sounds. Slipstream: another car (player, traffic, racer) 3-25 m ahead,
## within 2 m sideways, going the same way, above 60 km/h -> car.draft 0..1.

const DRAFT_MIN_KMH := 60.0
const DRAFT_NEAR := 3.0
const DRAFT_FAR := 25.0
const DRAFT_SIDE := 2.0

var car: CarController
## Callable returning Array[Node3D] of other cars (remote players, NPCs, racers).
var sources: Callable
var sound: SoundDirector
var _smoke: CPUParticles3D


func set_car(c: CarController) -> void:
	if car != null and is_instance_valid(car) and car.damaged.is_connected(_on_damaged):
		car.damaged.disconnect(_on_damaged)
	car = c
	if car != null:
		car.damaged.connect(_on_damaged)
	if _smoke != null:
		_smoke.queue_free()
	_smoke = _make_smoke()
	if car != null:
		car.add_child(_smoke)
		_smoke.position = Vector3(0, car.def.body_size.y * 0.6, -car.def.body_size.z * 0.4)


## Draft strength from a list of other cars' transforms (pure, for tests).
static func draft_from(xf: Transform3D, speed_kmh: float, others: Array) -> float:
	if speed_kmh < DRAFT_MIN_KMH:
		return 0.0
	var fwd := -xf.basis.z.normalized()
	var right := xf.basis.x.normalized()
	var best := 0.0
	for o: Transform3D in others:
		var rel := o.origin - xf.origin
		var along := rel.dot(fwd)
		if along < DRAFT_NEAR or along > DRAFT_FAR or absf(rel.dot(right)) > DRAFT_SIDE:
			continue
		if (-o.basis.z.normalized()).dot(fwd) < 0.7:
			continue
		best = maxf(best, 1.0 - (along - DRAFT_NEAR) / (DRAFT_FAR - DRAFT_NEAR))
	return best


func _physics_process(delta: float) -> void:
	if car == null or not is_instance_valid(car):
		return
	var others: Array = []
	if sources.is_valid():
		for n: Node3D in sources.call():
			if is_instance_valid(n) and n.is_visible_in_tree() and n != car:
				others.append(n.global_transform)
	var target := draft_from(car.global_transform, car.speed_kmh, others)
	car.draft = move_toward(car.draft, target, delta * 2.0)
	if _smoke != null:
		_smoke.emitting = car.damage >= 40.0
		_smoke.amount_ratio = clampf((car.damage - 30.0) / 70.0, 0.2, 1.0)


func _on_damaged(_total: float, hit: float) -> void:
	if sound != null and hit >= 4.0:
		sound.play("sfx_hit")


static func _make_smoke() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.name = "DamageSmoke"
	p.emitting = false
	p.amount = 24
	p.lifetime = 1.6
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 25.0
	p.initial_velocity_min = 1.0
	p.initial_velocity_max = 2.2
	p.gravity = Vector3(0, 0.6, 0)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.4
	var mesh := SphereMesh.new()
	mesh.radius = 0.35
	mesh.height = 0.7
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.25, 0.27, 0.45)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = mat
	p.mesh = mesh
	return p
