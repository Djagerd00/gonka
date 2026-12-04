extends "res://tests/base_test.gd"
## Mission framework (GDD §8, M3 acceptance) without sockets: a real NetRoom (all
## movement checks on) + MissionDirector, driven by route bots on the test track.
## Covers: mission files, start zone → countdown → grid, Checkpoint Rally with paired
## points, Sprint, rewards, pause/reconnect/FAILED_TEAM, retry, and cheating attempts.

const Bot := preload("res://tests/support/route_bot.gd")
const RALLY := "coast_rally_01"
const SPRINT := "coast_sprint_01"
const STEP_MS := 50


class Harness:
	var room := NetRoom.new("TEST01")
	var dir: MissionDirector
	var line: RoadIndex.RoadLine
	var bots := {} # peer_id -> Bot
	var now := 1000
	var events: Array[Dictionary] = []
	var jobs: Array[Dictionary] = []
	var results := {}
	var rejected_states := 0

	func _init() -> void:
		room.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
		room.join("dev:b", 11, "Bob", "pico_city", Color.BLUE, 176.0, 0)
		room.start(10, "test_track")
		dir = MissionDirector.new(room, "test_track")
		line = MissionRegistry.roads_for("test_track").road("loop")

	func add_bot(peer_id: int, start_d: float, speed: float) -> Variant:
		var b: Variant = Bot.new(line, start_d, 0.0, speed)
		bots[peer_id] = b
		return b

	func slot_of(peer_id: int) -> int:
		var s := room.find_by_peer(peer_id)
		return s.id if s != null else -1

	func bot_of_slot(slot_id: int) -> Variant:
		var s := room.find_slot(slot_id)
		return bots.get(s.peer_id) if s != null else null

	## One 50 ms server step: every connected bot sends a state, the director ticks,
	## outputs are handled like NetServer._flush_mission does.
	func step(skip: Array = []) -> void:
		now += STEP_MS
		for peer_id: int in bots:
			if skip.has(peer_id) or room.find_by_peer(peer_id) == null:
				continue
			var st: NetCarState = bots[peer_id].step(float(STEP_MS) / 1000.0)
			send(peer_id, st)
		dir.tick(now)
		flush()

	func send(peer_id: int, st: NetCarState) -> Dictionary:
		var res := room.on_state(peer_id, st, now)
		if bool(res.get("accepted", false)):
			dir.on_state(slot_of(peer_id), res["prev"], st, bool(res["reset"]))
		else:
			rejected_states += 1
		return res

	func flush() -> void:
		for t: Dictionary in dir.teleports:
			var xf: Transform3D = t["xf"]
			room.issue_teleport(int(t["slot"]), xf.origin)
			var m := dir.run.member_by_slot(int(t["slot"]))
			var bot: Variant = bot_of_slot(int(t["slot"]))
			if bot != null and m != null:
				bot.to_grid(_start_d(), m.grid)
				bot.target_d = bot.d
		dir.teleports.clear()
		events.append_array(dir.events)
		dir.events.clear()
		for job: Dictionary in dir.reward_jobs:
			jobs.append(job)
			dir.reward_done(String(job["nonce"]), {
				"saved": false, "credits": job["credits"], "xp": job["xp"], "rep": job["rep"], "farm": 1.0})
		dir.reward_jobs.clear()
		if not dir.results.is_empty():
			results = dir.results
			dir.results = {}

	func phase() -> int:
		return Mission.Phase.IDLE if dir.run == null else dir.run.phase

	func _start_d() -> float:
		return float(Bot.mission_json(dir.run.def.id)["start"]["d"])

	func run_until(cond: Callable, max_steps: int, skip: Array = []) -> bool:
		for _i in max_steps:
			if bool(cond.call()):
				return true
			step(skip)
		return bool(cond.call())

	func count_events(kind: int) -> int:
		var n := 0
		for e in events:
			if int(e["kind"]) == kind:
				n += 1
		return n


func _h(only: String) -> Harness:
	var h := Harness.new()
	var keep: Array[MissionDef] = []
	keep.append(MissionRegistry.get_def(only))
	h.dir.use_defs(keep)
	return h


## Drives both bots to the start zone of `mission_id` and waits for GO.
func _to_running(h: Harness, mission_id: String, speeds: Array = [30.0, 25.0], peers: Array = [10, 11]) -> bool:
	var start_d := float(Bot.mission_json(mission_id)["start"]["d"])
	var spawn := [20.0, 34.0]
	for i in peers.size():
		var b: Variant = h.add_bot(int(peers[i]), spawn[i], float(speeds[i]))
		b.target_d = start_d - 4.0 + 8.0 * float(i)
	return h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000)


