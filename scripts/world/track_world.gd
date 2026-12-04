extends Node3D
## Offline drive world (M1): builds a map from data/maps/<id>.json — sky, sea,
## terrain chunks, roads, houses, props — spawns the player's car with camera,
## HUD and engine sound, applies the quality profile (2 s benchmark on first run).
## Online (M2/M3) it also shows the other cars and the missions.

## Chunks closer than this to the spawn are built before the world shows (metres).
const STREAM_NOW := 300.0
## Chunks farther than this from the car are freed again (big region, M6).
const UNLOAD_AT := 900.0

@export_file("*.json") var map_path := "res://data/maps/test_track.json"

var map: Dictionary = {}
var roads: Array = [] # Array of RoadBuilder.Road
var heightfield: TerrainBuilder.Heightfield
var car: CarController
var cam: ChaseCamera
var hud: Hud
var pause_menu: PauseMenu
var sun: DirectionalLight3D
var env: Environment
## Online session (M2): the world also shows the other players' cars.
var online := false
var sync: NetCarSync
## Missions (M3, online only): world markers, HUD part, results screen.
var mission_view: MissionView
var traffic_view: TrafficView
var sound: SoundDirector
var car_fx: CarFx
var mission_hud: MissionHud
var results: ResultsScreen
var secrets_view: SecretsView
## Day/night, weather, zone palettes (M6).
var weather: WeatherController

## M4: places (garage, workshop, gas, parking) and secrets of the map.
var places: Array = []
var secrets: Array = []

var _garage: GarageScreen
var _event_beacon: Node3D
var _chunks: Array[MeshInstance3D] = []
## Terrain chunks still to build (streaming, nearest to the car first).
var _chunk_queue: Array[Vector2i] = []
var _chunk_nodes := {} # Vector2i -> StaticBody3D (built chunks)
var _unload_i := 0
var _terrain_root: Node3D
var _props: Array[MultiMeshInstance3D] = []
var _houses: Array[Node3D] = []
var _loading: CanvasLayer
var _loading_label: Label
var _bench_active := false
var _bench_time := 0.0
var _bench_frames := 0
var _quality := ""


func _ready() -> void:
	online = Game.net != null and Game.net.is_online()
	if Game.world_map != "" and not get_meta("fixed_map", false):
		map_path = "res://data/maps/%s.json" % Game.world_map
	_show_loading()
	await get_tree().process_frame
	await get_tree().process_frame
	var t0 := Time.get_ticks_msec()
	map = _load_map(map_path)
	if map.is_empty():
		Log.error("world", "map %s failed to load, back to menu" % map_path)
		Game.goto_menu()
		return
	_build_environment()
	_build_roads()
	_set_loading_text(tr("LOADING_TERRAIN"))
	await get_tree().process_frame
	_build_terrain()
	_build_buildings()
	_build_places()
	_build_props()
	_spawn_player()
	_build_ui()
	_build_gates()
	_build_traffic()
	weather = WeatherController.new()
	weather.name = "Weather"
	add_child(weather)
	if car != null:
		weather.setup(env, sun, car, map.get("terrain", {}), Game.net if online else null)
	if car != null and hud != null and TutorialHints.needed() and not get_meta("fixed_map", false):
		var tut := TutorialHints.new()
		tut.name = "Tutorial"
		add_child(tut)
		tut.setup(car, hud)
	if car != null and not Game.is_server:
		# M8: music, zone ambience, mission cues (no audio work on headless runs).
		sound = SoundDirector.new()
		sound.name = "Sound"
		add_child(sound)
		sound.setup(car, Game.net if online else null, map.get("terrain", {}))
	if online and car != null:
		sync = NetCarSync.new()
		sync.name = "NetCarSync"
		add_child(sync)
		sync.setup(Game.net, car, hud)
		_setup_missions()
		Game.net.world_event_changed.connect(_on_world_event)
		if not Game.net.world_event.is_empty():
			_show_event_beacon(Game.net.world_event["pos"], int(Game.net.world_event["kind"]))
	_build_car_fx()
	_apply_settings()
	Settings.changed.connect(_on_setting_changed)
	Events.back_requested.connect(_on_back)
	Log.info("world", "%s built in %d ms" % [String(map.get("id", "?")), Time.get_ticks_msec() - t0])
	_hide_loading()
	_start_benchmark_if_needed()


