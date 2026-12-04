class_name MissionDirector
extends RefCounted
## Missions of one room (server side): watches the start zones of every mission of the
## map, opens a run (Mission, phase LOBBY) when a player enters one, and keeps at most
## one run active per room. After a run the start zones stay disarmed until nobody is
## inside them, so a team that stops at the finish does not start the next run by
## accident. Pure logic like NetRoom; the server forwards the outputs.

const SECRET_RADIUS := 8.0

var room: NetRoom
var map_id := ""
var roads: RoadIndex
var defs: Array[MissionDef] = []
var run: Mission
var armed := {} # mission id -> bool
## Outputs collected from the run, drained by the server after every call.
var dirty := true
var events: Array[Dictionary] = []
var teleports: Array[Dictionary] = []
var reward_jobs: Array[Dictionary] = []
var results := {} # set once when a run shows its results
## Secrets of the map (GDD §5.2): one-time rewards for driving to a hidden spot.
var secrets: Array = []
## Found secrets to report: {"identity", "id", "credits", "duplicate", "saved"}.
var secret_results: Array[Dictionary] = []
## M9 random world events (GDD §9.3).
var events_world: WorldEvents
var _now_ms := 0
var _next_run_id := 1
var _found := {} # "identity|secret id" -> true (this session)
var _secret_jobs := {} # nonce -> {"identity", "id"}


func _init(p_room: NetRoom, p_map_id: String) -> void:
	room = p_room
	map_id = p_map_id
	roads = MissionRegistry.roads_for(map_id)
	defs = MissionRegistry.for_map(map_id)
	var path := "res://data/maps/%s.json" % map_id
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			secrets = (parsed as Dictionary).get("secrets", [])


## Directors created by tests can use their own definitions.
func use_defs(list: Array[MissionDef]) -> void:
	defs = list


func tick(now_ms: int) -> void:
	_now_ms = now_ms
	_tick_world_events(now_ms)
	if run != null:
		run.tick(now_ms)
		_collect()
		_next_run_id = maxi(_next_run_id, run.run_id + 1)
		if run.phase == Mission.Phase.CLEANUP:
			if run.started:
				armed.clear() # everyone must leave the zones first
			Log.info("missions", "room %s: %s closed" % [room.code, run.def.id])
			run = null
			dirty = true
		return
	for d in defs:
		var inside := _anyone_in_zone(d)
		if not bool(armed.get(d.id, false)):
			if not inside:
				armed[d.id] = true
			continue
		if inside:
			run = create_run(d)
			run.tick(now_ms)
			_collect()
			dirty = true
			return


func on_state(slot_id: int, prev: Vector3, st: NetCarState, reset: bool) -> void:
	if run != null:
		run.on_state(slot_id, prev, st, reset)
		_collect()
	_check_secrets(slot_id, st.position)
	if events_world != null:
		var s := room.find_slot(slot_id)
		if s != null:
			events_world.on_state(slot_id, s.identity, st.position, _now_ms)
			reward_jobs.append_array(events_world.reward_jobs)
			events_world.reward_jobs.clear()


func _tick_world_events(now_ms: int) -> void:
	if events_world == null:
		return
	var players: Array = []
	for s in room.slots:
		if s.connected() and s.last_state != null:
			players.append({"slot": s.id, "identity": s.identity, "pos": s.last_state.position})
	events_world.tick(now_ms, players, run != null)


func _check_secrets(slot_id: int, p: Vector3) -> void:
	var s := room.find_slot(slot_id)
	if s == null:
		return
	for sec: Dictionary in secrets:
		var pos: Array = sec["pos"]
		if Vector2(p.x - float(pos[0]), p.z - float(pos[1])).length() > SECRET_RADIUS:
			continue
		var key := s.identity + "|" + String(sec["id"])
		if _found.has(key):
			continue
		_found[key] = true
		var nonce := "secret:%s:%s" % [String(sec["id"]), s.identity]
		_secret_jobs[nonce] = {"identity": s.identity, "id": String(sec["id"])}
		var credits := int(sec.get("reward", 200))
		reward_jobs.append({
			"nonce": nonce, "identity": s.identity, "profile_id": s.identity.substr(2) if s.identity.begins_with("p:") else "",
			"mission_id": "secret_" + String(sec["id"]), "credits": credits, "xp": roundi(credits * 0.2),
			"rep_type": "street", "rep": 0, "coop_rep": 0, "completed": false, "time_ms": 0, "km": 0.0,
			"party_id": "", "secret": true,
		})