## Rally bots: keep driving, but stop at a paired checkpoint until the team took it.
func _rally_targets(h: Harness, plan: Array) -> void:
	if h.dir.run == null:
		return
	var rally := h.dir.run as MissionCheckpointRally
	for b: Variant in h.bots.values():
		if rally.team_next >= plan.size():
			b.target_d = b.d
		elif bool(plan[rally.team_next]["paired"]):
			b.target_d = float(plan[rally.team_next]["d"])
		else:
			b.target_d = INF


# --- data ------------------------------------------------------------------------

func test_mission_files_are_valid() -> void:
	var files := MissionRegistry.raw_files()
	check(files.size() >= 2, "at least the two M3 missions")
	MissionRegistry.reload()
	var roads := MissionRegistry.roads_for("test_track")
	check(roads != null and roads.roads.size() == 1, "test track roads indexed")
	for f: String in files:
		var raw: Dictionary = files[f]
		var map_roads := MissionRegistry.roads_for(String(raw.get("map", "")))
		var def := MissionDef.from_dict(raw, map_roads)
		check(def.validate().is_empty(), "%s: %s" % [f, "; ".join(def.validate())])
		check_eq(f, def.id + ".json", "file name = id")
		for i in def.checkpoints.size():
			var cp := def.checkpoints[i]
			check(map_roads.is_on_road(cp.pos), "%s checkpoint %d lies on the road" % [def.id, i])
			if def.is_rally():
				check_eq(cp.paired, (i + 1) % 3 == 0, "%s: every 3rd checkpoint is paired (GDD §8.2), #%d" % [def.id, i + 1])
		for g in def.grid:
			check(map_roads.is_on_road(g.origin), "%s grid spot on the road" % def.id)
			check(Vector2(g.origin.x - def.start_pos.x, g.origin.z - def.start_pos.z).length() < def.start_radius,
				"%s grid inside the start zone" % def.id)
	check_eq(MissionRegistry.for_map("test_track").size(), 2, "two missions on the test track")
	var rally := MissionRegistry.get_def(RALLY)
	check(rally != null and rally.is_rally() and rally.min_players == 2, "rally is co-op (2-4)")
	check(MissionRegistry.get_def(SPRINT).min_players == 1, "sprint can be driven alone")


func test_export_includes_mission_data() -> void:
	var cfg := ConfigFile.new()
	check_eq(cfg.load("res://export_presets.cfg"), OK, "export presets load")
	check(String(cfg.get_value("preset.0", "include_filter", "")).contains("data/missions/*.json"),
		"APK contains data/missions/*.json")


# --- rally -----------------------------------------------------------------------