# --- building -------------------------------------------------------------

static func _load_map(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		return parsed
	return {}


func _build_environment() -> void:
	var zone := String(map.get("zone", "coastal"))
	var parts := ZoneEnvironment.build(zone)
	var we: WorldEnvironment = parts["environment"]
	sun = parts["sun"]
	env = parts["env"]
	add_child(we)
	add_child(sun)
	var tp: Dictionary = map.get("terrain", {})
	var origin: Array = tp.get("origin", [-256, -256])
	var size: Array = tp.get("size", [512, 512])
	var center := Vector3(float(origin[0]) + float(size[0]) * 0.5, float(tp.get("sea_level", -2.0)),
		float(origin[1]) + float(size[1]) * 0.5)
	add_child(ZoneEnvironment.sea(center, 4000.0))


func _build_roads() -> void:
	var road_specs: Array = map.get("roads", [])
	for spec in road_specs:
		var road := RoadBuilder.build(spec)
		roads.append(road)
		add_child(road.node)


## Height field (cached in user://), chunks near the spawn now, the rest streamed in
## _process nearest-first (GDD §5.1).
func _build_terrain() -> void:
	var params: Dictionary = map.get("terrain", {})
	var key := TerrainBuilder.cache_key_for(params, map.get("roads", []))
	heightfield = TerrainBuilder.compute(params, roads, key)
	_terrain_root = Node3D.new()
	_terrain_root.name = "Terrain"
	add_child(_terrain_root)
	var spawn := _spawn_transform().origin
	var keys := TerrainBuilder.chunk_keys(params, heightfield)
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return TerrainBuilder.chunk_center(params, heightfield, a).distance_squared_to(spawn) \
			< TerrainBuilder.chunk_center(params, heightfield, b).distance_squared_to(spawn))
	for k in keys:
		if TerrainBuilder.chunk_center(params, heightfield, k).distance_to(Vector3(spawn.x, 0.0, spawn.z)) < STREAM_NOW:
			_add_chunk(k)
		else:
			_chunk_queue.append(k)


func _add_chunk(k: Vector2i) -> void:
	var body := TerrainBuilder.build_chunk(map.get("terrain", {}), heightfield, k, roads)
	_terrain_root.add_child(body)
	_chunk_nodes[k] = body
	var mi: MeshInstance3D = body.get_node("Mesh")
	_chunks.append(mi)
	if _quality != "":
		var prof := QualityProfiles.get_profile(_quality)
		mi.visibility_range_end = float(prof.get("view_distance", 250.0)) + 96.0


## Streams the remaining chunks, nearest to the car first, a couple per frame.
func _stream_chunks() -> void:
	if car == null:
		return
	var params: Dictionary = map.get("terrain", {})
	var p := car.global_position
	_unload_far_chunk(params, p)
	if _chunk_queue.is_empty():
		return
	var best := 0
	var best_d := INF
	for i in _chunk_queue.size():
		var d := TerrainBuilder.chunk_center(params, heightfield, _chunk_queue[i]).distance_squared_to(Vector3(p.x, 0.0, p.z))
		if d < best_d:
			best_d = d
			best = i
	if best_d > (UNLOAD_AT - 150.0) * (UNLOAD_AT - 150.0):
		return # everything near is built; far chunks wait until the car comes
	_add_chunk(_chunk_queue[best])
	_chunk_queue.remove_at(best)


## The place the car stands at (within its pad, slow), or {}.
func current_place() -> Dictionary:
	if car == null:
		return {}
	var p := car.global_position
	for pl: Dictionary in places:
		var pos: Array = pl["pos"]
		if Vector2(p.x - float(pos[0]), p.z - float(pos[1])).length() < float(pl.get("radius", 9.0)) + 3.0 \
				and car.speed_kmh < 20.0:
			return pl
	return {}


func _update_place() -> void:
	if hud == null:
		return
	var pl := current_place()
	var text := ""
	match String(pl.get("type", "")):
		"garage":
			text = tr("HUD_OPEN_GARAGE")
		"workshop":
			text = tr("HUD_REPAIR")
		"gas":
			text = tr("PLACE_GAS")
	hud.set_place_action(text if _garage == null and not pause_menu.visible else "")


