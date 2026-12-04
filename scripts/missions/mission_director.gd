class_name MissionDirector
extends RefCounted
## Missions of one room (server side): watches the start zones of every mission of the
## map, opens a run (Mission, phase LOBBY) when a player enters one, and keeps at most
## one run active per room. After a run the start zones stay disarmed until nobody is
## inside them, so a team that stops at the finish does not start the next run by
## accident. Pure logic like NetRoom; the server forwards the outputs.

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
var _next_run_id := 1


func _init(p_room: NetRoom, p_map_id: String) -> void:
	room = p_room
	map_id = p_map_id
	roads = MissionRegistry.roads_for(map_id)
	defs = MissionRegistry.for_map(map_id)


## Directors created by tests can use their own definitions.
func use_defs(list: Array[MissionDef]) -> void:
	defs = list


func tick(now_ms: int) -> void:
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


func on_command(slot_id: int, cmd: int, run_id: int) -> void:
	if run != null and run.run_id == run_id:
		run.on_command(slot_id, cmd)
		_collect()


func reward_done(nonce: String, result: Dictionary) -> void:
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
	if d.is_rally():
		m = MissionCheckpointRally.new(d, room, roads, _next_run_id)
	else:
		m = MissionSprint.new(d, room, roads, _next_run_id)
	_next_run_id += 1
	Log.info("missions", "room %s: %s open (run %d)" % [room.code, d.id, m.run_id])
	return m


## Mission state for the wire; {} -> phase IDLE (no run).
func state() -> Dictionary:
	if run == null:
		return {"phase": Mission.Phase.IDLE, "mission_id": "", "run_id": 0, "elapsed_ms": 0, "countdown_ms": 0,
			"paused": false, "pause_left_ms": 0, "team_next": 0, "paired_hold_ms": 0, "outcome": 0, "players": []}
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