func test_two_bots_complete_checkpoint_rally() -> void:
	var h := _h(RALLY)
	check(_to_running(h, RALLY), "both stopped in the start zone -> countdown -> GO")
	check_eq(h.count_events(Mission.Ev.GO), 1, "GO event")
	check_eq(h.dir.run.members.size(), 2, "team of two")
	var def := h.dir.run.def
	var plan := Bot.checkpoint_plan(RALLY)
	var rally := h.dir.run as MissionCheckpointRally
	var pairs_ok := true
	var last_next := 0
	for _i in 4000:
		if h.phase() != Mission.Phase.RUNNING:
			break
		_rally_targets(h, plan)
		h.step()
		if h.dir.run != null and rally.team_next != last_next:
			# A paired checkpoint may only advance with both cars inside 25 m of it.
			var idx := rally.team_next - 1
			if def.checkpoints[idx].paired:
				for b: Variant in h.bots.values():
					var p: Vector3 = b.position()
					var c := def.checkpoints[idx].pos
					if Vector2(p.x - c.x, p.z - c.z).length() > def.paired_radius:
						pairs_ok = false
			last_next = rally.team_next
	check(pairs_ok, "paired checkpoints only counted with both players inside")
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 200), "results produced")
	check_eq(int(h.results.get("outcome", 0)), Mission.Outcome.SUCCESS, "rally completed")
	check_eq(h.count_events(Mission.Ev.PAIRED), 3, "three paired checkpoints")
	check_eq(h.count_events(Mission.Ev.CHECKPOINT), 6, "six normal checkpoints")
	check_eq(h.jobs.size(), 2, "a reward for each player")
	var rows: Array = h.results.get("rows", [])
	for row: Dictionary in rows:
		check_eq(int(row["status"]), Mission.Status.OK, "%s finished" % row["nickname"])
		var q := float(row["quality"])
		check(q >= 0.6 and q <= 1.2, "quality %.2f in range" % q)
		var expected := float(def.base_credits) * 1.25 * q * 1.15 # base * difficulty 2 * quality * party of two
		check_near(float(row["credits"]), expected, expected * 0.01 + 1.0, "credits follow GDD §8.3")
		check(int(row["xp"]) > 0, "xp granted")
		var scores: Array = row["scores"]
		check_near(float(scores[0]), 1.0, 0.001, "under the gold time")
		check_near(float(scores[1]), 1.0, 0.001, "no respawns")
		check_near(float(scores[3]), 1.0, 0.001, "never left the road")
	for job: Dictionary in h.jobs:
		check(bool(job["completed"]), "job marks completion")
		check(int(job["coop_rep"]) > 0 and int(job["coop_rep"]) == int(job["rep"]), "Cooperation reputation for a party")
		check(float(job["km"]) > 0.8, "distance counted (%.2f km)" % float(job["km"]))
	# Results stay until both dismiss, then the zone needs to be left before a new run.
	h.dir.on_command(h.slot_of(10), NetProtocol.MissionCmd.DISMISS, int(h.results["run_id"]))
	h.dir.on_command(h.slot_of(11), NetProtocol.MissionCmd.DISMISS, int(h.results["run_id"]))
	h.step()
	check_eq(h.phase(), Mission.Phase.IDLE, "both dismissed -> cleanup -> idle")


func test_paired_checkpoint_waits_for_partner() -> void:
	var h := _h(RALLY)
	check(_to_running(h, RALLY), "running")
	var plan := Bot.checkpoint_plan(RALLY)
	var rally := h.dir.run as MissionCheckpointRally
	# A drives to the first paired checkpoint; B stays at the start.
	var a: Variant = h.bots[10]
	var b: Variant = h.bots[11]
	b.target_d = b.d
	a.target_d = float(plan[2]["d"])
	h.run_until(func() -> bool: return rally.team_next == 2 and a.d >= a.target_d, 1000)
	check_eq(rally.team_next, 2, "A took the two normal checkpoints alone")
	for _i in 100: # 5 s alone at the paired point
		h.step()
	check_eq(rally.team_next, 2, "a paired checkpoint does not count for one player")
	check(not rally.paused, "not paused: both are connected")
	b.target_d = float(plan[2]["d"])
	check(h.run_until(func() -> bool: return rally.team_next == 3, 600), "counted once B arrived")
	check(rally.elapsed_ms > 0, "clock runs")


func test_disconnect_pauses_then_reconnect_resumes_then_failed_team() -> void:
	var h := _h(RALLY)
	check(_to_running(h, RALLY), "running")
	for _i in 60:
		h.step()
	var run := h.dir.run
	h.room.peer_lost(11, h.now)
	h.step()
	check(run.paused, "partner lost -> paused (GDD §8.1)")
	var frozen := run.elapsed_ms
	for _i in 200: # 10 s
		h.step()
	check_eq(run.elapsed_ms, frozen, "mission clock frozen while waiting")
	check_eq(run.phase, Mission.Phase.RUNNING, "still running within 60 s")
	# Bob comes back with the same identity (new connection).
	h.room.join("dev:b", 12, "Bob", "pico_city", Color.BLUE, 176.0, h.now)
	h.bots[12] = h.bots[11]
	h.bots.erase(11)
	h.bots[12].teleport_pending = true
	h.step()
	check(not run.paused, "reconnect resumes the run (GDD §16.10)")
	check(run.member_by_slot(h.slot_of(12)) != null, "Bob is still in the team")
	h.room.peer_lost(12, h.now)
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 1400), "results after the wait")
	check_eq(int(h.results["outcome"]), Mission.Outcome.FAIL_TEAM, "FAILED_TEAM after 60 s")
	var rows: Array = h.results["rows"]
	var ann: Dictionary = rows[0] if String(rows[0]["nickname"]) == "Ann" else rows[1]
	check_eq(int(ann["credits"]), 0, "no credits for a failed run")
	check(int(ann["xp"]) >= 0 and int(ann["xp"]) <= roundi(120 * Rewards.FAIL_XP_SHARE), "partial XP only")