func _on_place_pressed() -> void:
	var pl := current_place()
	match String(pl.get("type", "")):
		"garage", "workshop":
			_open_garage()
		"gas":
			car.nitro = CarController.NITRO_MAX
			Events.toast.emit(tr("TOAST_REFUELED"))


func _open_garage() -> void:
	if _garage != null:
		return
	_garage = GarageScreen.new()
	add_child(_garage)
	if not online:
		get_tree().paused = true
	else:
		car.controls_enabled = false
	hud.on_paused(true)
	_garage.closed.connect(func(changed: bool) -> void:
		_garage = null
		if not online:
			get_tree().paused = false
		hud.on_paused(false)
		if changed:
			_swap_car(Game.selected_car_id)
		if online:
			_update_controls()
		else:
			car.controls_enabled = true
	)


## Replaces the player's car (garage) at the same spot.
func _swap_car(car_id: String) -> void:
	var def := VehicleRegistry.get_def(car_id)
	if def == null or car == null:
		return
	var xf := car.global_transform
	var old := car
	car = CarFactory.create(def, Game.car_setup(def.id).merged({"audio": true}))
	add_child(car)
	car.reset_requested.connect(respawn)
	car.global_transform = Transform3D(xf.basis, xf.origin + Vector3.UP * 0.5)
	old.queue_free()
	cam.set_target(car)
	hud.set_car(car)
	if sync != null:
		sync.attach_car(car)
		Game.net.send_car(car_id)
	if mission_hud != null:
		mission_hud.car = car
	if traffic_view != null:
		traffic_view.target = car
	if sound != null:
		sound.car = car
	if car_fx != null:
		car_fx.set_car(car)
		car.damage = float(Game.car_damage.get(car.def.id, 0.0))
		car.damaged.connect(func(total: float, _hit: float) -> void: Game.car_damage[car_id] = total)
	if secrets_view != null:
		secrets_view.set_car(car)
	if weather != null:
		weather.set_car(car)
	Events.player_car_spawned.emit(car)


## Zone gates (GDD §10.1: Forest from level 3, Mountain from level 8). A boom across the
## road while the profile level is too low; without a lobby profile everything is open.
## M9: slipstream behind any other car, damage smoke and hit sounds.
func _build_car_fx() -> void:
	if car == null:
		return
	car_fx = CarFx.new()
	car_fx.name = "CarFx"
	add_child(car_fx)
	car_fx.sound = sound
	car_fx.sources = _other_cars
	car_fx.set_car(car)
	car.damage = float(Game.car_damage.get(car.def.id, 0.0))
	car.damaged.connect(func(total: float, _hit: float) -> void: Game.car_damage[car.def.id] = total)


func _other_cars() -> Array:
	var out: Array = []
	if sync != null:
		out.append_array(sync.remote_cars.values())
	if traffic_view != null:
		out.append_array(traffic_view.active.values())
	if mission_view != null:
		out.append_array(mission_view.racer_nodes())
	return out


## GDD §9.1: NPC traffic on the map's roads (not on the race tracks).
func _build_traffic() -> void:
	if car == null or map.get("roads", []).is_empty():
		return
	var map_id := String(map.get("id", ""))
	var plan := TrafficPlan.for_map(map_id)
	if plan.npcs.is_empty():
		return
	traffic_view = TrafficView.new()
	traffic_view.name = "Traffic"
	add_child(traffic_view)
	traffic_view.setup(plan, car, Game.net if online else null)


func _build_gates() -> void:
	var level := 99
	if Game.profile != null and not Game.profile.profile.is_empty():
		level = int(Game.profile.profile.get("level", 1))
	for g: Dictionary in map.get("gates", []):
		var road: RoadBuilder.Road = null
		for r: RoadBuilder.Road in roads:
			if r.id == String(g["road"]):
				road = r
		if road == null:
			continue
		var xf := road.transform_at(road.index_at_distance(float(g["d"])), 0.0)
		var need := int(g["level"])
		var gate := GateBuilder.build(road.half_width, need, tr("ZONE_" + String(g["zone"]).to_upper()), level < need)
		gate.global_transform = xf
		gate.name = "Gate_" + String(g["id"])
		add_child(gate)


