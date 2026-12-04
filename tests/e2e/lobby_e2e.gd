extends SceneTree
## End-to-end check (CI job "net-e2e", tools/ci/net_e2e.sh): real lobby (FastAPI) +
## real dedicated server + two clients in this process. Covers GDD §13.1:
## profile -> create room -> join by code -> ENet JOIN with ticket -> /internal/verify,
## and M3: two bots drive the Checkpoint Rally in real time, the server computes the
## rewards and the lobby saves them (/internal/apply_reward). The script writes what
## the profiles must hold; after net_e2e.sh restarts the lobby and the game server,
## "--phase=verify" checks that the progress is still there (M3 acceptance).
##   godot --headless --path . -s res://tests/e2e/lobby_e2e.gd -- --lobby=http://127.0.0.1:8080

const Bot := preload("res://tests/support/route_bot.gd")
const EXPECT_PATH := "/tmp/rb_e2e_expected.json"
const RALLY := "coast_rally_01"

var _fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, msg: String) -> void:
	if cond:
		Log.info("e2e", "PASS " + msg)
	else:
		_fails += 1
		Log.error("e2e", "FAIL " + msg)


func _until(cond: Callable, timeout_ms: int = 8000) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if Time.get_ticks_msec() - t0 > timeout_ms:
			return false
		await process_frame
	return true


func _client(info: Dictionary, device: String) -> NetClient:
	var c := NetClient.new()
	root.add_child(c)
	c.connect_to(String(info["host"]), int(info["port"]), {
		"ticket": String(info["join_ticket"]), "identity": device, "nickname": "not-used",
		"car_id": "pico_city", "room_code": "", "color": Color.RED,
	})
	return c


func _run() -> void:
	await process_frame
	var lobby := "http://127.0.0.1:8080"
	var phase := "play"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--lobby="):
			lobby = a.substr(8)
		elif a.begins_with("--phase="):
			phase = a.substr(8)
	if phase == "verify":
		await _verify(lobby)
		return
	var pa := ProfileClient.new()
	var pb := ProfileClient.new()
	root.add_child(pa)
	root.add_child(pb)
	pa.set_base_url(lobby)
	pb.set_base_url(lobby)

	var ra: Dictionary = await pa.ensure_profile("e2e-device-aaaa", "Ann")
	var rb: Dictionary = await pb.ensure_profile("e2e-device-bbbb", "Bob")
	_check(bool(ra["ok"]) and bool(rb["ok"]), "two profiles created")
	var created: Dictionary = await pa.create_room("pico_city")
	_check(bool(created["ok"]), "room created")
	if not bool(created["ok"]):
		quit(1)
		return
	var room: Dictionary = created["data"]
	var code := String(room["code"])
	_check(code.length() == 6, "6-char code %s" % code)
	var joined: Dictionary = await pb.join_room(code.to_lower(), "pico_city")
	_check(bool(joined["ok"]), "joined by code (case-insensitive)")
	var wrong: Dictionary = await pb.join_room("ZZZZZZ", "pico_city")
	_check(not bool(wrong["ok"]) and int(wrong["status"]) == 404, "wrong code -> 404")

	var ca := _client(room, "e2e-device-aaaa")
	var cb := _client(joined["data"], "e2e-device-bbbb")
	_check(await _until(func() -> bool: return ca.is_in_room() and cb.is_in_room()), "both clients admitted by the server")
	_check(ca.room_code == code and cb.room_code == code, "server put both into room %s" % code)
	_check(await _until(func() -> bool: return ca.players.size() == 2), "roster has two players")
	var names := []
	for p in ca.players:
		names.append(String(p["nickname"]))
	names.sort()
	_check(names == ["Ann", "Bob"], "nicknames come from the lobby: %s" % str(names))

	var bad := NetClient.new()
	root.add_child(bad)
	bad.connect_to(String(room["host"]), int(room["port"]), {"ticket": "forged", "identity": "x", "room_code": code})
	_check(await _until(func() -> bool: return bad.status == NetClient.Status.FAILED), "forged ticket refused")
	_check(bad.last_fail == NetProtocol.Fail.BAD_TICKET, "reason BAD_TICKET (got %d)" % bad.last_fail)

	ca.send_start("test_track")
	_check(await _until(func() -> bool: return cb.room_state == NetProtocol.RoomState.DRIVING), "drive started")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 4000 and not (ca.remote.has(cb.slot) and cb.remote.has(ca.slot)):
		var s := NetCarState.new()
		s.position = Vector3(1, 0, 1)
		ca.send_state(s)
		cb.send_state(s.copy())
		await create_timer(0.05).timeout
	_check(ca.remote.has(cb.slot) and cb.remote.has(ca.slot), "players see each other's cars")

	await _drive_rally(ca, cb)
	var expected := {}
	for row: Dictionary in ca.results.get("rows", []):
		_check(bool(row["saved"]), "%s: reward saved by the lobby" % row["nickname"])
		_check(int(row["credits"]) > 0 and int(row["xp"]) > 0, "%s: +%d Cr +%d XP" % [row["nickname"], row["credits"], row["xp"]])
		expected[String(row["nickname"])] = {"credits": int(row["credits_total"]), "level": int(row["level"]),
			"xp": int(row["xp_now"])}
	var after: Dictionary = await pa.request_json(HTTPClient.METHOD_GET, "/v1/profile")
	var ann: Dictionary = expected.get("Ann", {})
	_check(bool(after["ok"]) and int(after["data"]["credits"]) == int(ann.get("credits", -1)) and int(ann.get("credits", 0)) > 0,
		"GET /v1/profile shows the new credits")
	var f := FileAccess.open(EXPECT_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(expected))
	f.close()

	ca.leave()
	cb.leave()
	Log.info("e2e", "%d failures" % _fails)
	quit(1 if _fails > 0 else 0)


