extends SceneTree
## End-to-end check (CI job "net-e2e", tools/ci/net_e2e.sh): real lobby (FastAPI) +
## real dedicated server + two clients in this process. Covers GDD §13.1:
## profile -> create room -> join by code -> ENet JOIN with ticket -> /internal/verify.
##   godot --headless --path . -s res://tests/e2e/lobby_e2e.gd -- --lobby=http://127.0.0.1:8080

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
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--lobby="):
			lobby = a.substr(8)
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

	ca.leave()
	cb.leave()
	Log.info("e2e", "%d failures" % _fails)
	quit(1 if _fails > 0 else 0)