## Frees one far chunk per frame (memory on big maps); it goes back to the queue.
func _unload_far_chunk(params: Dictionary, p: Vector3) -> void:
	var keys := _chunk_nodes.keys()
	if keys.size() < 40:
		return
	_unload_i = (_unload_i + 1) % keys.size()
	var k: Vector2i = keys[_unload_i]
	if TerrainBuilder.chunk_center(params, heightfield, k).distance_to(Vector3(p.x, 0.0, p.z)) < UNLOAD_AT:
		return
	var body: StaticBody3D = _chunk_nodes[k]
	_chunks.erase(body.get_node("Mesh"))
	body.queue_free()
	_chunk_nodes.erase(k)
	_chunk_queue.append(k)


## Garage, workshop, gas station, parking (GDD §5.2 "гараж/мастерская как места") and
## secret markers. Places are flat pads next to the roads with a small building.
func _build_places() -> void:
	places = map.get("places", [])
	secrets = map.get("secrets", [])
	for pl: Dictionary in places:
		var pos: Array = pl["pos"]
		var x := float(pos[0])
		var z := float(pos[1])
		var node := PlaceBuilder.build(String(pl["type"]), float(pl.get("radius", 9.0)), tr("PLACE_" + String(pl["type"]).to_upper()))
		node.name = "Place_" + String(pl["id"])
		node.position = Vector3(x, heightfield.get_height(x, z), z)
		add_child(node)


func _build_buildings() -> void:
	var list: Array = map.get("buildings", [])
	var i := 0
	for b in list:
		var pos: Array = b.get("pos", [0, 0])
		var sz: Array = b.get("size", [6, 4, 6])
		var x := float(pos[0])
		var z := float(pos[1])
		var wall := PropMeshGen.WALL_COLORS[i % PropMeshGen.WALL_COLORS.size()]
		var house := PropMeshGen.house(Vector3(float(sz[0]), float(sz[1]), float(sz[2])), wall, float(b.get("yaw", 0.0)))
		house.name = "House_%d" % i
		house.position = Vector3(x, heightfield.get_height(x, z) - 0.2, z)
		add_child(house)
		_houses.append(house)
		i += 1


## Palms on the coast, pines in the forest and the mountains (below the snow line),
## bushes and rocks. Instances are grouped in 256 m tiles so far tiles are culled
## by distance (one MultiMesh per kind and tile).
func _build_props() -> void:
	var cfg: Dictionary = map.get("props", {})
	var rng := RandomNumberGenerator.new()
	rng.seed = int(cfg.get("seed", 1))
	var min_road := float(cfg.get("min_road_distance", 9.0))
	var tp: Dictionary = map.get("terrain", {})
	var sea_level := float(tp.get("sea_level", -2.0))
	var snow_line := float(tp.get("snow_line", INF))
	var forest_x := INF
	for zd: Dictionary in tp.get("zones", []):
		forest_x = minf(forest_x, float(zd["x"]))
	var origin: Array = tp.get("origin", [-256, -256])
	var size: Array = tp.get("size", [512, 512])
	var x0 := float(origin[0]) + 8.0
	var z0 := float(origin[1]) + 8.0
	var x1 := float(origin[0]) + float(size[0]) - 8.0
	var z1 := float(origin[1]) + float(size[1]) - 8.0

	var want := {"palm": int(cfg.get("palms", 100)), "bush": int(cfg.get("bushes", 200)),
		"rock": int(cfg.get("rocks", 50)), "pine": int(cfg.get("pines", 0))}
	var got := {"palm": 0, "bush": 0, "rock": 0, "pine": 0}
	var tiles := {} # "kind|tx|tz" -> [Array[Transform3D], PackedColorArray]
	var total_want := 0
	for k: String in want:
		total_want += int(want[k])
	var tries := 0
	var placed := 0
	while placed < total_want and tries < total_want * 6:
		tries += 1
		var x := rng.randf_range(x0, x1)
		var z := rng.randf_range(z0, z1)
		if heightfield.get_road_distance(x, z) < min_road:
			continue
		var h := heightfield.get_height(x, z)
		if h < sea_level + 0.4:
			continue
		var kind := ""
		var wild := x >= forest_x
		if h > snow_line:
			kind = "rock"
		elif wild and rng.randf() < 0.85:
			kind = "pine"
		elif not wild and h < sea_level + 7.0 and rng.randf() < 0.7:
			kind = "palm"
		elif h > 12.0 and rng.randf() < 0.4:
			kind = "rock"
		else:
			kind = "bush"
		if int(got[kind]) >= int(want[kind]):
			continue
		got[kind] = int(got[kind]) + 1
		placed += 1
		var yaw := rng.randf_range(0.0, TAU)
		var sc := rng.randf_range(0.8, 1.3) * (rng.randf_range(1.5, 2.6) if kind == "pine" else 1.0)
		var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc, sc)), Vector3(x, h - 0.1, z))
		var key := "%s|%d|%d" % [kind, floori(x / 256.0), floori(z / 256.0)]
		if not tiles.has(key):
			var arr: Array[Transform3D] = []
			tiles[key] = [arr, PackedColorArray()]
		(tiles[key][0] as Array[Transform3D]).append(xf)
		var tints: PackedColorArray = tiles[key][1]
		tints.append(Color(1, 1, 1).darkened(rng.randf_range(0.0, 0.2)))
		tiles[key][1] = tints
	var meshes := {"palm": PropMeshGen.palm(), "bush": PropMeshGen.bush(), "rock": PropMeshGen.rock(), "pine": PropMeshGen.pine()}
	for key: String in tiles:
		var kind := key.get_slice("|", 0)
		var xfs: Array[Transform3D] = tiles[key][0]
		var m: MultiMeshInstance3D
		if kind == "bush" or kind == "pine":
			m = PropMeshGen.multimesh(meshes[kind], xfs, tiles[key][1])
		else:
			m = PropMeshGen.multimesh(meshes[kind], xfs)
		add_child(m)
		_props.append(m)