## Two bots drive the rally in real time like players would: into the start zone, the
## server's start grid, normal and paired checkpoints.
func _drive_rally(ca: NetClient, cb: NetClient) -> void:
	var def := MissionRegistry.get_def(RALLY)
	var start_d := float(Bot.mission_json(RALLY)["start"]["d"])
	var plan := Bot.checkpoint_plan(RALLY)
	var line := MissionRegistry.roads_for("test_track").road("loop")
	var bots := {ca: Bot.new(line, 20.0, 0.0, 30.0), cb: Bot.new(line, 34.0, 0.0, 26.0)}
	bots[ca].target_d = start_d - 4.0
	bots[cb].target_d = start_d + 4.0
	for c: NetClient in bots:
		var bot: Variant = bots[c]
		bot.teleport_pending = false
		c.event_received.connect(func(ev: int, slot: int, st: NetCarState) -> void:
			if slot != c.slot or st == null or ev != NetProtocol.Event.MISSION_GRID:
				return
			var best := 0
			for i in def.grid.size():
				if def.grid[i].origin.distance_to(st.position) < def.grid[best].origin.distance_to(st.position):
					best = i
			bot.to_grid(start_d, best)
			bot.target_d = bot.d
		)
	var seen := {}
	var last := Time.get_ticks_msec()
	var t0 := last
	while ca.results.is_empty() and Time.get_ticks_msec() - t0 < 120000:
		await create_timer(0.05).timeout
		var now := Time.get_ticks_msec()
		var dt := float(now - last) / 1000.0
		last = now
		seen[ca.mission_phase()] = true
		if ca.mission_phase() == Mission.Phase.RUNNING:
			var next := int(ca.mission.get("team_next", 0))
			for c: NetClient in bots:
				var bot: Variant = bots[c]
				if next >= plan.size():
					bot.target_d = bot.d
				elif bool(plan[next]["paired"]):
					bot.target_d = float(plan[next]["d"])
				else:
					bot.target_d = INF
		for c: NetClient in bots:
			c.send_state(bots[c].step(dt))
	_check(seen.has(Mission.Phase.COUNTDOWN) and seen.has(Mission.Phase.RUNNING), "start zone -> countdown -> running")
	_check(await _until(func() -> bool: return not cb.results.is_empty()), "results for both")
	_check(int(ca.results.get("outcome", 0)) == Mission.Outcome.SUCCESS,
		"rally completed (outcome %d, %.1f s)" % [int(ca.results.get("outcome", 0)), float(ca.results.get("time_ms", 0)) / 1000.0])


## After the lobby and the game server were restarted: the progress is still there.
func _verify(lobby: String) -> void:
	var expected: Variant = JSON.parse_string(FileAccess.get_file_as_string(EXPECT_PATH))
	_check(expected is Dictionary and not (expected as Dictionary).is_empty(), "expected values from the first run")
	if expected is Dictionary:
		for pair in [["e2e-device-aaaa", "Ann"], ["e2e-device-bbbb", "Bob"]]:
			var pc := ProfileClient.new()
			root.add_child(pc)
			pc.set_base_url(lobby)
			var r: Dictionary = await pc.ensure_profile(String(pair[0]), String(pair[1]))
			var want: Dictionary = (expected as Dictionary).get(String(pair[1]), {})
			var got: Dictionary = r.get("data", {}).get("profile", {}) if bool(r["ok"]) else {}
			_check(int(got.get("credits", -1)) == int(want.get("credits", -2)) and int(got.get("level", 0)) == int(want.get("level", -1))
				and int(got.get("xp", -1)) == int(want.get("xp", -2)),
				"%s: progress survived the restart (%s)" % [pair[1], str(got.get("credits", "?"))])
	Log.info("e2e", "verify: %d failures" % _fails)
	quit(1 if _fails > 0 else 0)