func test_quit_fails_the_coop_run() -> void:
	var h := _h(RALLY)
	check(_to_running(h, RALLY), "running")
	h.dir.on_command(h.slot_of(11), NetProtocol.MissionCmd.QUIT, h.dir.run.run_id)
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 300), "results")
	check_eq(int(h.results["outcome"]), Mission.Outcome.FAIL_TEAM, "rally needs two players")
	var statuses := []
	for row: Dictionary in h.results["rows"]:
		statuses.append(int(row["status"]))
	check(statuses.has(Mission.Status.QUIT), "the leaver is marked QUIT")


# --- sprint ----------------------------------------------------------------------

func test_sprint_solo_and_anti_farm_retry() -> void:
	var h := _h(SPRINT)
	h.room.leave(11) # Ann alone
	var start_d := float(Bot.mission_json(SPRINT)["start"]["d"])
	var a: Variant = h.add_bot(10, 20.0, 32.0)
	a.target_d = start_d
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000), "solo sprint starts")
	a.target_d = INF
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 4000), "results")
	check_eq(int(h.results["outcome"]), Mission.Outcome.SUCCESS, "sprint finished")
	var row: Dictionary = h.results["rows"][0]
	var time_s := float(row["time_ms"]) / 1000.0
	check(time_s > 30.0 and time_s < 45.0, "time %.1f s matches ~1.2 km at 32 m/s" % time_s)
	check_near(float(row["scores"][2]), Rewards.SOLO_TEAMWORK, 0.01, "solo teamwork score")
	check_near(float(row["credits"]), float(MissionRegistry.get_def(SPRINT).base_credits) * float(row["quality"]), 3.0,
		"solo, difficulty 1: base x quality")
	# Retry vote: Ann alone votes -> straight back to the countdown on the grid.
	a.target_d = a.d
	h.dir.on_command(h.slot_of(10), NetProtocol.MissionCmd.RETRY, int(h.results["run_id"]))
	h.step()
	check_eq(h.phase(), Mission.Phase.COUNTDOWN, "retry -> countdown")
	check(h.dir.run.run_id > int(h.results["run_id"]), "new run id")


func test_lobby_needs_everyone_stopped_and_zone_rearms() -> void:
	var h := _h(SPRINT)
	var start_d := float(Bot.mission_json(SPRINT)["start"]["d"])
	var a: Variant = h.add_bot(10, 20.0, 30.0)
	var b: Variant = h.add_bot(11, 34.0, 30.0)
	a.target_d = start_d
	b.target_d = 200.0 # Bob is not coming
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.LOBBY and a.d >= start_d, 1000), "Ann waits in the zone")
	for _i in 100:
		h.step()
	check_eq(h.phase(), Mission.Phase.LOBBY, "no countdown while a room player is elsewhere")
	var st := h.dir.state()
	check_eq(int(st["players"].size()), 1, "state lists who is in the zone")
	b.target_d = start_d + 6.0
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.COUNTDOWN, 400), "everyone stopped in the zone -> countdown")
	# Abort: Ann quits during the countdown -> back to waiting.
	h.dir.on_command(h.slot_of(10), NetProtocol.MissionCmd.QUIT, h.dir.run.run_id)
	h.step()
	check_eq(h.phase(), Mission.Phase.LOBBY, "quit during countdown -> lobby again")
	# Drive away: the lobby closes; after a finished run zones need to be left first.
	a.target_d = start_d + 200.0
	b.target_d = start_d + 200.0
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.IDLE, 600), "nobody in the zone -> idle")


# --- cheating (GDD §8.4, M3 acceptance) -------------------------------------------