func _spawn_player() -> void:
	var def := VehicleRegistry.get_def(Game.selected_car_id)
	if def == null:
		var all := VehicleRegistry.all()
		if all.is_empty():
			Log.error("world", "no vehicles in resources/vehicles")
			return
		def = all[0]
	car = CarFactory.create(def, Game.car_setup(def.id).merged({"audio": true}))
	add_child(car)
	car.reset_requested.connect(respawn)
	car.global_transform = _spawn_transform()
	cam = ChaseCamera.new()
	cam.name = "ChaseCamera"
	add_child(cam)
	cam.set_target(car)
	Events.player_car_spawned.emit(car)


func _spawn_transform() -> Transform3D:
	if roads.is_empty():
		return Transform3D(Basis.IDENTITY, Vector3(0, 2, 0))
	var spawn: Dictionary = map.get("spawn", {})
	var road: RoadBuilder.Road = roads[0]
	for r: RoadBuilder.Road in roads:
		if r.id == String(spawn.get("road", "")):
			road = r
	var dist := float(spawn.get("distance", 10.0))
	if online:
		var resume := Game.net.resume_state
		if resume != null:
			return Transform3D(resume.basis(), resume.position + Vector3.UP * 0.6)
		dist += float(maxi(Game.net.slot, 0)) * 14.0 # one car length + gap per slot
	return road.transform_at(road.index_at_distance(dist), 0.9)


func _build_ui() -> void:
	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.set_car(car)
	hud.pause_pressed.connect(toggle_pause)
	hud.place_pressed.connect(_on_place_pressed)
	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)
	pause_menu.resume_requested.connect(toggle_pause)
	pause_menu.reset_requested.connect(_on_pause_reset)
	pause_menu.map_requested.connect(_open_map)
	hud.setup_minimap(map, car, cam.camera if cam != null else null)


func _open_map() -> void:
	var ms := MapScreen.new()
	var others: Array = sync.remote_cars.values() if sync != null else []
	var found: Array = Game.profile.profile.get("secrets", []) if Game.profile != null else []
	add_child(ms)
	ms.setup(map, car, others, found, hud.waypoint)
	ms.view.waypoint_chosen.connect(func(p: Vector3, _l: String) -> void: hud.set_waypoint(p))


func _on_pause_reset() -> void:
	toggle_pause()
	respawn()


# --- missions (M3) ------------------------------------------------------------

