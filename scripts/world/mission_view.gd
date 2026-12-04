class_name MissionView
extends Node3D
## Missions in the 3D world (client only, GDD §12): start zones of every mission of the
## map (a glowing pad, a light column and a name sign) and the gates of the active run
## (the next checkpoint bright, the one after it faint). Everything comes from the
## server's mission state; nothing here decides progress.

const COLOR_RALLY := Color(0.98, 0.55, 0.24)
const COLOR_SPRINT := Color(0.25, 0.85, 0.85)
const COLOR_PAIRED := Color(0.72, 0.45, 1.0)
const COLOR_FINISH := Color(0.97, 0.97, 0.95)
const GATE_HEIGHT := 5.0
const RACER_CARS: Array[String] = ["zephyr_rs", "kestrel_gt", "fjord_wrx", "vela_sedan", "apex_v10"]
const RACER_COLORS: Array[Color] = [Color(0.85, 0.15, 0.2), Color(0.15, 0.35, 0.9), Color(0.95, 0.75, 0.1),
	Color(0.2, 0.7, 0.3), Color(0.6, 0.2, 0.75)]

var net: NetClient
var defs: Array[MissionDef] = []
## Rescue (M6): the broken car and the tow rope. car_of_slot(slot) -> Node3D or null.
var car_of_slot: Callable
var _markers := {} # mission id -> Node3D
var _gates: Array[Node3D] = []
var _gate_key := ""
var _wreck: Node3D
var _rope: MeshInstance3D
var _roads: RoadIndex
## M7: NPC racers of a circuit (visual only, like ghosts: they do not collide).
var _racers: Array[Node3D] = []
var _racer_d: Array[float] = []
## M9: Survival interceptor drones (visual; the server decides who is caught).
var _drones: Array[Node3D] = []
var _drone_t := 0.0


func setup(p_net: NetClient, map_id: String) -> void:
	net = p_net
	defs = MissionRegistry.for_map(map_id)
	_roads = MissionRegistry.roads_for(map_id)
	for d in defs:
		var marker := _make_start_marker(d)
		add_child(marker)
		_markers[d.id] = marker
	for i in 2:
		var g := Node3D.new()
		g.name = "Gate_%d" % i
		g.visible = false
		add_child(g)
		_gates.append(g)
	net.mission_changed.connect(refresh)
	refresh()


func def_by_id(id: String) -> MissionDef:
	for d in defs:
		if d.id == id:
			return d
	return null


## Target the player should drive to now (next checkpoint), or null.
func current_target() -> MissionDef.Checkpoint:
	var d := def_by_id(String(net.mission.get("mission_id", "")))
	if d == null or net.mission_phase() != Mission.Phase.RUNNING:
		return null
	var idx := _next_index(d)
	return d.checkpoints[idx] if idx >= 0 and idx < d.checkpoints.size() else null


func refresh() -> void:
	var phase := net.mission_phase()
	var active_id := String(net.mission.get("mission_id", ""))
	for id: String in _markers:
		var m: Node3D = _markers[id]
		# Start pads are visible while nothing runs; the waiting one stays lit in LOBBY.
		m.visible = phase == Mission.Phase.IDLE or (phase == Mission.Phase.LOBBY and id == active_id)
	var d := def_by_id(active_id)
	var show_gates := d != null and phase == Mission.Phase.RUNNING and net.in_mission_team()
	if not show_gates:
		for g in _gates:
			g.visible = false
		_gate_key = ""
		return
	var idx := _next_index(d)
	var key := "%s:%d:%d" % [d.id, int(net.mission.get("run_id", 0)), idx]
	if key == _gate_key:
		return
	_gate_key = key
	for i in _gates.size():
		var g := _gates[i]
		var cp_i := idx + i
		for c in g.get_children():
			c.queue_free()
		g.visible = cp_i < d.checkpoints.size()
		if g.visible:
			_build_gate(g, d, cp_i, 1.0 if i == 0 else 0.35)


func _process(delta: float) -> void:
	if net == null:
		return
	_update_racers(delta)
	_update_drones(delta)
	var obj: Vector3 = net.mission.get("obj", Vector3.INF)
	var show := obj != Vector3.INF and net.mission_phase() == Mission.Phase.RUNNING
	if not show:
		if _wreck != null:
			_wreck.visible = false
			_rope.visible = false
		return
	if _wreck == null:
		_build_wreck()
	_wreck.visible = true
	var target := obj + Vector3.UP * 0.4
	if _wreck.global_position.distance_to(target) > 30.0:
		_wreck.global_position = target
	else:
		_wreck.global_position = _wreck.global_position.lerp(target, clampf(delta * 6.0, 0.0, 1.0))
	var slot := int(net.mission.get("obj_slot", 255))
	var tower: Node3D = car_of_slot.call(slot) if slot != 255 and car_of_slot.is_valid() else null
	_rope.visible = tower != null and is_instance_valid(tower)
	if _rope.visible:
		var dir := tower.global_position - _wreck.global_position
		dir.y = 0.0
		if dir.length() > 0.5:
			_wreck.look_at(_wreck.global_position + dir, Vector3.UP)
		var im := _rope.mesh as ImmediateMesh
		im.clear_surfaces()
		im.surface_begin(Mesh.PRIMITIVE_LINES)
		im.surface_add_vertex(_wreck.global_position + Vector3.UP * 0.4)
		im.surface_add_vertex(tower.global_position + Vector3.UP * 0.3)
		im.surface_end()