func test_teleport_to_finish_is_rejected() -> void:
	var h := _h(SPRINT)
	h.room.leave(11)
	var start_d := float(Bot.mission_json(SPRINT)["start"]["d"])
	var a: Variant = h.add_bot(10, 20.0, 30.0)
	a.target_d = start_d
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000), "running")
	var def := h.dir.run.def
	var finish := def.checkpoints[def.checkpoints.size() - 1]
	# 1) Respawn flag straight onto the finish line (it is on the road, but not near us).
	var st := NetCarState.new()
	st.position = finish.pos + Vector3.UP * 0.5
	st.flags = NetProtocol.Flag.TELEPORT
	st.seq = (a.seq + 1) & 0xFFFF
	a.seq = st.seq
	var res := h.send(10, st)
	check(not bool(res["accepted"]), "teleport onto the finish rejected")
	check(res.get("correction") != null, "player sent back to the last valid position")
	h.step()
	check_eq(h.dir.run.members[0].next_cp, 0, "no checkpoint credited")
	# 2) Speed hack in 45 m steps (below the old 50 m jump limit).
	h.now += 2100 # the correction grace is over
	var p: Vector3 = a.position()
	var accepted := 0
	for i in 20:
		h.now += STEP_MS
		var hack := NetCarState.new()
		p += Vector3(-45.0, 0.0, 0.0)
		hack.position = p
		hack.speed_kmh = 120.0
		hack.seq = (a.seq + 1 + i) & 0xFFFF
		if bool(h.send(10, hack).get("accepted", false)):
			accepted += 1
	# The budget lets one lag burst through (50 m + refill), never a steady 900 m/s.
	check(accepted <= 2, "steady 45 m per tick is caught by the movement budget (%d accepted)" % accepted)
	check_eq(h.dir.run.members[0].next_cp, 0, "still nothing credited")
	check(not h.dir.run.members[0].finished, "cheating finish never happens")


func test_checkpoint_faster_than_the_car_is_rejected() -> void:
	# Second line of defence: even if a position slipped through, the checkpoint needs
	# |Δpos| / (top speed x 1.15) seconds since the player's previous one.
	var h := _h(SPRINT)
	h.room.leave(11)
	var start_d := float(Bot.mission_json(SPRINT)["start"]["d"])
	var a: Variant = h.add_bot(10, 20.0, 30.0)
	a.target_d = start_d
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000), "running")
	var run := h.dir.run
	var cp := run.def.checkpoints[0]
	var st := NetCarState.new()
	st.position = cp.pos
	run.on_state(h.slot_of(10), cp.pos + Vector3(0, 0, 5), st, false) # 0.0 s after GO, 120 m away
	var m: Mission.Member = run.members[0]
	check(m.rejected and m.dropped, "checkpoint reached impossibly fast -> rejected")
	check_eq(m.next_cp, 0, "not credited")
	check(h.room.find_by_peer(10).violations >= 1, "counts as a violation")
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 300), "results")
	check_eq(int(h.results["rows"][0]["status"]), Mission.Status.REJECTED, "results say REJECTED")
	check_eq(int(h.results["rows"][0]["credits"]), 0, "no reward for a cheater")
	check(h.jobs.is_empty(), "nothing sent to the lobby")


func test_respawn_on_road_counts_against_care() -> void:
	var h := _h(SPRINT)
	h.room.leave(11)
	var start_d := float(Bot.mission_json(SPRINT)["start"]["d"])
	var a: Variant = h.add_bot(10, 20.0, 30.0)
	a.target_d = start_d
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000), "running")
	a.target_d = INF
	for _i in 40:
		h.step()
	a.teleport_pending = true # the player pressed "back on the road" (respawn in place)
	h.step()
	check_eq(h.dir.run.members[0].resets, 0, "a re-sync in place is not a respawn")
	# A real respawn: the car flew 20 m off the road, comes back to the nearest road point.
	var off := NetCarState.new()
	var road_p: Vector3 = a.position()
	var side: Vector3 = a.line.heading_at(a.d).cross(Vector3.UP).normalized()
	off.position = road_p + side * 20.0
	off.speed_kmh = 20.0
	off.seq = (a.seq + 1) & 0xFFFF
	a.seq = off.seq
	h.send(10, off)
	a.teleport_pending = true
	h.step()
	check_eq(h.dir.run.members[0].resets, 1, "respawn counted")
	check_near(Rewards.care_score(1), 0.85, 0.001, "care score -15 % per respawn")


# --- delivery and circuit (M4) -------------------------------------------------------

func _loop_def(type: String, extra: Dictionary) -> MissionDef:
	var cps := []
	for d in [210, 310, 410, 510, 610, 710, 769]:
		cps.append({"road": "loop", "d": d, "radius": 12})
	var raw := {
		"id": "unit_" + type, "type": type, "map": "test_track", "name_key": "X", "min_players": 1, "max_players": 4,
		"difficulty": 1, "time_limit_s": 200, "gold_time_s": 60, "start": {"road": "loop", "d": 110, "radius": 16},
		"checkpoints": cps, "rewards": {"base_credits": 300, "base_xp": 80, "base_rep": 20, "rep_type": "delivery"},
	}
	raw.merge(extra, true)
	var def := MissionDef.from_dict(raw, MissionRegistry.roads_for("test_track"))
	check(def.validate().is_empty(), "unit def valid: %s" % "; ".join(def.validate()))
	return def


