extends "res://tests/base_test.gd"
## M7 (GDD §9): road traffic is deterministic, stops behind a player and only its delays
## travel over the network; NPC racers keep to corner speeds, make mistakes and are
## kept close by a ±8 % rubber band.


func test_traffic_plan_fills_the_region_roads() -> void:
	var plan := TrafficPlan.for_map("region")
	check(plan.npcs.size() >= 20 and plan.npcs.size() <= 80, "20-80 NPCs on 11.7 km (%d)" % plan.npcs.size())
	var skip: Array = plan.cfg["skip_roads"]
	var kinds := {}
	for n in plan.npcs:
		check(not skip.has(n.line.id), "no traffic on %s" % n.line.id)
		kinds[n.kind] = true
		var xf := plan.transform_at(n, 37.0, 0.0)
		var off := plan.roads.off_road_distance(xf.origin)
		check(off < 0.5, "npc %d (%s) drives on the road (%.1f m off)" % [n.id, n.line.id, off])
	check(kinds.size() >= 3, "cars, vans, trucks/buses (%s)" % str(kinds.keys()))
	var again := TrafficPlan.create(plan.roads, JSON.parse_string(FileAccess.get_file_as_string("res://data/maps/region.json")))
	check_eq(again.npcs.size(), plan.npcs.size(), "same plan on every machine")
	check_near(again.npcs[5].start_d, plan.npcs[5].start_d, 0.0001, "same seed, same start")
	check_eq(again.transform_at(again.npcs[5], 99.0, 1.5).origin.snapped(Vector3.ONE * 0.01),
		plan.transform_at(plan.npcs[5], 99.0, 1.5).origin.snapped(Vector3.ONE * 0.01), "position is a function of time")


func test_open_road_npc_turns_back_on_the_other_lane() -> void:
	var plan := TrafficPlan.for_map("region")
	var n: TrafficPlan.Npc = null
	for c in plan.npcs:
		if not c.line.closed:
			n = c
			break
	check(n != null, "an NPC on an open road")
	var t_out := (n.line.length * 0.5 - n.start_d) / n.speed
	var t_back := (n.line.length * 1.5 - n.start_d) / n.speed
	if t_out < 0.0:
		t_out += n.line.length * 2.0 / n.speed
	var a := plan.transform_at(n, t_out, 0.0)
	var b := plan.transform_at(n, t_back, 0.0)
	check(a.origin.distance_to(b.origin) > 3.5, "out and back lanes differ (%.1f m)" % a.origin.distance_to(b.origin))
	check((-a.basis.z).dot(-b.basis.z) < -0.9, "it drives the other way back")


func test_traffic_waits_behind_a_player_and_reports_delays() -> void:
	var plan := TrafficPlan.for_map("region")
	var sim := TrafficSim.new(plan)
	var n := plan.npcs[0]
	var t := 20.0
	var xf := plan.transform_at(n, t, 0.0)
	var player := xf.origin + (-xf.basis.z) * 9.0 # 9 m ahead, in its lane
	for _i in 30: # 3 s
		t += 0.1
		sim.tick([player], t, 0.1)
	check_near(sim.delay(n.id), 3.0, 0.15, "the NPC waited 3 s")
	check(plan.transform_at(n, t, sim.delay(n.id)).origin.distance_to(xf.origin) < 0.5, "and did not move")
	var sent := sim.drain()
	check(sent.has(n.id), "its delay is reported")
	check(sim.drain().is_empty(), "nothing new to report")
	var far := [player + Vector3(0, 0, 900)]
	t += 0.1
	sim.tick([xf.origin + xf.basis.x * 30.0], t, 0.1) # player beside the road: lane clear
	var last := sim.drain()
	check(last.is_empty() or int(last[n.id]) == roundi(sim.delay(n.id) * 1000.0), "final delay sent when the way clears")
	var before := sim.delay(n.id)
	for _i in 10:
		t += 0.1
		sim.tick(far, t, 0.1)
	check_near(sim.delay(n.id), before, 0.0001, "no player near: no delay")
	check(plan.transform_at(n, t, sim.delay(n.id)).origin.distance_to(xf.origin) > 5.0, "moving again")
	var other := TrafficSim.new(plan)
	other.apply(sim.all_delays_ms())
	check_near(other.delay(n.id), sim.delay(n.id), 0.001, "client applies the server's delays")


func test_traffic_message_roundtrip() -> void:
	var m := NetProtocol.decode(NetProtocol.traffic({3: 1500, 70: 0, 999: 123456}))
	check_eq(int(m["type"]), NetProtocol.Msg.TRAFFIC, "type")
	check_eq(m["delays"], {3: 1500, 70: 0, 999: 123456}, "delays")