## NPC racers: positions = server distance along the track, extrapolated by speed.
func _update_racers(delta: float) -> void:
	var list: Array = net.mission.get("racers", [])
	var d := def_by_id(String(net.mission.get("mission_id", "")))
	var phase := net.mission_phase()
	var show := d != null and not list.is_empty() and _roads != null and (phase == Mission.Phase.COUNTDOWN
		or phase == Mission.Phase.RUNNING or phase == Mission.Phase.FINISHING)
	var line := _roads.road(String(d.params.get("road", ""))) if show else null
	if line == null:
		for r in _racers:
			r.visible = false
		return
	var age := clampf(float(net.now_ms() - net.mission_rx_ms) / 1000.0, 0.0, 0.6)
	while _racers.size() < list.size():
		var k := _racers.size()
		var model := _car_model(VehicleRegistry.get_def(RACER_CARS[k % RACER_CARS.size()]), RACER_COLORS[k % RACER_COLORS.size()])
		model.name = "Racer_%d" % k
		add_child(model)
		_racers.append(model)
		_racer_d.append(-1.0)
	for k in _racers.size():
		var model := _racers[k]
		model.visible = k < list.size()
		if not model.visible:
			continue
		var e: Dictionary = list[k]
		var target := float(e["d"]) + float(e["v"]) * age
		_racer_d[k] = target if _racer_d[k] < 0.0 or absf(_racer_d[k] - target) > 20.0 else lerpf(_racer_d[k], target,
			clampf(delta * 8.0, 0.0, 1.0))
		var h := line.heading_at(_racer_d[k])
		var side := -MissionDef.GRID_SIDE if k % 2 == 0 else MissionDef.GRID_SIDE
		var p := line.point_at(_racer_d[k]) + h.cross(Vector3.UP).normalized() * side
		model.global_transform = Transform3D(Basis.looking_at(h, Vector3.UP), p + Vector3.UP * 0.45)


func _update_drones(delta: float) -> void:
	var list: Array = net.mission.get("chasers", [])
	var phase := net.mission_phase()
	if phase != Mission.Phase.COUNTDOWN and phase != Mission.Phase.RUNNING and phase != Mission.Phase.FINISHING:
		list = []
	_drone_t += delta
	while _drones.size() < list.size():
		var d := _drone_model()
		add_child(d)
		_drones.append(d)
	for k in _drones.size():
		var d := _drones[k]
		d.visible = k < list.size()
		if not d.visible:
			continue
		var target: Vector3 = list[k]
		var ground := 0.0
		if _roads != null:
			var near := _roads.nearest(target)
			ground = (near["point"] as Vector3).y
		target.y = ground + 5.0 + 0.4 * sin(_drone_t * 2.0 + float(k))
		if d.position.distance_to(target) > 60.0:
			d.position = target
		var step := d.position.lerp(target, clampf(delta * 4.0, 0.0, 1.0))
		var move := step - d.position
		d.position = step
		if Vector2(move.x, move.z).length() > 0.01:
			d.rotation.y = lerp_angle(d.rotation.y, atan2(-move.x, -move.z), clampf(delta * 6.0, 0.0, 1.0))
		var blink := fmod(_drone_t * 3.0, 1.0) < 0.5
		(d.get_node("Red") as OmniLight3D).visible = blink
		(d.get_node("Blue") as OmniLight3D).visible = not blink


static func _drone_model() -> Node3D:
	var root := Node3D.new()
	root.name = "Drone"
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.2, 0.35, 1.6)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.13, 0.16)
	mat.metallic = 0.4
	bm.material = mat
	body.mesh = bm
	root.add_child(body)
	var rotor := CylinderMesh.new()
	rotor.top_radius = 0.55
	rotor.bottom_radius = 0.55
	rotor.height = 0.04
	var rm := StandardMaterial3D.new()
	rm.albedo_color = Color(0.6, 0.65, 0.7, 0.5)
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rotor.material = rm
	for x: float in [-0.9, 0.9]:
		for z: float in [-1.0, 1.0]:
			var r := MeshInstance3D.new()
			r.mesh = rotor
			r.position = Vector3(x, 0.22, z)
			root.add_child(r)
	for pair: Array in [["Red", Color(1, 0.1, 0.1), -0.4], ["Blue", Color(0.2, 0.4, 1), 0.4]]:
		var l := OmniLight3D.new()
		l.name = String(pair[0])
		l.light_color = pair[1]
		l.light_energy = 3.0
		l.omni_range = 6.0
		l.position = Vector3(float(pair[2]), -0.2, 0.0)
		root.add_child(l)
	return root


## NPC racer models currently shown (for slipstream).
func racer_nodes() -> Array:
	return _racers.filter(func(n: Node3D) -> bool: return n.visible)