func _solo(def: MissionDef, speed: float = 25.0) -> Harness:
	var h := Harness.new()
	var keep: Array[MissionDef] = [def]
	h.dir.use_defs(keep)
	h.room.leave(11)
	var a: Variant = h.add_bot(10, 20.0, speed)
	a.target_d = 110.0
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000), "%s running" % def.type)
	a.target_d = INF
	return h


func test_delivery_careful_driving_keeps_the_cargo() -> void:
	var h := _solo(_loop_def("delivery", {"cargo": "fragile"}))
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 3000), "results")
	check_eq(int(h.results["outcome"]), Mission.Outcome.SUCCESS, "delivered")
	var row: Dictionary = h.results["rows"][0]
	check_near(float(row["scores"][1]), 1.0, 0.01, "cargo intact -> care 1.0")


func test_delivery_crash_breaks_fragile_cargo() -> void:
	var h := _solo(_loop_def("delivery", {"cargo": "fragile"}), 28.0)
	var a: Variant = h.bots[10]
	for _i in 60:
		h.step()
	a.target_d = a.d # full stop within one state: a crash at ~100 km/h
	h.step()
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 400), "results")
	check_eq(int(h.results["outcome"]), Mission.Outcome.FAIL_TEAM, "broken cargo ends a solo delivery")
	check_eq(int(h.results["rows"][0]["status"]), Mission.Status.BROKEN, "status: cargo broken")
	check(h.count_events(Mission.Ev.CARGO_BROKEN) == 1, "event sent")


func test_big_cargo_suffers_above_100_kmh() -> void:
	var h := _solo(_loop_def("delivery", {"cargo": "big"}), 36.0) # 130 km/h
	for _i in 100:
		h.step()
	var m: Mission.Member = h.dir.run.members[0]
	check(float(m.extra["integrity"]) < 90.0, "integrity drops when speeding with a big load (%.0f)" % float(m.extra["integrity"]))
	var st := h.dir.run.state()
	check(int(st["players"][0]["cargo"]) < 90, "cargo integrity in the state for the HUD")


func test_circuit_laps_and_places() -> void:
	var def := _loop_def("circuit", {"laps": 2})
	check_eq(def.checkpoints.size(), 14, "two laps of seven checkpoints")
	var h := Harness.new()
	var keep: Array[MissionDef] = [def]
	h.dir.use_defs(keep)
	var a: Variant = h.add_bot(10, 20.0, 30.0)
	var b: Variant = h.add_bot(11, 34.0, 26.0)
	a.target_d = 106.0
	b.target_d = 114.0
	check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000), "circuit running")
	a.target_d = INF
	b.target_d = INF
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 4000), "results")
	check_eq(int(h.results["outcome"]), Mission.Outcome.SUCCESS, "both finished two laps")
	check_eq(h.count_events(Mission.Ev.LAP), 2, "one lap event each (the finish is not a lap event)")
	var places := {}
	for row: Dictionary in h.results["rows"]:
		places[String(row["nickname"])] = int(row["place"])
	check_eq(places, {"Ann": 1, "Bob": 2}, "the faster car wins")


func test_circuit_with_npc_racers_ranks_everyone() -> void:
	var line := MissionRegistry.roads_for("test_track").road("loop")
	var cps := []
	for k in range(1, 8):
		cps.append({"road": "loop", "d": snappedf(fposmod(110.0 + line.length * float(k) / 7.0, line.length), 0.1), "radius": 12})
	var def := _loop_def("circuit", {"laps": 2, "checkpoints": cps, "time_limit_s": 400,
		"params": {"npc_racers": 3, "road": "loop", "start_d": 110, "racer_top_kmh": 120}})
	var h := _solo(def, 32.0)
	var circuit := h.dir.run as MissionCircuit
	check_eq(circuit.racers.size(), 3, "three racers on the grid")
	var st := h.dir.state()
	check_eq((st["racers"] as Array).size(), 3, "racers in the mission state")
	var decoded := NetProtocol.decode(NetProtocol.mission_state(st))
	check_eq((decoded["racers"] as Array).size(), 3, "racers on the wire")
	h.run_until(func() -> bool: return circuit.elapsed_ms > 5000, 400)
	check(circuit.racers[0].d > 110.0, "racers drive (%.0f m)" % circuit.racers[0].d)
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 6000), "results")
	var rows: Array = h.results["rows"]
	check_eq(rows.size(), 4, "the player and three racers")
	var places := []
	for row: Dictionary in rows:
		places.append(int(row["place"]))
	places.sort()
	check_eq(places, [1, 2, 3, 4], "unique places")
	check_eq(int(rows[0]["place"]), 1, "rows sorted by place")
	for row: Dictionary in rows:
		if int(row["slot"]) == 255:
			check_eq(int(row["credits"]), 0, "racers get nothing")
	var r := NetProtocol.decode(NetProtocol.results(h.results))
	check_eq((r["rows"] as Array).size(), 4, "results with racers on the wire")


