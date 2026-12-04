extends "res://tests/base_test.gd"
## NetRoom: slots, host, ghosts (120 s), empty-room close (60 s), reconnect into the
## same slot, and the GDD §8.4 sanity checks (speed x1.3, 50 m teleports, kick at 5).


func _room() -> NetRoom:
	return NetRoom.new("ABC234")


func _st(pos: Vector3, speed: float, seq: int, flags: int = 0) -> NetCarState:
	var s := NetCarState.new()
	s.position = pos
	s.speed_kmh = speed
	s.seq = seq
	s.flags = flags
	return s


func test_join_host_and_full_room() -> void:
	var r := _room()
	var a := r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	check(bool(a["ok"]) and not bool(a["resume"]), "first join")
	var sa: NetRoom.Slot = a["slot"]
	check_eq(r.host_slot, sa.id, "first player is host")
	for i in 3:
		check(bool(r.join("dev:%d" % i, 20 + i, "P%d" % i, "pico_city", Color.BLUE, 176.0, 0)["ok"]), "join %d" % i)
	var full := r.join("dev:late", 99, "Late", "pico_city", Color.BLUE, 176.0, 0)
	check(not bool(full["ok"]) and int(full["fail"]) == NetProtocol.Fail.ROOM_FULL, "fifth player refused")


func test_ghost_resume_and_replace() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	var b: NetRoom.Slot = r.join("dev:b", 11, "Bob", "pico_city", Color.BLUE, 176.0, 0)["slot"]
	r.peer_lost(11, 1000)
	check(not b.connected(), "lost peer becomes a ghost")
	check_eq(r.slots.size(), 2, "ghost keeps the slot")
	var back := r.join("dev:b", 12, "Bob", "pico_city", Color.BLUE, 176.0, 50000)
	check(bool(back["resume"]), "same identity resumes")
	check_eq((back["slot"] as NetRoom.Slot).id, b.id, "same slot id")
	# Duplicate connection (client reconnected before the server noticed): old peer replaced.
	var again := r.join("dev:b", 13, "Bob", "pico_city", Color.BLUE, 176.0, 60000)
	check_eq(int(again["replaced_peer"]), 12, "stale peer reported for disconnect")
	check_eq(r.find_by_peer(13).id, b.id, "new peer owns the slot")


func test_ghost_expires_after_120_s_and_host_moves() -> void:
	var r := _room()
	var a: NetRoom.Slot = r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)["slot"]
	r.join("dev:b", 11, "Bob", "pico_city", Color.BLUE, 176.0, 0)
	r.peer_lost(10, 1000)
	check(r.tick(1000 + NetProtocol.SLOT_KEEP_MS - 1).is_empty(), "kept for 120 s")
	var expired := r.tick(1000 + NetProtocol.SLOT_KEEP_MS + 1)
	check(expired.size() == 1 and expired[0] == a.id, "ghost removed after 120 s")
	check(r.host_slot != a.id and r.find_slot(r.host_slot) != null, "host moved to a remaining player")
	check(not r.closed, "room with a player stays open")


func test_empty_room_closes_after_60_s() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.peer_lost(10, 0)
	r.tick(1)
	r.tick(NetProtocol.EMPTY_ROOM_CLOSE_MS - 10)
	check(not r.closed, "not yet")
	r.tick(NetProtocol.EMPTY_ROOM_CLOSE_MS + 10)
	check(r.closed, "closed 60 s after the last player left (never hangs)")


func test_leave_frees_slot() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.join("dev:b", 11, "Bob", "pico_city", Color.BLUE, 176.0, 0)
	r.leave(10)
	check_eq(r.slots.size(), 1, "slot freed at once")
	check_eq(r.find_slot(r.host_slot).peer_id, 11, "host handed over")


func test_only_host_starts_and_states_need_driving() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.join("dev:b", 11, "Bob", "pico_city", Color.BLUE, 176.0, 0)
	check(not bool(r.on_state(10, _st(Vector3.ZERO, 0, 1), 0)["accepted"]), "no states in the lobby")
	check(not r.start(11, "test_track"), "guest cannot start")
	check(r.start(10, "test_track"), "host starts")
	check(bool(r.on_state(10, _st(Vector3.ZERO, 50, 1), 0)["accepted"]), "first state accepted")
	check(not bool(r.on_state(10, _st(Vector3(1, 0, 0), 50, 1), 50)["accepted"]), "duplicate seq ignored")
	var snap := r.snapshot_entries(1)
	check_eq(snap.size(), 1, "the other player's state is in the snapshot")


func test_speed_and_teleport_checks() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.start(10, "test_track")
	r.on_state(10, _st(Vector3.ZERO, 100, 1), 0)
	var fast := r.on_state(10, _st(Vector3(2, 0, 0), 176.0 * 1.31, 2), 50)
	check(not bool(fast["accepted"]) and fast["correction"] != null, "speed above max x1.3 corrected")
	var jump := r.on_state(10, _st(Vector3(80, 0, 0), 100, 3), 100)
	check(not bool(jump["accepted"]), "80 m in 0.1 s rejected")
	var respawn := r.on_state(10, _st(Vector3(300, 0, 0), 0, 4, NetProtocol.Flag.TELEPORT), 150)
	check(bool(respawn["accepted"]), "TELEPORT flag (respawn) accepted")
	var normal := r.on_state(10, _st(Vector3(302, 0, 0), 100, 5), 200)
	check(bool(normal["accepted"]), "normal driving accepted")
	var res := {}
	for i in 5:
		res = r.on_state(10, _st(Vector3(5000, 0, 0), 100, 6 + i), 250 + i * 50)
	check(bool(res.get("kick", false)), "kicked after 5 violations")
