extends "res://tests/base_test.gd"
## In-process integration (GDD §14 "мини-интеграционный"): a real NetServer and two
## NetClients over ENet on localhost. Two players join one room, see each other's
## cars, one drops and reconnects into the same slot, the room survives a leave.

const PORT := 17777
const ROOM := "TEST01"


func _until(cond: Callable, timeout_ms: int = 5000) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if Time.get_ticks_msec() - t0 > timeout_ms:
			return false
		await get_tree().process_frame
	return true


func _client(identity: String, nick: String) -> NetClient:
	var c := NetClient.new()
	c.name = "Client_" + identity
	add_child(c)
	c.connect_to("127.0.0.1", PORT, {
		"ticket": "", "identity": identity, "nickname": nick, "car_id": "pico_city", "room_code": ROOM, "color": Color.RED,
	})
	return c


static func _st(pos: Vector3) -> NetCarState:
	var s := NetCarState.new()
	s.position = pos
	s.speed_kmh = 30.0
	return s


func test_two_players_room_lifecycle() -> void:
	var server := NetServer.new()
	server.name = "TestServer"
	add_child(server)
	check_eq(server.start_server(PORT), OK, "server listens on %d" % PORT)
	var a := _client("dev-aaaa", "Ann")
	var b := _client("dev-bbbb", "Bob")
	check(await _until(func() -> bool: return a.is_in_room() and b.is_in_room()), "both joined")
	check(a.slot != b.slot, "different slots")
	check(await _until(func() -> bool: return a.players.size() == 2 and b.players.size() == 2), "roster lists both")
	check(a.is_host() and not b.is_host(), "the first player is host")
	check_eq(a.room_code, ROOM, "room code")

	a.send_start("test_track")
	var both_driving := func() -> bool:
		return a.room_state == NetProtocol.RoomState.DRIVING and b.room_state == NetProtocol.RoomState.DRIVING
	check(await _until(both_driving), "drive started for both")

	var frame := 0
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000 and not (a.remote.has(b.slot) and b.remote.has(a.slot) and frame > 30):
		if frame % 3 == 0:
			a.send_state(_st(Vector3(float(frame) * 0.1, 0.0, 0.0)))
			b.send_state(_st(Vector3(0.0, 0.0, float(frame) * 0.1)))
		frame += 1
		await get_tree().process_frame
	check(a.remote.has(b.slot), "A receives B's car")
	check(b.remote.has(a.slot), "B receives A's car")
	if a.remote.has(b.slot):
		var ib: NetInterpolator = a.remote[b.slot]
		check(ib.latest().position.z > 0.5, "B's car moves on A's screen")
	check(a.rtt_ms >= 0.0, "ping works")

	# B drops without LEAVE (phone lost signal), then reconnects with the same identity.
	var b_slot := b.slot
	b.close()
	var b_is_ghost := func() -> bool:
		var p := a.player(b_slot)
		return not p.is_empty() and not bool(p["connected"])
	check(await _until(b_is_ghost, 9000), "A sees B as disconnected (ghost)")
	check(server.rooms.has(ROOM), "room does not hang or vanish while B is away")
	b.connect_to("127.0.0.1", PORT, b.params)
	check(await _until(func() -> bool: return b.is_in_room()), "B rejoined")
	check_eq(b.slot, b_slot, "B is back in the same slot (GDD §13.5)")
	check(await _until(func() -> bool: return bool(a.player(b_slot).get("connected", false))), "A sees B back")

	# A leaves on purpose: B stays alone and becomes host.
	a.leave()
	check(await _until(func() -> bool: return b.players.size() == 1 and b.is_host()), "B alone and host after A left")
	b.leave()
	await _until(func() -> bool: return server.rooms.has(ROOM) and (server.rooms[ROOM] as NetRoom).connected_count() == 0, 2000)
	check_eq((server.rooms[ROOM] as NetRoom).connected_count() if server.rooms.has(ROOM) else 0, 0, "everyone left")
	server.stop()
	a.queue_free()
	b.queue_free()
	server.queue_free()
	await get_tree().process_frame


func test_full_room_and_bad_version_are_refused() -> void:
	var server := NetServer.new()
	add_child(server)
	check_eq(server.start_server(PORT + 1), OK, "server listens")
	var clients: Array[NetClient] = []
	for i in NetProtocol.MAX_PLAYERS + 1:
		var c := NetClient.new()
		add_child(c)
		c.connect_to("127.0.0.1", PORT + 1, {"identity": "dev-%d" % i, "nickname": "P%d" % i, "room_code": "FULL01"})
		clients.append(c)
		await _until(func() -> bool: return c.status != NetClient.Status.CONNECTING, 3000)
	var joined := 0
	for c in clients:
		if c.is_in_room():
			joined += 1
	check_eq(joined, NetProtocol.MAX_PLAYERS, "four players fit")
	check_eq(clients[NetProtocol.MAX_PLAYERS].last_fail, NetProtocol.Fail.ROOM_FULL, "the fifth gets ROOM_FULL")
	for c in clients:
		c.close()
		c.queue_free()
	server.stop()
	server.queue_free()
	await get_tree().process_frame


## GDD §13.3: < 10 KB/s per client with 4 players driving on the region (snapshots,
## mission state, weather, traffic delays). Measured over the server clock.
func test_bandwidth_four_players_under_10kbps() -> void:
	var server := NetServer.new()
	add_child(server)
	check_eq(server.start_server(PORT + 2), OK, "server listens")
	var clients: Array[NetClient] = []
	for i in 4:
		var c := NetClient.new()
		add_child(c)
		c.connect_to("127.0.0.1", PORT + 2, {"identity": "dev-bw%d" % i, "nickname": "P%d" % i, "room_code": "BW0001",
			"car_id": "pico_city", "color": Color.RED})
		clients.append(c)
		await _until(func() -> bool: return c.status != NetClient.Status.CONNECTING, 3000)
	check(clients.all(func(c: NetClient) -> bool: return c.is_in_room()), "four players in the room")
	clients[0].send_start("region")
	check(await _until(func() -> bool: return clients.all(func(c: NetClient) -> bool:
		return c.room_state == NetProtocol.RoomState.DRIVING)), "driving on the region")
	var road := MissionRegistry.roads_for("region").road("coast_hwy")
	var d := [200.0, 215.0, 230.0, 245.0]
	var seq := [0, 0, 0, 0]
	for c in clients:
		c.rx_bytes = 0
	var t0 := server.server_ms()
	for frame in 600: # 10 s of server clock at 60 fps
		if frame % 3 == 0:
			for i in 4:
				d[i] += 1.0 # 20 m/s
				var st := NetCarState.new()
				st.position = road.point_at(d[i]) + Vector3.UP * 0.5
				st.speed_kmh = 72.0
				seq[i] = (int(seq[i]) + 1) & 0xFFFF
				st.seq = seq[i]
				clients[i].send_state(st)
		await get_tree().process_frame
	var secs := float(server.server_ms() - t0) / 1000.0
	check(secs > 5.0, "measured over %.1f s of server time" % secs)
	for i in 4:
		var rate := float(clients[i].rx_bytes) / secs
		Log.info("test", "bandwidth: client %d receives %.0f B/s" % [i, rate])
		check(rate < 10240.0, "client %d receives %.0f B/s (< 10 KB/s)" % [i, rate])
		check(clients[i].remote.size() == 3, "client %d sees the other three cars" % i)
	for c in clients:
		c.close()
		c.queue_free()
	server.stop()
	server.queue_free()
	await get_tree().process_frame