func test_secret_found_once_per_player() -> void:
	var h := Harness.new()
	var keep: Array[MissionDef] = []
	h.dir.use_defs(keep)
	h.dir.secrets = [{"id": "unit_secret", "pos": [100.0, 0.0], "reward": 300}]
	var road := MissionRegistry.roads_for("test_track").road("loop")
	var a: Variant = h.add_bot(10, 20.0, 25.0)
	a.target_d = 160.0 # passes x = 100 on the first straight
	h.run_until(func() -> bool: return a.d >= 160.0, 400)
	check_eq(h.jobs.size(), 1, "one reward job for the secret")
	check(String(h.jobs[0]["mission_id"]) == "secret_unit_secret" and int(h.jobs[0]["credits"]) == 300, "secret reward")
	check(not bool(h.jobs[0]["completed"]), "secrets do not count for anti-farm")
	check_eq(h.dir.secret_results.size(), 1, "result for the client")
	h.dir.secret_results.clear()
	a.target_d = 400.0
	h.run_until(func() -> bool: return a.d >= 400.0, 400)
	check_eq(h.jobs.size(), 1, "the same player does not get it twice in a session")
	check(road != null, "road")


# --- M6 modes ---------------------------------------------------------------------------

func test_offroad_challenge_does_not_punish_leaving_the_road() -> void:
	var def := _loop_def("offroad", {})
	var h := _solo(def)
	var a: Variant = h.bots[10]
	a.lateral = 9.0 # beside the road, still through the checkpoints (radius 12)
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 3000), "results")
	check_eq(int(h.results["outcome"]), Mission.Outcome.SUCCESS, "offroad challenge done")
	check_near(float(h.results["rows"][0]["scores"][3]), 1.0, 0.001, "route score stays 1.0 off the road")


## M9 Survival Drive: outrun the drones to the safe zone, or get caught.
func test_survival_escape_or_caught() -> void:
	for speed: float in [30.0, 9.0]:
		var def := _loop_def("survival", {"params": {"chaser_top": 24.0, "chaser_accel": 6.0, "head_start_ms": 3000,
			"release_every_ms": 2000, "spawn_back": 120.0, "chasers": 2}, "time_limit_s": 300})
		var h := _solo(def, speed)
		var run := h.dir.run as MissionSurvival
		check_eq(run.chasers.size(), 2, "two drones")
		h.run_until(func() -> bool: return run.elapsed_ms > 6000, 400)
		var st := NetProtocol.decode(NetProtocol.mission_state(h.dir.state()))
		check_eq((st["chasers"] as Array).size(), 2, "released drones on the wire")
		check(h.events.any(func(e: Dictionary) -> bool: return int(e["kind"]) == Mission.Ev.CHASE), "chase event")
		check(h.run_until(func() -> bool: return not h.results.is_empty(), 4000), "results at %.0f m/s" % speed)
		var want := Mission.Outcome.SUCCESS if speed > 20.0 else Mission.Outcome.FAIL_CAUGHT
		check_eq(int(h.results["outcome"]), want, "outcome at %.0f m/s" % speed)
		var caught := h.events.any(func(e: Dictionary) -> bool: return int(e["kind"]) == Mission.Ev.CAUGHT)
		check_eq(caught, speed < 20.0, "caught only when slow")


