extends "res://tests/base_test.gd"
## GDD §14 "Протокол": serialisation round trips, quantisation error <= 0.1 m,
## and robustness against truncated / garbage packets.


func _state(pos: Vector3, yaw: float) -> NetCarState:
	var s := NetCarState.new()
	s.position = pos
	s.yaw = yaw
	s.pitch = 0.12
	s.roll = -2.9
	s.speed_kmh = 187.3
	s.steer = -0.42
	s.flags = NetProtocol.Flag.THROTTLE | NetProtocol.Flag.NITRO | NetProtocol.Flag.REVERSE
	s.seq = 65535
	s.ts = 1234
	return s


func test_state_size_and_round_trip() -> void:
	var positions: Array[Vector3] = [
		Vector3.ZERO, Vector3(12.34, 5.67, -89.01), Vector3(-2999.95, -40.0, 1999.96),
		Vector3(127.99, 0.04, -128.0), Vector3(5000.0, 300.0, -3000.0),
	]
	var worst := 0.0
	for p in positions:
		var w := NetWriter.new()
		var s := _state(p, 2.5)
		s.write(w)
		var bytes := w.bytes()
		check_eq(bytes.size(), NetCarState.SIZE, "state is %d bytes" % NetCarState.SIZE)
		var r := NetReader.new(bytes)
		var back := NetCarState.read(r)
		check(r.ok and r.remaining() == 0, "read consumes exactly the state")
		worst = maxf(worst, back.position.distance_to(p))
		check(absf(wrapf(back.yaw - s.yaw, -PI, PI)) < 0.001, "yaw precise")
		check(absf(back.pitch - s.pitch) < 0.02, "pitch")
		check(absf(wrapf(back.roll - s.roll, -PI, PI)) < 0.03, "roll")
		check(absf(back.speed_kmh - s.speed_kmh) < 1.6, "speed within one step")
		check(absf(back.steer - s.steer) < 0.01, "steer")
		check_eq(back.flags, s.flags, "flags")
		check_eq(back.seq, 65535, "seq")
		check_eq(back.ts, 1234, "ts")
	check(worst <= 0.1, "GDD §14: position error %.3f m <= 0.1 m" % worst)


func test_transform_round_trip() -> void:
	var xf := Transform3D(Basis.from_euler(Vector3(0.1, -1.2, 0.3)), Vector3(40, 2, -70))
	var s := NetCarState.new()
	s.set_from_transform(xf)
	var w := NetWriter.new()
	s.write(w)
	var back := NetCarState.read(NetReader.new(w.bytes()))
	var fwd_a := -xf.basis.z
	var fwd_b := -back.basis().z
	check(fwd_a.dot(fwd_b) > 0.999, "orientation survives the wire")
	check(back.forward().dot(Vector3(fwd_a.x, 0, fwd_a.z).normalized()) > 0.999, "forward() matches yaw")


func test_messages_round_trip() -> void:
	var m := NetProtocol.decode(NetProtocol.join("tick", "dev-1", "Ann", "pico_city", "ABC234", Color(0.9, 0.4, 0.2)))
	check_eq(int(m["type"]), NetProtocol.Msg.JOIN, "join type")
	check_eq(String(m["nickname"]), "Ann", "join nickname")
	check_eq(String(m["room_code"]), "ABC234", "join code")
	check_eq(int(m["version"]), NetProtocol.VERSION, "join version")
	var c: Color = m["color"]
	check(c.is_equal_approx(Color(0.9, 0.4, 0.2)) or c.r8 == Color(0.9, 0.4, 0.2).r8, "join colour")

	m = NetProtocol.decode(NetProtocol.join_ok(2, "ABC234", 99999, NetProtocol.RoomState.DRIVING, true, _state(Vector3(1, 2, 3), 0.0)))
	check_eq(int(m["slot"]), 2, "join_ok slot")
	check(bool(m["resume"]) and m.has("last_state"), "join_ok resume state")

	var players := [
		{"slot": 0, "nickname": "Ann", "car_id": "pico_city", "color": Color.RED, "connected": true, "ready": false},
		{"slot": 1, "nickname": "Боб", "car_id": "pico_city", "color": Color.BLUE, "connected": false, "ready": true},
	]
	m = NetProtocol.decode(NetProtocol.roster(NetProtocol.RoomState.LOBBY, 0, players))
	var got: Array = m["players"]
	check_eq(got.size(), 2, "roster size")
	check_eq(String(got[1]["nickname"]), "Боб", "unicode nickname")
	check(not bool(got[1]["connected"]) and bool(got[1]["ready"]), "roster flags")

	var entries := [{"slot": 1, "ghost": true, "state": _state(Vector3(5, 0, 5), 1.0)}]
	m = NetProtocol.decode(NetProtocol.snapshot(123456, entries))
	check_eq(int(m["server_ms"]), 123456, "snapshot time")
	var e: Array = m["entries"]
	check(e.size() == 1 and bool(e[0]["ghost"]), "snapshot entry")

	m = NetProtocol.decode(NetProtocol.event(NetProtocol.Event.CORRECTION, 3, _state(Vector3.ZERO, 0.0)))
	check(int(m["event"]) == NetProtocol.Event.CORRECTION and m.has("state"), "event with state")
	m = NetProtocol.decode(NetProtocol.world(1000, 13.5, 2))
	check_near(float(m["world_time_h"]), 13.5, 0.02, "world time")
	check_eq(int(NetProtocol.decode(NetProtocol.join_fail(NetProtocol.Fail.ROOM_FULL))["reason"]), NetProtocol.Fail.ROOM_FULL, "fail")


func test_garbage_never_crashes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var valid := NetProtocol.state(_state(Vector3(1, 1, 1), 0.5))
	# Every truncation of a valid packet must be rejected cleanly.
	for n in valid.size():
		check(NetProtocol.decode(valid.slice(0, n)).is_empty(), "truncated packet (%d bytes) rejected" % n)
	var survived := 0
	for i in 500:
		var junk := PackedByteArray()
		junk.resize(rng.randi_range(0, 40))
		for j in junk.size():
			junk[j] = rng.randi_range(0, 255)
		NetProtocol.decode(junk) # must not crash; result may be {} or a parsed message
		survived += 1
	check_eq(survived, 500, "random packets decoded without crashing")


func test_sequence_wrap() -> void:
	check(NetCarState.seq_newer(1, 0), "1 > 0")
	check(NetCarState.seq_newer(0, 65535), "0 > 65535 after wrap")
	check(not NetCarState.seq_newer(65535, 0), "65535 < 0 after wrap")
	check(not NetCarState.seq_newer(7, 7), "equal is not newer")
