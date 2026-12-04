class_name MissionCircuit
extends MissionSprint
## Circuit (GDD §8.2): several laps of a closed track; MissionDef repeats the lap's
## checkpoints `laps` times. Everyone races on their own against 3-5 NPC racers
## (params "npc_racers", "road", M7); the results rank players and racers by time.

## Racer names are localization keys (the client translates rows with slot 255).
const RACER_NAMES: Array[String] = ["RACER_1", "RACER_2", "RACER_3", "RACER_4", "RACER_5"]
const RACER_STATE_MS := 250

var racers: Array[RacerAI] = []
var _racer_acc := 0


func _mode_reset() -> void:
	super._mode_reset()
	racers.clear()
	var count := int(def.params.get("npc_racers", 0))
	var line := roads.road(String(def.params.get("road", ""))) if roads != null else null
	if count <= 0 or line == null:
		return
	var start_d := float(def.params.get("start_d", 0.0))
	var top := float(def.params.get("racer_top_kmh", 170.0))
	var grip := float(def.params.get("racer_grip", 1.0))
	for k in count:
		var row := 2.0 + floorf(float(k) / 2.0)
		var r := RacerAI.create(line, start_d - row * MissionDef.GRID_ROW, RACER_NAMES[k % RACER_NAMES.size()],
			0.86 + 0.05 * float(k % 3), top, run_id * 31 + k, grip)
		r.lateral = -MissionDef.GRID_SIDE if k % 2 == 0 else MissionDef.GRID_SIDE
		racers.append(r)


func _mode_tick(dt: int, connected: Array[Member]) -> void:
	if racers.is_empty():
		return
	var best := -INF
	var start_d := float(def.params.get("start_d", 0.0))
	var lap_len := racers[0].line.length
	for m in connected:
		# Human progress along the road: checkpoints passed x checkpoint spacing.
		best = maxf(best, start_d + float(m.next_cp) / float(maxi(def.lap_size, 1)) * lap_len)
	var finish := start_d + lap_len * float(def.laps)
	for r in racers:
		if r.finish_ms > 0:
			continue
		r.step(float(dt) / 1000.0, best)
		if r.d >= finish:
			r.finish_ms = elapsed_ms
	_racer_acc += dt
	if _racer_acc >= RACER_STATE_MS:
		_racer_acc = 0
		dirty = true


func _mode_racers() -> Array:
	var out := []
	for r in racers:
		out.append({"d": r.d, "v": r.v})
	return out


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	var before := m.next_cp
	super._mode_on_state(m, prev, pos)
	if def.lap_size > 0 and m.next_cp != before and m.next_cp % def.lap_size == 0 and not m.finished:
		_emit(Ev.LAP, m.slot_id, floori(float(m.next_cp) / float(def.lap_size)))


func _mode_place(m: Member) -> int:
	if not m.finished:
		return 0
	var place := 1
	for o in members:
		if o != m and o.finished and o.finish_ms < m.finish_ms:
			place += 1
	for r in racers:
		if r.finish_ms > 0 and r.finish_ms < m.finish_ms:
			place += 1
	return place


## Results get a row per NPC racer (slot 255, no rewards).
func _enter_results() -> void:
	if outcome == Outcome.SUCCESS and not racers.is_empty():
		# Racers still on track when the last player finished: projected finish time.
		var finish := float(def.params.get("start_d", 0.0)) + racers[0].line.length * float(def.laps)
		for r in racers:
			if r.finish_ms <= 0:
				r.finish_ms = elapsed_ms + roundi((finish - r.d) / maxf(r.v, 12.0) * 1000.0)
	super._enter_results()
	var rows: Array = results.get("rows", [])
	for r in racers:
		rows.append({"slot": 255, "nickname": r.name, "status": Mission.Status.OK if r.finish_ms > 0 else Mission.Status.DNF,
			"time_ms": r.finish_ms if r.finish_ms > 0 else elapsed_ms, "scores": [0, 0, 0, 0], "quality": 0.0,
			"credits": 0, "xp": 0, "rep": 0, "farm": 1.0, "saved": false, "level_up": false, "level": 0,
			"credits_total": 0, "xp_now": 0, "xp_next": 0, "place": _racer_place(r), "record": false})
	# Finishers by place, then the rest.
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a["place"]) if int(a["place"]) > 0 else 99
		var pb := int(b["place"]) if int(b["place"]) > 0 else 99
		return pa < pb)
	results["rows"] = rows


func _racer_place(r: RacerAI) -> int:
	if r.finish_ms <= 0:
		return 0
	var place := 1
	for o in racers:
		if o != r and o.finish_ms > 0 and o.finish_ms < r.finish_ms:
			place += 1
	for m in members:
		if m.finished and m.finish_ms < r.finish_ms:
			place += 1
	return place
