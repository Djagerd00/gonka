extends "res://tests/base_test.gd"
## M3 acceptance over the real network (GDD §14 "мини-интеграционный"): a NetServer and
## two NetClient bots on localhost drive the Checkpoint Rally of the test track — start
## zone, countdown, start grid, paired points — and get the results with rewards computed
## by the server. Without a lobby the rewards are shown but marked "not saved".
## A third client tries to "finish" by teleporting and is sent back.

const Bot := preload("res://tests/support/route_bot.gd")
const PORT := 17779
const ROOM := "MISS01"
const RALLY := "coast_rally_01"


func _until(cond: Callable, timeout_ms: int = 5000) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if Time.get_ticks_msec() - t0 > timeout_ms:
			return false
		await get_tree().process_frame
	return true


func _client(identity: String, nick: String, room: String = ROOM) -> NetClient:
	var c := NetClient.new()
	c.name = "Client_" + identity
	add_child(c)
	c.connect_to("127.0.0.1", PORT, {
		"ticket": "", "identity": identity, "nickname": nick, "car_id": "pico_city", "room_code": room, "color": Color.RED,
	})
	return c


## Bot that obeys the server: start grid teleports and corrections.
func _attach(c: NetClient, bot: Variant, def: MissionDef, start_d: float) -> void:
	c.event_received.connect(func(ev: int, slot: int, st: NetCarState) -> void:
		if slot != c.slot or st == null:
			return
		if ev == NetProtocol.Event.MISSION_GRID:
			var best := 0
			for i in def.grid.size():
				if def.grid[i].origin.distance_to(st.position) < def.grid[best].origin.distance_to(st.position):
					best = i
			bot.to_grid(start_d, best)
			bot.target_d = bot.d
	)


func test_two_clients_drive_the_rally_over_enet() -> void:
	var server := NetServer.new()
	server.name = "MissionServer"
	add_child(server)
	check_eq(server.start_server(PORT), OK, "server listens")
	var a := _client("dev-rally-a", "Ann")
	var b := _client("dev-rally-b", "Bob")
	check(await _until(func() -> bool: return a.is_in_room() and b.is_in_room() and a.players.size() == 2), "both joined")
	a.send_start("test_track")
	check(await _until(func() -> bool: return a.room_state == NetProtocol.RoomState.DRIVING and b.room_state == NetProtocol.RoomState.DRIVING),
		"driving")
	check(await _until(func() -> bool: return not a.mission.is_empty()), "mission state arrives on start")
	check_eq(a.mission_phase(), Mission.Phase.IDLE, "nothing runs yet")

	var def := MissionRegistry.get_def(RALLY)
	var start_d := float(Bot.mission_json(RALLY)["start"]["d"])
	var plan := Bot.checkpoint_plan(RALLY)
	var line := MissionRegistry.roads_for("test_track").road("loop")
	var ba: Variant = Bot.new(line, 20.0, 0.0, 30.0)
	var bb: Variant = Bot.new(line, 34.0, 0.0, 26.0)
	ba.target_d = start_d - 4.0
	bb.target_d = start_d + 4.0
	_attach(a, ba, def, start_d)
	_attach(b, bb, def, start_d)
	var got_go := [false]
	a.mission_event.connect(func(kind: int, _s: int, _c: int, _m: int) -> void:
		if kind == Mission.Ev.GO:
			got_go[0] = true
	)
	var phases := {}
	var frame := 0
	while frame < 60 * 150 and a.results.is_empty():
		phases[a.mission_phase()] = true
		if a.mission_phase() == Mission.Phase.RUNNING:
			var next := int(a.mission.get("team_next", 0))
			for bot: Variant in [ba, bb]:
				if next >= plan.size():
					bot.target_d = bot.d
				elif bool(plan[next]["paired"]):
					bot.target_d = float(plan[next]["d"])
				else:
					bot.target_d = INF
		if frame % 3 == 0:
			a.send_state(ba.step(0.05))
			b.send_state(bb.step(0.05))
		frame += 1
		await get_tree().process_frame
	for ph in [Mission.Phase.LOBBY, Mission.Phase.COUNTDOWN, Mission.Phase.RUNNING]:
		check(phases.has(ph), "client saw phase %d" % ph)
	check(got_go[0], "GO event received")
	check(await _until(func() -> bool: return not b.results.is_empty()), "both receive results")
	check_eq(int(a.results.get("outcome", 0)), Mission.Outcome.SUCCESS, "rally completed over the network")
	var rows: Array = a.results.get("rows", [])
	check_eq(rows.size(), 2, "two rows")
	for row: Dictionary in rows:
		check_eq(int(row["status"]), Mission.Status.OK, "%s finished" % row["nickname"])
		check(int(row["credits"]) > 0 and int(row["xp"]) > 0, "%s rewarded by the server" % row["nickname"])
		check(not bool(row["saved"]), "no lobby -> not saved, and the client is told so")
		check_near(float(row["farm"]), 1.0, 0.001, "first run: no anti-farm cut")
	check_eq(a.mission_phase(), Mission.Phase.RESULTS, "results phase")
	check(a.in_mission_team(), "A is in the team")
	# Both want another go: straight back to the countdown (anti-farm: x0.5 next time).
	a.send_mission_cmd(NetProtocol.MissionCmd.RETRY)
	b.send_mission_cmd(NetProtocol.MissionCmd.RETRY)
	check(await _until(func() -> bool: return a.mission_phase() == Mission.Phase.COUNTDOWN), "retry -> countdown")
	a.send_mission_cmd(NetProtocol.MissionCmd.QUIT)
	check(await _until(func() -> bool: return a.mission_phase() == Mission.Phase.LOBBY), "quit during countdown -> lobby")
	a.close()
	b.close()
	server.stop()


func test_teleport_finish_is_corrected_over_enet() -> void:
	var server := NetServer.new()
	add_child(server)
	check_eq(server.start_server(PORT + 1), OK, "server listens")
	var c := NetClient.new()
	add_child(c)
	c.connect_to("127.0.0.1", PORT + 1, {
		"ticket": "", "identity": "dev-cheat", "nickname": "Eve", "car_id": "pico_city", "room_code": "CHEAT1", "color": Color.RED,
	})
	check(await _until(func() -> bool: return c.is_in_room()), "joined")
	c.send_start("test_track")
	check(await _until(func() -> bool: return c.room_state == NetProtocol.RoomState.DRIVING), "driving")
	var line := MissionRegistry.roads_for("test_track").road("loop")
	var bot: Variant = Bot.new(line, 20.0, 0.0, 30.0)
	for _i in 10:
		c.send_state(bot.step(0.05))
		for _k in 3:
			await get_tree().process_frame
	var corrections := [0]
	c.event_received.connect(func(ev: int, _s: int, _st: NetCarState) -> void:
		if ev == NetProtocol.Event.CORRECTION:
			corrections[0] += 1
	)
	var finish := MissionRegistry.get_def("coast_sprint_01").checkpoints[-1]
	var st: NetCarState = bot.state()
	st.position = finish.pos + Vector3.UP * 0.5
	st.flags |= NetProtocol.Flag.TELEPORT
	c.send_state(st)
	check(await _until(func() -> bool: return corrections[0] > 0), "teleport onto the finish -> correction")
	var room: NetRoom = server.rooms.get("CHEAT1")
	check(room != null and room.slots[0].last_state.position.distance_to(finish.pos) > 50.0, "server kept the valid position")
	c.close()
	server.stop()