## A car body with four wheels (no physics).
static func _car_model(def: VehicleDef, color: Color) -> Node3D:
	var root := CarMeshGen.build_body(def, color)
	var wm := CarMeshGen.wheel_mesh(def.wheel_radius, def.wheel_width)
	for i in 4:
		var w := MeshInstance3D.new()
		w.mesh = wm
		var side := -1.0 if i % 2 == 0 else 1.0
		w.position = Vector3(side * def.track_width * 0.5, def.wheel_radius - def.ride_height, (-1.0 if i < 2 else 1.0) * def.wheelbase * 0.5)
		if side < 0.0:
			w.rotation_degrees.y = 180.0
		root.add_child(w)
	return root


func _build_wreck() -> void:
	_wreck = _car_model(VehicleRegistry.get_def("vela_sedan"), Color(0.45, 0.42, 0.4))
	_wreck.name = "Wreck"
	add_child(_wreck)
	var warn := _label(tr("MISSION_WRECK"), Vector3(0, 3.2, 0), Color(1.0, 0.6, 0.3))
	_wreck.add_child(warn)
	_rope = MeshInstance3D.new()
	_rope.mesh = ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.95, 0.85, 0.2)
	_rope.material_override = mat
	_rope.top_level = true
	add_child(_rope)


func _next_index(d: MissionDef) -> int:
	if d.is_rally() or d.type == MissionDef.TYPE_CONVOY:
		return int(net.mission.get("team_next", 0))
	return int(net.mission_me().get("next", 0))


func _build_gate(g: Node3D, d: MissionDef, cp_i: int, alpha: float) -> void:
	var cp := d.checkpoints[cp_i]
	var last := cp_i == d.checkpoints.size() - 1
	var color := COLOR_PAIRED if cp.paired else (COLOR_FINISH if last else (COLOR_RALLY if d.is_rally() else COLOR_SPRINT))
	g.global_transform = Transform3D(Basis.looking_at(cp.heading, Vector3.UP), cp.pos)
	var half := minf(cp.radius, 7.0)
	var mat := _material(color, alpha)
	for side in [-1.0, 1.0]:
		var post := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.4, GATE_HEIGHT, 0.4)
		post.mesh = box
		post.material_override = mat
		post.position = Vector3(side * half, GATE_HEIGHT * 0.5, 0.0)
		g.add_child(post)
	var banner := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(half * 2.0 + 0.4, 0.8, 0.2)
	banner.mesh = bm
	banner.material_override = mat
	banner.position = Vector3(0.0, GATE_HEIGHT, 0.0)
	g.add_child(banner)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	var r := d.paired_radius if cp.paired else cp.radius
	torus.inner_radius = r - 0.35
	torus.outer_radius = r
	ring.mesh = torus
	ring.material_override = _material(color, alpha * 0.6)
	ring.position = Vector3(0.0, 0.15, 0.0)
	g.add_child(ring)
	if alpha > 0.5:
		var text := tr("MISSION_GATE_FINISH") if last else (tr("MISSION_GATE_PAIRED") if cp.paired else "%d" % (cp_i + 1))
		g.add_child(_label(text, Vector3(0.0, GATE_HEIGHT + 1.4, 0.0), color))


func _make_start_marker(d: MissionDef) -> Node3D:
	var root := Node3D.new()
	root.name = "Start_" + d.id
	root.position = d.start_pos
	var color := COLOR_RALLY if d.is_rally() else COLOR_SPRINT
	var pad := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = d.start_radius
	cyl.bottom_radius = d.start_radius
	cyl.height = 0.12
	cyl.radial_segments = 32
	pad.mesh = cyl
	pad.material_override = _material(color, 0.22)
	pad.position = Vector3(0.0, 0.12, 0.0)
	root.add_child(pad)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = d.start_radius - 0.4
	torus.outer_radius = d.start_radius
	ring.mesh = torus
	ring.material_override = _material(color, 0.8)
	ring.position = Vector3(0.0, 0.2, 0.0)
	root.add_child(ring)
	var beam := MeshInstance3D.new()
	var bc := CylinderMesh.new()
	bc.top_radius = 0.6
	bc.bottom_radius = 1.2
	bc.height = 16.0
	beam.mesh = bc
	beam.material_override = _material(color, 0.35)
	beam.position = Vector3(0.0, 8.0, 0.0)
	root.add_child(beam)
	var players := "%d" % d.min_players if d.min_players == d.max_players else "%d–%d" % [d.min_players, d.max_players]
	root.add_child(_label("%s\n%s" % [tr(d.name_key), tr("MISSION_PLAYERS") % players], Vector3(0.0, 17.5, 0.0), color))
	return root


static func _material(color: Color, alpha: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(color.r, color.g, color.b, alpha)
	if alpha < 0.99:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _label(text: String, pos: Vector3, color: Color) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.font_size = 72
	l.pixel_size = 0.02
	l.outline_size = 18
	l.modulate = color.lightened(0.3)
	l.outline_modulate = Color(0, 0, 0, 0.75)
	l.fixed_size = false
	return l
