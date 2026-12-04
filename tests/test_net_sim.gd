extends "res://tests/base_test.gd"
## GDD §13.4 "tests/net_sim": 150 ms latency, 50 ms jitter, 5 % loss — the remote car
## must still move smoothly. Simulated time; the real quantisation path is used
## (states go through the wire format). Mirrors /tools/sim reasoning: ~98 % of frames
## interpolated, no freezes.

const RADIUS := 60.0
const SPEED := 60.0 / 3.6
const SERVER_OFFSET_MS := 5000.0


func _true_state(t_ms: float) -> NetCarState:
	var a := SPEED / RADIUS * t_ms / 1000.0
	var s := NetCarState.new()
	s.position = Vector3(RADIUS * cos(a), 1.0, RADIUS * sin(a))
	var tangent := Vector3(-sin(a), 0.0, cos(a))
	s.yaw = atan2(-tangent.x, -tangent.z)
	s.speed_kmh = SPEED * 3.6
	var w := NetWriter.new()
	s.write(w)
	return NetCarState.read(NetReader.new(w.bytes()))


func _true_pos(t_ms: float) -> Vector3:
	var a := SPEED / RADIUS * t_ms / 1000.0
	return Vector3(RADIUS * cos(a), 1.0, RADIUS * sin(a))


func _run(latency: float, jitter: float, loss: float, seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	# Server sends a snapshot every 50 ms; each packet gets latency + jitter, some are lost.
	var arrivals: Array[Vector2] = [] # (local arrival ms, server ms)
	for i in 600:
		var ts := float(i) * 50.0
		if rng.randf() < loss:
			continue
		arrivals.append(Vector2(ts - SERVER_OFFSET_MS + latency + rng.randf_range(0.0, jitter), ts))
	arrivals.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var clock := PlayoutClock.new()
	var interp := NetInterpolator.new()
	var next := 0
	var counts := {NetInterpolator.Mode.INTERPOLATE: 0, NetInterpolator.Mode.EXTRAPOLATE: 0, NetInterpolator.Mode.FROZEN: 0}
	var err_sum := 0.0
	var err_max := 0.0
	var jump_max := 0.0
	var frames := 0
	var prev := Vector3.INF
	var local := -SERVER_OFFSET_MS
	while local < 30000.0 - SERVER_OFFSET_MS:
		while next < arrivals.size() and arrivals[next].x <= local:
			var server_t := float(arrivals[next].y)
			clock.observe(server_t, arrivals[next].x)
			interp.push(server_t, _true_state(server_t))
			next += 1
		if clock.has_offset and local > 2000.0 - SERVER_OFFSET_MS:
			var rt := clock.render_time(local)
			var smp := interp.sample(rt)
			var mode: int = smp["mode"]
			counts[mode] = int(counts.get(mode, 0)) + 1
			var p: Vector3 = smp["position"]
			var e := p.distance_to(_true_pos(rt))
			err_sum += e
			err_max = maxf(err_max, e)
			if prev != Vector3.INF:
				jump_max = maxf(jump_max, p.distance_to(prev))
			prev = p
			frames += 1
			interp.trim(rt)
		local += 1000.0 / 60.0
	return {
		"interp": float(counts[NetInterpolator.Mode.INTERPOLATE]) / float(frames),
		"frozen": int(counts[NetInterpolator.Mode.FROZEN]),
		"mean_err": err_sum / float(frames),
		"max_err": err_max,
		"max_jump": jump_max,
	}


func test_bad_network_stays_smooth() -> void:
	for seed_value in [7, 11, 2026]:
		var r := _run(150.0, 50.0, 0.05, seed_value)
		Log.info("test", "net_sim seed %d: interp %.1f %%, frozen %d, mean err %.3f m, max err %.2f m, max jump %.2f m" % [
			seed_value, float(r["interp"]) * 100.0, int(r["frozen"]), float(r["mean_err"]), float(r["max_err"]), float(r["max_jump"])])
		check(float(r["interp"]) >= 0.9, "seed %d: interpolated share %.2f >= 0.9" % [seed_value, float(r["interp"])])
		check_eq(int(r["frozen"]), 0, "seed %d: no frozen frames" % seed_value)
		check(float(r["mean_err"]) < 0.15, "seed %d: mean error %.3f m" % [seed_value, float(r["mean_err"])])
		check(float(r["max_err"]) < 0.8, "seed %d: max error %.2f m" % [seed_value, float(r["max_err"])])
		# One frame of motion at 60 km/h is 0.28 m; allow a little for quantisation.
		check(float(r["max_jump"]) < 0.7, "seed %d: max frame jump %.2f m" % [seed_value, float(r["max_jump"])])


func test_perfect_network_is_exact() -> void:
	var r := _run(40.0, 0.0, 0.0, 1)
	check(float(r["interp"]) > 0.99, "always interpolating on a clean link")
	check(float(r["mean_err"]) < 0.08, "only quantisation error left")


func test_extrapolation_then_freeze() -> void:
	var interp := NetInterpolator.new()
	interp.push(0.0, _true_state(0.0))
	interp.push(50.0, _true_state(50.0))
	var s := interp.sample(50.0 + 200.0)
	check_eq(int(s["mode"]), NetInterpolator.Mode.EXTRAPOLATE, "extrapolates up to 250 ms")
	var p: Vector3 = s["position"]
	check(p.distance_to(_true_pos(250.0)) < 0.6, "extrapolated along the heading")
	s = interp.sample(50.0 + 400.0)
	check_eq(int(s["mode"]), NetInterpolator.Mode.FROZEN, "frozen after 250 ms")


func test_teleport_snaps() -> void:
	var interp := NetInterpolator.new()
	var a := _true_state(0.0)
	var b := _true_state(50.0)
	b.position = Vector3(500, 1, 500)
	b.flags = NetProtocol.Flag.TELEPORT
	interp.push(0.0, a)
	interp.push(50.0, b)
	var mid: Vector3 = interp.sample(25.0)["position"]
	check(mid.distance_to(a.position) < 0.01, "no sliding across the map on respawn")