func _setup_missions() -> void:
	var net: NetClient = Game.net
	mission_view = MissionView.new()
	mission_view.name = "Missions"
	add_child(mission_view)
	mission_view.setup(net, String(map.get("id", "test_track")))
	mission_view.car_of_slot = func(slot: int) -> Node3D:
		if slot == net.slot:
			return car
		return sync.remote_cars.get(slot)
	mission_hud = MissionHud.new()
	mission_hud.name = "MissionHud"
	hud.add_mission_hud(mission_hud)
	mission_hud.setup(net, mission_view, car)
	results = ResultsScreen.new()
	results.name = "Results"
	add_child(results)
	results.setup(net)
	results.visibility_toggled.connect(func(open: bool) -> void:
		if not pause_menu.visible:
			hud.on_paused(open)
	)
	if not net.results.is_empty() and net.mission_phase() == Mission.Phase.RESULTS:
		results.show_results(net.results) # came back while the results were shown
	net.mission_changed.connect(_update_controls)
	net.mission_event.connect(_on_mission_event)
	pause_menu.leave_mission_requested.connect(func() -> void:
		net.send_mission_cmd(NetProtocol.MissionCmd.QUIT)
		toggle_pause()
	)
	sync.grid_teleported.connect(_snap_camera_later)
	_update_controls()
	secrets_view = SecretsView.new()
	secrets_view.name = "Secrets"
	add_child(secrets_view)
	var found: Array = Game.profile.profile.get("secrets", []) if Game.profile != null else []
	secrets_view.setup(secrets, heightfield, car, found)
	net.secret_found.connect(_on_secret_found)


func _on_secret_found(id: String, credits: int, duplicate: bool, saved: bool) -> void:
	secrets_view.mark_found(id)
	if duplicate:
		Events.toast.emit(tr("SECRET_ALREADY"))
		return
	var text := tr("SECRET_FOUND") % credits
	if not saved:
		text += "\n" + tr("RESULTS_NOT_SAVED")
	elif Game.profile != null and not Game.profile.profile.is_empty():
		Game.profile.profile["credits"] = int(Game.profile.profile.get("credits", 0)) + credits
		var list: Array = Game.profile.profile.get("secrets", [])
		list.append(id)
		Game.profile.profile["secrets"] = list
	Events.toast.emit(text)


## Controls are locked during the 3-2-1 countdown on the start grid and while paused.
func _update_controls() -> void:
	if car == null:
		return
	var countdown := false
	var in_mission := false
	if online and Game.net != null:
		var phase := Game.net.mission_phase()
		var mine := Game.net.in_mission_team()
		countdown = mine and phase == Mission.Phase.COUNTDOWN
		in_mission = mine and (phase == Mission.Phase.COUNTDOWN or phase == Mission.Phase.RUNNING)
	car.controls_enabled = not pause_menu.visible and not countdown
	pause_menu.set_mission_active(in_mission)


func _on_mission_event(kind: int, slot: int, cp: int, _ms: int) -> void:
	var net: NetClient = Game.net
	var mine := slot == net.slot
	var nick := String(net.player(slot).get("nickname", "?"))
	var text := ""
	match kind:
		Mission.Ev.CHECKPOINT:
			text = tr("MISSION_EV_CP") if mine else tr("MISSION_EV_CP_OTHER") % nick
		Mission.Ev.PAIRED:
			text = tr("MISSION_EV_PAIRED")
		Mission.Ev.FINISHED:
			text = tr("MISSION_EV_FINISHED") if mine else tr("MISSION_EV_FINISHED_OTHER") % nick
		Mission.Ev.REJECTED:
			text = tr("MISSION_EV_REJECTED") if mine else ""
		Mission.Ev.PAUSED:
			text = tr("MISSION_EV_PAUSED")
		Mission.Ev.RESUMED:
			text = tr("MISSION_EV_RESUMED")
		Mission.Ev.ABORTED:
			text = tr("MISSION_EV_ABORTED")
		Mission.Ev.DROPPED:
			text = tr("MISSION_EV_DROPPED") % nick if not mine else ""
		Mission.Ev.CARGO_BROKEN:
			text = tr("MISSION_EV_CARGO_BROKEN") if mine else tr("MISSION_EV_CARGO_BROKEN_OTHER") % nick
		Mission.Ev.CONVOY_WARN:
			text = tr("MISSION_EV_CONVOY_WARN") % cp
		Mission.Ev.TOW_ATTACHED:
			text = tr("MISSION_EV_TOW_ATTACHED") if mine else tr("MISSION_EV_TOW_ATTACHED_OTHER") % nick
		Mission.Ev.TOW_BROKEN:
			text = tr("MISSION_EV_TOW_BROKEN") % cp
		Mission.Ev.LAP:
			text = tr("MISSION_EV_LAP") % (cp + 1) if mine else ""
		Mission.Ev.CAUGHT:
			text = tr("MISSION_EV_CAUGHT") if mine else tr("MISSION_EV_CAUGHT_OTHER") % nick
		Mission.Ev.CHASE:
			text = tr("MISSION_EV_CHASE") if cp == 0 else ""
	if text != "":
		Events.toast.emit(text)