func on_command(slot_id: int, cmd: int, run_id: int) -> void:
	if run != null and run.run_id == run_id:
		run.on_command(slot_id, cmd)
		_collect()


func reward_done(nonce: String, result: Dictionary) -> void:
	if nonce.begins_with("event:"):
		return # the taker already saw the planned credits (WORLD_EVENT closed)
	if _secret_jobs.has(nonce):
		var job: Dictionary = _secret_jobs[nonce]
		_secret_jobs.erase(nonce)
		secret_results.append({"identity": job["identity"], "id": job["id"], "credits": int(result.get("credits", 0)),
			"duplicate": bool(result.get("duplicate", false)), "saved": bool(result.get("saved", false))})
		return
	if run != null:
		run.reward_done(nonce, result)


func is_dirty() -> bool:
	return dirty or (run != null and run.dirty)


func clear_dirty() -> void:
	dirty = false
	if run != null:
		run.dirty = false


func _collect() -> void:
	events.append_array(run.events)
	run.events.clear()
	teleports.append_array(run.teleports)
	run.teleports.clear()
	reward_jobs.append_array(run.reward_jobs)
	run.reward_jobs.clear()
	if run.results_dirty:
		run.results_dirty = false
		results = run.results


func create_run(d: MissionDef) -> Mission:
	var m: Mission
	match d.type:
		MissionDef.TYPE_RALLY:
			m = MissionCheckpointRally.new(d, room, roads, _next_run_id)
		MissionDef.TYPE_DELIVERY:
			m = MissionDelivery.new(d, room, roads, _next_run_id)
		MissionDef.TYPE_CIRCUIT:
			m = MissionCircuit.new(d, room, roads, _next_run_id)
		MissionDef.TYPE_TIME_ATTACK:
			m = MissionTimeAttack.new(d, room, roads, _next_run_id)
		MissionDef.TYPE_OFFROAD:
			m = MissionOffroad.new(d, room, roads, _next_run_id)
		MissionDef.TYPE_CONVOY:
			m = MissionConvoy.new(d, room, roads, _next_run_id)
		MissionDef.TYPE_RESCUE:
			m = MissionRescue.new(d, room, roads, _next_run_id)
		MissionDef.TYPE_SURVIVAL:
			m = MissionSurvival.new(d, room, roads, _next_run_id)
		_:
			m = MissionSprint.new(d, room, roads, _next_run_id)
	_next_run_id += 1
	Log.info("missions", "room %s: %s open (run %d)" % [room.code, d.id, m.run_id])
	return m


## Mission state for the wire; {} -> phase IDLE (no run).
func state() -> Dictionary:
	if run == null:
		return {"phase": Mission.Phase.IDLE, "mission_id": "", "run_id": 0, "elapsed_ms": 0, "countdown_ms": 0,
			"paused": false, "pause_left_ms": 0, "team_next": 0, "paired_hold_ms": 0, "outcome": 0, "players": [],
			"obj": Vector3.INF, "obj_slot": 255}
	return run.state()


func _anyone_in_zone(d: MissionDef) -> bool:
	for s in room.slots:
		if not s.connected() or s.last_state == null:
			continue
		var p := s.last_state.position
		if Vector2(p.x - d.start_pos.x, p.z - d.start_pos.z).length() <= d.start_radius \
				and absf(p.y - d.start_pos.y) <= Mission.ZONE_HEIGHT:
			return true
	return false
