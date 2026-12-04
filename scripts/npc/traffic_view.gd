class_name TrafficView
extends Node3D
## Client side of the road traffic (GDD §9.1): shows at most `max_active` NPC vehicles
## (6 on Low, 12 otherwise) nearest to the player within 200 m. Positions come from the
## shared TrafficPlan + the server's delays (online: render time, like the other cars);
## offline the view runs its own TrafficSim. Bodies are pooled per kind and are
## kinematic obstacles on the VEHICLES layer.

var plan: TrafficPlan
var sim: TrafficSim # offline only
var net: NetClient
var target: Node3D
var max_active := 12
var active := {} # npc id -> AnimatableBody3D
var _pool := {} # kind -> Array[AnimatableBody3D]
var _t := 0.0


func setup(p_plan: TrafficPlan, p_target: Node3D, p_net: NetClient) -> void:
	plan = p_plan
	target = p_target
	net = p_net
	if net == null:
		sim = TrafficSim.new(plan)


func set_quality(profile_name: String) -> void:
	var limits: Dictionary = plan.cfg.get("max_active", {}) if plan != null else {}
	max_active = int(limits.get(profile_name, 12))


func traffic_time() -> float:
	if net != null:
		return net.render_time_ms() / 1000.0
	return _t


func delay_of(id: int) -> float:
	if net != null:
		return float(net.traffic_delays.get(id, 0)) / 1000.0
	return sim.delay(id)


func _physics_process(dt: float) -> void:
	if plan == null or target == null or not is_instance_valid(target):
		return
	if net != null and not net.clock.has_offset:
		return
	if net == null:
		_t += dt
		sim.tick([target.global_position], _t, dt)
	var t := traffic_time()
	var radius := float(plan.cfg.get("active_radius", 200))
	var origin := target.global_position
	var near: Array = []
	for n in plan.npcs:
		var xf := plan.transform_at(n, t, delay_of(n.id))
		var dist := xf.origin.distance_to(origin)
		if dist < radius:
			near.append([dist, n, xf])
	near.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var keep := {}
	for k in mini(near.size(), max_active):
		var n: TrafficPlan.Npc = near[k][1]
		keep[n.id] = near[k]
	for id: int in active.keys():
		if not keep.has(id):
			_release(id)
	for id: int in keep:
		var n: TrafficPlan.Npc = keep[id][1]
		var xf: Transform3D = keep[id][2]
		var body: AnimatableBody3D = active.get(id)
		if body == null:
			body = _acquire(n)
			active[id] = body
		body.global_transform = Transform3D(xf.basis, xf.origin + Vector3.UP * n.height * 0.5)


func _acquire(n: TrafficPlan.Npc) -> AnimatableBody3D:
	var free: Array = _pool.get(n.kind, [])
	var body: AnimatableBody3D
	if not free.is_empty():
		body = free.pop_back()
		body.visible = true
		body.process_mode = Node.PROCESS_MODE_INHERIT
	else:
		body = _build(n)
		add_child(body)
	var mat: StandardMaterial3D = body.get_meta("paint")
	mat.albedo_color = n.color
	return body


func _release(id: int) -> void:
	var body: AnimatableBody3D = active[id]
	active.erase(id)
	body.visible = false
	body.process_mode = Node.PROCESS_MODE_DISABLED
	body.global_position = Vector3(0, -500, 0)
	var kind := String(body.get_meta("kind"))
	if not _pool.has(kind):
		_pool[kind] = []
	(_pool[kind] as Array).append(body)


## Simple boxy vehicle: body + cabin (+ cargo box for trucks), dark wheels.
static func _build(n: TrafficPlan.Npc) -> AnimatableBody3D:
	var body := AnimatableBody3D.new()
	body.name = "Npc_%s" % n.kind
	body.set_meta("kind", n.kind)
	body.sync_to_physics = false
	body.collision_layer = PhysicsLayers.VEHICLES
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(n.width, n.height, n.length)
	shape.shape = box
	body.add_child(shape)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = n.color
	paint.roughness = 0.45
	body.set_meta("paint", paint)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.12, 0.16, 0.2)
	glass.roughness = 0.2
	var bottom := -n.height * 0.5 + 0.35 # ground clearance
	var lower := (n.height - 0.35) * (0.45 if n.kind == "car" else 0.3)
	var upper := n.height - 0.35 - lower
	var upper_y := bottom + lower + upper * 0.5
	_box(body, Vector3(n.width, lower, n.length), Vector3(0, bottom + lower * 0.5, 0), paint)
	match n.kind:
		"car":
			_box(body, Vector3(n.width * 0.86, upper, n.length * 0.5), Vector3(0, upper_y, 0.15), glass)
		"truck":
			_box(body, Vector3(n.width, upper, n.length * 0.24), Vector3(0, upper_y, -n.length * 0.37), paint)
			_box(body, Vector3(n.width, upper, n.length * 0.7), Vector3(0, upper_y, n.length * 0.14), _flat(Color(0.82, 0.82, 0.8)))
		_:
			_box(body, Vector3(n.width, upper, n.length * 0.96), Vector3(0, upper_y, 0), paint)
			_box(body, Vector3(n.width * 1.01, upper * 0.4, n.length * 0.9), Vector3(0, upper_y + upper * 0.1, 0), glass)
	var tyre := _flat(Color(0.08, 0.08, 0.08))
	for zf in [-0.34, 0.34]:
		for xs in [-1.0, 1.0]:
			_box(body, Vector3(0.3, 0.7, 0.7), Vector3(xs * (n.width * 0.5 - 0.1), -n.height * 0.5 + 0.35, zf * n.length),
				tyre)
	return body


static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


static func _flat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.8
	return m