## M9 world events (GDD §9.3): a light pillar on the spot, toasts, map dot (MapView).
func _on_world_event(op: int, ev: Dictionary) -> void:
	var net: NetClient = Game.net
	var kind_key := "EVENT_CACHE" if int(ev["kind"]) == WorldEvents.Kind.CACHE else "EVENT_DASH"
	if op == 1:
		_show_event_beacon(ev["pos"], int(ev["kind"]))
		var dist := 0.0
		if car != null:
			dist = car.global_position.distance_to(ev["pos"])
		Events.toast.emit(tr(kind_key) % [roundi(dist), roundi(float(ev["left_ms"]) / 1000.0)])
		if sound != null:
			sound.play("sfx_beep")
		return
	if _event_beacon != null:
		_event_beacon.queue_free()
		_event_beacon = null
	var slot := int(ev["slot"])
	if slot == net.slot:
		Events.toast.emit(tr("EVENT_TAKEN") % int(ev["credits"]))
		if sound != null:
			sound.play("sfx_finish")
	elif slot != 255:
		Events.toast.emit(tr("EVENT_TAKEN_OTHER") % String(net.player(slot).get("nickname", "?")))
	else:
		Events.toast.emit(tr("EVENT_EXPIRED"))


func _show_event_beacon(pos: Vector3, kind: int) -> void:
	if _event_beacon != null:
		_event_beacon.queue_free()
	_event_beacon = Node3D.new()
	_event_beacon.name = "EventBeacon"
	var col := Color(1.0, 0.55, 0.1) if kind == WorldEvents.Kind.CACHE else Color(1.0, 0.2, 0.6)
	var pillar := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.2
	cyl.bottom_radius = 1.2
	cyl.height = 60.0
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(col, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	cyl.material = mat
	pillar.mesh = cyl
	pillar.position = Vector3(0, 30.0, 0)
	pillar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_event_beacon.add_child(pillar)
	var box := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.4, 1.0, 1.4)
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = col
	bmat.emission_enabled = true
	bmat.emission = col
	bm.material = bmat
	box.mesh = bm
	box.position = Vector3(0, 0.8, 0)
	_event_beacon.add_child(box)
	add_child(_event_beacon)
	var y := heightfield.get_height(pos.x, pos.z) if heightfield != null else pos.y
	_event_beacon.global_position = Vector3(pos.x, maxf(pos.y, y), pos.z)


func _snap_camera_later() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	if is_instance_valid(cam):
		cam.snap()


# --- gameplay ---------------------------------------------------------------

## Puts the car back on the road at the nearest sample, facing the driving direction.
func respawn() -> void:
	if car == null or roads.is_empty():
		return
	# Nearest point over all roads of the map.
	var road: RoadBuilder.Road = roads[0]
	var idx := 0
	var best := INF
	for r: RoadBuilder.Road in roads:
		var i := r.nearest_index(car.global_position)
		var d := r.samples[i].pos.distance_squared_to(car.global_position)
		if d < best:
			best = d
			road = r
			idx = i
	car.teleport(road.transform_at(idx, 0.9))
	Events.toast.emit(tr("TOAST_CAR_RESET"))
	# The teleport is applied inside the next physics step; snap the camera after it.
	await get_tree().physics_frame
	await get_tree().physics_frame
	if is_instance_valid(cam):
		cam.snap()


func toggle_pause() -> void:
	var paused := not pause_menu.visible
	if not online:
		get_tree().paused = paused
	InputSetup.release_all()
	hud.on_paused(paused)
	pause_menu.set_open(paused)
	if online:
		# The world keeps running online: the car just stops taking input.
		_update_controls()


func _on_back() -> void:
	if pause_menu.is_settings_open():
		pause_menu.close_settings()
		return
	toggle_pause()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("reset_car"):
		respawn()


# --- settings & quality -------------------------------------------------------