func test_convoy_close_succeeds_and_broken_convoy_fails() -> void:
	for spread: float in [5.0, 30.0]:
		var def := _loop_def("convoy", {"min_players": 2, "max_players": 2})
		var h := Harness.new()
		var keep: Array[MissionDef] = [def]
		h.dir.use_defs(keep)
		var a: Variant = h.add_bot(10, 20.0, 22.0)
		var b: Variant = h.add_bot(11, 34.0, 22.0)
		a.target_d = 106.0
		b.target_d = 114.0
		check(h.run_until(func() -> bool: return h.phase() == Mission.Phase.RUNNING, 2000), "convoy running")
		var lead: Variant = a if h.dir.run.members[0].grid == 0 and h.dir.run.members[0].identity == "dev:a" else b
		var follow: Variant = b if lead == a else a
		lead.target_d = INF
		follow.target_d = INF
		follow.speed = 22.0 if spread < 10.0 else 12.0 # the slow follower falls back
		for _i in 3000:
			if not h.results.is_empty():
				break
			if lead.d > 769.0:
				lead.target_d = 769.0
			if follow.d > 769.0:
				follow.target_d = 769.0
			h.step()
		check(not h.results.is_empty(), "results (spread %.0f)" % spread)
		var want := Mission.Outcome.SUCCESS if spread < 10.0 else Mission.Outcome.FAIL_TEAM
		check_eq(int(h.results.get("outcome", 0)), want, "convoy outcome with a %s follower" % ("close" if spread < 10.0 else "slow"))


func _rescue_run(speed_after_hook: float) -> Harness:
	var def := _loop_def("rescue", {"min_players": 1, "max_players": 2, "wreck": {"road": "loop", "d": 260},
		"checkpoints": [{"road": "loop", "d": 520, "radius": 12}]})
	var h := _solo(def, 15.0)
	var a: Variant = h.bots[10]
	a.target_d = 256.0 # stop right at the broken car
	check(h.run_until(func() -> bool: return h.count_events(Mission.Ev.TOW_ATTACHED) == 1, 1500), "rope hooked after stopping next to it")
	check((h.dir.run as MissionRescue).tower == "dev:a", "Ann is towing")
	a.speed = speed_after_hook
	a.target_d = 540.0
	return h


func test_rescue_gentle_tow_reaches_the_workshop() -> void:
	var h := _rescue_run(15.0) # 54 km/h
	var run := h.dir.run as MissionRescue
	for _i in 60:
		h.step()
	var a: Variant = h.bots[10]
	check(run.wreck.distance_to(a.position()) < 9.0, "the broken car follows on the rope")
	check(h.run_until(func() -> bool: return not h.results.is_empty(), 2000), "results")
	check_eq(int(h.results["outcome"]), Mission.Outcome.SUCCESS, "delivered to the workshop")
	check_eq(h.count_events(Mission.Ev.TOW_BROKEN), 0, "rope never broke")


func test_rescue_rope_breaks_when_too_fast() -> void:
	var h := _rescue_run(28.0) # 100 km/h
	var run := h.dir.run as MissionRescue
	check(h.run_until(func() -> bool: return h.count_events(Mission.Ev.TOW_BROKEN) == 1, 600), "rope breaks above 70 km/h")
	var left_at := run.wreck
	for _i in 40:
		h.step()
	check(run.wreck.distance_to(left_at) < 0.1, "the broken car stays where the rope broke")
	check_eq(run.tower, "", "nobody tows it now")
	var st := run.state()
	check(st["obj"] != Vector3.INF and int(st["obj_slot"]) == 255, "state: wreck position, no tower")


func test_region_start_zones_do_not_overlap() -> void:
	var defs := MissionRegistry.for_map("region")
	check(defs.size() >= 17, "zone A + B + C missions (%d)" % defs.size())
	var map: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/maps/region.json"))
	for i in defs.size():
		for j in range(i + 1, defs.size()):
			var dist := defs[i].start_pos.distance_to(defs[j].start_pos)
			check(dist > defs[i].start_radius + defs[j].start_radius + 10.0, "%s / %s starts %.0f m apart" % [defs[i].id, defs[j].id, dist])
		for pl: Dictionary in map.get("places", []):
			var p: Array = pl["pos"]
			var d := Vector2(defs[i].start_pos.x - float(p[0]), defs[i].start_pos.z - float(p[1])).length()
			check(d > defs[i].start_radius + float(pl["radius"]), "%s start clear of %s" % [defs[i].id, pl["id"]])
	var types := {}
	for d in defs:
		types[d.type] = true
	for t in MissionDef.TYPES:
		check(types.has(t), "the region has a %s mission" % t)