func _free_lap(skill: float, band_ref: float = -INF, mission_id: String = "coastal_circuit_01") -> float:
	var def := MissionRegistry.get_def(mission_id)
	var line := MissionRegistry.roads_for("region").road(String(def.params["road"]))
	var start := float(def.params["start_d"])
	var r := RacerAI.create(line, start, "T", skill, float(def.params["racer_top_kmh"]), 5,
		float(def.params.get("racer_grip", 1.0)))
	r.mistake_every = 1e9
	r._next_mistake = 1e9
	var t := 0.0
	while r.d < start + line.length * float(def.laps) and t < 900.0:
		r.step(0.05, band_ref)
		t += 0.05
	return t


func test_racer_pace_is_close_to_the_gold_time() -> void:
	for id in ["coastal_circuit_01", "forest_circuit_01"]:
		var def := MissionRegistry.get_def(id)
		check(def != null and int(def.params.get("npc_racers", 0)) >= 3, "%s has 3-5 NPC racers" % id)
		var gold := float(def.gold_time_s)
		var slow := _free_lap(0.86, -INF, id)
		var fast := _free_lap(0.96, -INF, id)
		check(fast < slow, "%s: skill matters (%.1f < %.1f s)" % [id, fast, slow])
		check(fast > gold * 0.85 and slow < gold * 1.35, "%s: %.0f-%.0f s around gold %.0f s" % [id, fast, slow, gold])


func test_racer_slows_for_corners_and_rubber_band_is_limited() -> void:
	var line := MissionRegistry.roads_for("region").road("circuit")
	var vmax := RacerAI.corner_speeds(line)
	var lo := INF
	var hi := 0.0
	for v in vmax:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	check(lo < 25.0 and hi > 60.0, "corners slower than straights (%.0f..%.0f m/s)" % [lo, hi])
	var free := _free_lap(0.9)
	var held := _free_lap(0.9, -1e6) # the players are far behind: -8 %
	check(held > free * 1.03 and held < free * 1.1, "rubber band at most 8 %% (%.1f vs %.1f s)" % [held, free])


func test_racer_mistakes_cost_time() -> void:
	var line := MissionRegistry.roads_for("region").road("circuit")
	var clean := RacerAI.create(line, 60.0, "A", 0.9, 150.0, 9)
	clean.mistake_every = 1e9
	clean._next_mistake = 1e9
	var sloppy := RacerAI.create(line, 60.0, "B", 0.9, 150.0, 9)
	sloppy.mistake_every = 10.0
	sloppy._next_mistake = 10.0
	for _i in 1200:
		clean.step(0.05, -INF)
		sloppy.step(0.05, -INF)
	check(sloppy.d < clean.d - 20.0, "mistakes lose ground (%.0f m)" % (clean.d - sloppy.d))


## M9 world events (GDD §9.3): one at a time, near a player, on a road; first one there
## takes it; expires; not while a mission runs.
func test_world_events_spawn_take_and_expire() -> void:
	var roads := MissionRegistry.roads_for("region")
	var we := WorldEvents.new(roads, 42)
	we.min_gap_ms = 1000
	we.max_gap_ms = 1000
	var p := roads.road("coast_hwy").point_at(1500.0)
	var players := [{"slot": 0, "identity": "dev:a", "pos": p}]
	we.tick(0, players, false)
	we.tick(900, players, false)
	check(we.spawned.is_empty(), "nothing before the gap")
	we.tick(1000, players, true)
	check(we.spawned.is_empty(), "nothing while a mission runs")
	we.tick(1100, players, false)
	check_eq(we.spawned.size(), 1, "one event")
	var ev: Dictionary = we.spawned[0]
	var pos: Vector3 = ev["pos"]
	var flat := Vector2(pos.x - p.x, pos.z - p.z).length()
	check(flat > 120.0 and flat < 460.0, "250-450 m along the road (%.0f m straight)" % flat)
	check(roads.off_road_distance(pos) < 0.5, "on the road")
	we.tick(1200, players, false)
	check_eq(we.spawned.size(), 1, "max one active")
	we.on_state(0, "dev:a", p, 1300)
	check(we.closed.is_empty(), "far away: nothing")
	we.on_state(0, "dev:a", pos + Vector3(3, 0, 3), 1400)
	check_eq(we.closed.size(), 1, "taken")
	check_eq(int(we.closed[0]["slot"]), 0, "by slot 0")
	check_eq(we.reward_jobs.size(), 1, "reward through the lobby")
	check(bool(we.reward_jobs[0]["secret"]) and String(we.reward_jobs[0]["nonce"]).begins_with("event:"), "no anti-farm, event nonce")
	check(we.active.is_empty(), "closed")
	we.tick(2400, players, false)
	check_eq(we.spawned.size(), 2, "the next one after the gap")
	var exp := int(we.active["expires_ms"])
	we.tick(exp, players, false)
	check_eq(int(we.closed[1]["slot"]), 255, "expired")
	var m := NetProtocol.decode(NetProtocol.world_event(1, we.spawned[1], 5000))
	check_eq(int(m["kind"]), int(we.spawned[1]["kind"]), "kind on the wire")
	check(Vector3(m["pos"]).distance_to(we.spawned[1]["pos"]) < 0.2, "position on the wire")
	check_eq(int(m["left_ms"]), 5000, "time left")