func _apply_settings() -> void:
	if car != null and car.input != null:
		var scheme := Settings.get_string("controls", "scheme")
		car.input.tilt_enabled = scheme == "tilt"
		car.input.tilt_invert = Settings.get_bool("controls", "tilt_invert")
		car.input.tilt_zero_deg = Settings.get_float("controls", "tilt_zero_deg")
		car.input.tilt_sensitivity = Settings.get_float("controls", "tilt_sensitivity")
		car.input.auto_gas = Settings.get_bool("controls", "auto_gas")
		car.input.steer_speed = car.def.steering_speed * Settings.get_float("controls", "steer_speed")
	if cam != null:
		cam.distance = clampf(Settings.get_float("camera", "distance"), 6.0, 8.0)
		cam.auto_return = Settings.get_bool("camera", "auto_return")
		cam.hood = Settings.get_bool("camera", "hood")
	if hud != null:
		hud.apply_settings()
	var q := Settings.get_string("graphics", "quality")
	_apply_quality(q if q != "" else "medium")


func _apply_quality(profile_name: String) -> void:
	_quality = profile_name
	var fps_override := int(Settings.get_value("graphics", "fps_limit"))
	var p := QualityProfiles.apply(profile_name, get_viewport(), sun, cam.camera if cam else null, env, fps_override)
	var view := float(p.get("view_distance", 250.0))
	for mi in _chunks:
		mi.visibility_range_end = view + 96.0
	var density := float(p.get("props_density", 1.0))
	for m in _props:
		var count := m.multimesh.instance_count
		m.multimesh.visible_instance_count = int(float(count) * density)
		m.visibility_range_end = view
	# M8 culling: houses disappear past the view distance (+60 m, they hide in the fog).
	for h in _houses:
		_set_view_range(h, view + 60.0)
	if traffic_view != null:
		traffic_view.set_quality(profile_name)
	Events.quality_applied.emit(profile_name)
	Log.info("world", "quality %s applied (view %.0f m)" % [profile_name, view])


static func _set_view_range(n: Node, dist: float) -> void:
	if n is GeometryInstance3D:
		var g := n as GeometryInstance3D
		g.visibility_range_end = dist
		g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED # no alpha cost
	for c in n.get_children():
		_set_view_range(c, dist)


func _on_setting_changed(section: String, key: String, _value: Variant) -> void:
	if section == "graphics" and key == "quality" and Settings.get_string("graphics", "quality") == "":
		_start_benchmark_if_needed()
		return
	_apply_settings()


## GDD §3: pick the profile with a short (2 s) benchmark on first launch.
func _start_benchmark_if_needed() -> void:
	if Settings.get_string("graphics", "quality") != "":
		return
	_apply_quality("medium")
	Engine.max_fps = 0
	_bench_active = true
	_bench_time = -0.5 # 0.5 s warm-up
	_bench_frames = 0
	Events.toast.emit(tr("BENCH_RUNNING"))


func _process(delta: float) -> void:
	_stream_chunks()
	_update_place()
	if sync != null and hud.minimap != null:
		hud.minimap.others = sync.remote_cars.values()
	if not _bench_active:
		return
	_bench_time += delta
	if _bench_time > 0.0:
		_bench_frames += 1
	if _bench_time >= 2.0:
		_bench_active = false
		var fps := float(_bench_frames) / _bench_time
		var picked := QualityProfiles.pick_from_benchmark(fps)
		Log.info("world", "benchmark %.1f fps -> %s" % [fps, picked])
		Settings.set_value("graphics", "quality", picked)
		Events.toast.emit(tr("BENCH_RESULT") % tr("SET_QUALITY_" + picked.to_upper()))


# --- loading overlay -------------------------------------------------------------

func _show_loading() -> void:
	_loading = CanvasLayer.new()
	_loading.layer = 50
	add_child(_loading)
	var bg := UiTheme.make_background()
	_loading.add_child(bg)
	_loading_label = UiTheme.make_label(tr("LOADING"), 40)
	_loading_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_loading_label.grow_vertical = Control.GROW_DIRECTION_BOTH
	_loading.add_child(_loading_label)


func _set_loading_text(text: String) -> void:
	if _loading_label != null:
		_loading_label.text = text


func _hide_loading() -> void:
	if _loading != null:
		_loading.queue_free()
		_loading = null
		_loading_label = null
