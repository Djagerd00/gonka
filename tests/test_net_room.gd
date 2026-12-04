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


func test_far_cars_only_in_every_fourth_snapshot() -> void:
	var r := _room()
	var a: NetRoom.Slot = r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)["slot"]
	var b: NetRoom.Slot = r.join("dev:b", 11, "Bob", "pico_city", Color.BLUE, 176.0, 0)["slot"]
	r.start(10, "test_track")
	a.last_state = _st(Vector3.ZERO, 0, 1)
	b.last_state = _st(Vector3(300, 0, 0), 0, 1)
	check_eq(r.snapshot_entries(a.id, false).size(), 1, "300 m: in every snapshot")
	b.last_state = _st(Vector3(450, 0, 0), 0, 1)
	check_eq(r.snapshot_entries(a.id, false).size(), 0, "450 m: skipped in a light snapshot")
	check_eq(r.snapshot_entries(a.id, true).size(), 1, "but present in the full one (minimap)")


func test_speed_and_teleport_checks() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.start(10, "test_track")
	check(r.roads != null, "the room knows the roads of its map")
	var road := r.roads.road("loop")
	var p0 := road.point_at(100.0) + Vector3.UP * 0.5
	r.on_state(10, _st(p0, 100, 1), 0)
	var fast := r.on_state(10, _st(p0 + Vector3(2, 0, 0), 176.0 * 1.31, 2), 50)
	check(not bool(fast["accepted"]) and fast["correction"] != null, "speed above max x1.3 corrected")
	# The client obeys the correction: TELEPORT back to the last valid position.
	var back := r.on_state(10, _st(p0 + Vector3.UP * 0.4, 0, 3, NetProtocol.Flag.TELEPORT), 150)
	check(bool(back["accepted"]) and not bool(back["reset"]), "teleport to the ordered position accepted")
	var jump := r.on_state(10, _st(p0 + Vector3(80, 0, 0), 100, 4), 200)
	check(not bool(jump["accepted"]), "80 m in 0.05 s rejected")
	var ignored := r.on_state(10, _st(p0 + Vector3(81, 0, 0), 100, 5), 250)
	check(not bool(ignored["accepted"]) and ignored.get("correction") == null,
		"states on the way back are ignored, not punished again")
	r.on_state(10, _st(p0, 0, 6, NetProtocol.Flag.TELEPORT), 300)
	var normal := r.on_state(10, _st(p0 + Vector3(1.5, 0, 0), 100, 7), 350)
	check(bool(normal["accepted"]), "normal driving accepted")
	check_eq(r.find_by_peer(10).violations, 2, "two violations counted")
	var res := {}
	for i in 5:
		res = r.on_state(10, _st(Vector3(5000, 0, 0), 100, 8 + i), 2500 + i * 2100)
	check(bool(res.get("kick", false)), "kicked after 5 violations")


func test_movement_budget_stops_steady_speed_hack() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.start(10, "test_track")
	var p := Vector3(0, 1, 0)
	r.on_state(10, _st(p, 0, 1), 0)
	var accepted := 0
	for i in 40:
		p.x += 40.0 # 800 m/s in 40 m steps: each step is below the 50 m jump limit
		if bool(r.on_state(10, _st(p, 100, 2 + i), 50 * (i + 1))["accepted"]):
			accepted += 1
	check(accepted <= 2, "only a burst passes (%d of 40)" % accepted)
	# Legit lag: 1 s without packets, then the car is 45 m further (45 m/s).
	var r2 := _room()
	r2.join("dev:b", 11, "Bob", "pico_city", Color.RED, 176.0, 0)
	r2.start(11, "test_track")
	var q := Vector3(0, 1, 0)
	var t := 0
	for i in 20:
		t += 50
		q.x += 2.25
		check(bool(r2.on_state(11, _st(q, 160, 1 + i), t)["accepted"]), "45 m/s driving accepted (%d)" % i)
	q.x += 45.0
	check(bool(r2.on_state(11, _st(q, 160, 30), t + 1000)["accepted"]), "1 s lag burst accepted")


func test_respawn_must_land_on_the_nearest_road() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.start(10, "test_track")
	var road := r.roads.road("loop")
	var on := road.point_at(200.0)
	var side := road.heading_at(200.0).cross(Vector3.UP).normalized()
	var off := on + side * 30.0 + Vector3.UP * 1.0 # 30 m off the road, in the grass
	r.on_state(10, _st(on + Vector3.UP * 0.5, 50, 1), 0)
	r.on_state(10, _st(off, 40, 2), 1000)
	var res := r.on_state(10, _st(on + Vector3.UP * 0.9, 0, 3, NetProtocol.Flag.TELEPORT), 1050)
	check(bool(res["accepted"]) and bool(res["reset"]), "respawn onto the nearest road accepted and counted")
	check_eq(r.find_by_peer(10).resets, 1, "reset counter")
	var far := road.point_at(500.0) + Vector3.UP * 0.9
	var cheat := r.on_state(10, _st(far, 0, 4, NetProtocol.Flag.TELEPORT), 1100)
	check(not bool(cheat["accepted"]), "\"respawn\" 300 m down the road rejected")
	var grass := r.on_state(10, _st(off + side * 10.0, 0, 5, NetProtocol.Flag.TELEPORT), 4000)
	check(not bool(grass["accepted"]), "teleport into the grass rejected")


func test_server_ordered_teleport_is_expected() -> void:
	var r := _room()
	r.join("dev:a", 10, "Ann", "pico_city", Color.RED, 176.0, 0)
	r.start(10, "test_track")
	var road := r.roads.road("loop")
	r.on_state(10, _st(road.point_at(20.0), 0, 1), 0)
	var grid := road.point_at(430.0) + Vector3.UP * 0.9
	var before := r.on_state(10, _st(grid, 0, 2, NetProtocol.Flag.TELEPORT), 50)
	check(not bool(before["accepted"]), "unexpected jump across the map rejected")
	r.issue_teleport(r.find_by_peer(10).id, grid)
	var after := r.on_state(10, _st(grid + Vector3.UP * 0.3, 0, 3, NetProtocol.Flag.TELEPORT), 2200)
	check(bool(after["accepted"]) and not bool(after["reset"]), "start-grid teleport accepted, not a respawn")
