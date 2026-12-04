extends "res://tests/base_test.gd"
## Integration tests with the real physics engine (GDD §6.4 + M1 acceptance):
## every car accelerates to its table numbers on flat asphalt, rests stably,
## brakes, reverses, and takes a 90-degree corner at 40-60 km/h without
## rolling over or spinning. Run with --fixed-fps 60 so time is simulated.

const START := Vector3(0.0, 0.75, 0.0)


## Infinite flat asphalt at y = 0 for vehicle tests.
func make_flat_ground(surface: String = "asphalt") -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "FlatGround"
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	body.set_meta("surface", surface)
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	body.add_child(cs)
	add_child(body)
	return body


func spawn_car(def: VehicleDef, xf: Transform3D) -> CarController:
	var car := CarFactory.create(def, {"input_source": CarInput.Source.SCRIPTED})
	add_child(car)
	car.global_transform = xf
	return car


static func forward_speed(car: CarController) -> float:
	return car.linear_velocity.dot(-car.global_transform.basis.z)


static func heading_deg(car: CarController) -> float:
	var f := -car.global_transform.basis.z
	return rad_to_deg(atan2(-f.x, -f.z))


func _fresh(def: VehicleDef) -> CarController:
	var ground := get_node_or_null("FlatGround")
	if ground == null:
		make_flat_ground()
	return spawn_car(def, Transform3D(Basis.IDENTITY, START))


func _remove(car: CarController) -> void:
	car.queue_free()
	await get_tree().physics_frame


func test_rests_stably() -> void:
	for def in VehicleRegistry.all():
		var car := _fresh(def)
		await wait_physics(180)
		var v := car.linear_velocity.length()
		check(v < 0.15, "%s should be still after 3 s, speed %.3f m/s" % [def.id, v])
		check(car.global_transform.basis.y.dot(Vector3.UP) > 0.995, "%s sits level" % def.id)
		check_eq(car.grounded_wheels, 4, "%s wheels on the ground" % def.id)
		var bottom := car.global_position.y + def.body_center.y - def.body_size.y * 0.5
		check(bottom > 0.05, "%s body clears the ground (%.2f m)" % [def.id, bottom])
		await _remove(car)


func test_acceleration_matches_table() -> void:
	# GDD §6.4: 0-100 within ±10 %, top speed within ±5 %.
	for def in VehicleRegistry.all():
		var car := _fresh(def)
		await wait_physics(60)
		car.input.target_throttle = 1.0
		var t := 0.0
		var t100 := -1.0
		var v_max := 0.0
		var last_check_v := 0.0
		var stable_for := 0.0
		while t < 70.0:
			await get_tree().physics_frame
			t += PHYSICS_DT
			var kmh := forward_speed(car) * 3.6
			v_max = maxf(v_max, kmh)
			if t100 < 0.0 and kmh >= 100.0:
				t100 = t
			stable_for += PHYSICS_DT
			if stable_for >= 3.0:
				if t > 25.0 and absf(kmh - last_check_v) < 0.3:
					break
				last_check_v = kmh
				stable_for = 0.0
		Log.info("test", "%s: 0-100 %.2f s (table %.1f), top %.1f km/h (table %.0f)" % [
			def.id, t100, def.accel_0_100_s, v_max, def.top_speed_kph])
		check(t100 > 0.0, "%s never reached 100 km/h" % def.id)
		if t100 > 0.0:
			check_rel(t100, def.accel_0_100_s, 0.10, "%s 0-100 s" % def.id)
		check_rel(v_max, def.top_speed_kph, 0.05, "%s top speed km/h" % def.id)
		await _remove(car)


func test_brakes_and_reverse() -> void:
	var def := VehicleRegistry.get_def("pico_city")
	var car := _fresh(def)
	await wait_physics(60)
	car.input.target_throttle = 1.0
	var guard := 0
	while forward_speed(car) * 3.6 < 100.0 and guard < 1200:
		await get_tree().physics_frame
		guard += 1
	car.input.target_throttle = 0.0
	car.input.target_brake = 1.0
	var p0 := car.global_position
	guard = 0
	while forward_speed(car) > 0.5 and guard < 600:
		await get_tree().physics_frame
		guard += 1
	var dist := car.global_position.distance_to(p0)
	Log.info("test", "%s: braking 100->0 in %.1f m" % [def.id, dist])
	check(dist < 70.0, "stopping distance from 100 km/h = %.1f m" % dist)
	check(dist > 25.0, "stopping distance suspiciously short: %.1f m" % dist)
	# Keep holding brake: the car reverses, capped at 25 km/h.
	await wait_physics(360)
	var v := forward_speed(car) * 3.6
	Log.info("test", "%s: reverse speed %.1f km/h" % [def.id, v])
	check(v < -10.0, "reversing, speed %.1f km/h" % v)
	check(v > -27.0, "reverse capped at 25 km/h, got %.1f" % v)
	await _remove(car)


func test_nitro_lasts_three_seconds() -> void:
	var def := VehicleRegistry.get_def("pico_city")
	var car := _fresh(def)
	await wait_physics(30)
	car.input.target_throttle = 1.0
	car.input.target_nitro = true
	var frames := 0
	while car.nitro > 0.0 and frames < 600:
		await get_tree().physics_frame
		frames += 1
	var secs := float(frames) * PHYSICS_DT
	Log.info("test", "%s: nitro lasted %.2f s" % [def.id, secs])
	check_near(secs, 3.0 * def.nitro_efficiency, 0.25, "nitro duration")
	await _remove(car)


func _corner(def: VehicleDef, kmh: float, steer: float) -> Dictionary:
	var car := _fresh(def)
	await wait_physics(30)
	var guard := 0
	while forward_speed(car) * 3.6 < kmh and guard < 1800:
		car.input.target_throttle = 1.0
		await get_tree().physics_frame
		guard += 1
	var h0 := heading_deg(car)
	var t := 0.0
	var t90 := -1.0
	var min_up := 1.0
	var max_slip := 0.0
	var turned := 0.0
	var prev_h := h0
	car.input.target_steer = steer
	while t < 5.0:
		var v := forward_speed(car) * 3.6
		car.input.target_throttle = clampf((kmh - v) * 0.3, 0.0, 1.0)
		car.input.target_brake = 1.0 if v > kmh + 6.0 else 0.0
		await get_tree().physics_frame
		t += PHYSICS_DT
		var h := heading_deg(car)
		turned += absf(wrapf(h - prev_h, -180.0, 180.0))
		prev_h = h
		min_up = minf(min_up, car.global_transform.basis.y.dot(Vector3.UP))
		max_slip = maxf(max_slip, absf(car.body_slip_deg))
		if t90 < 0.0 and turned >= 90.0:
			t90 = t
			break
	var result := {"t90": t90, "min_up": min_up, "max_slip": max_slip, "end_kmh": forward_speed(car) * 3.6}
	await _remove(car)
	return result


func test_ninety_degree_corner_40_60_kmh() -> void:
	# M1 acceptance: a 90-degree turn at 40-60 km/h without handbrake, no rollover.
	var def := VehicleRegistry.get_def("pico_city")
	for kmh in [40.0, 50.0, 60.0]:
		for steer in [1.0, -1.0]:
			var r: Dictionary = await _corner(def, float(kmh), float(steer))
			var tag := "%s %.0f km/h steer %+.0f" % [def.id, kmh, steer]
			Log.info("test", "%s: 90 deg in %.2f s, min up %.3f, max slip %.1f deg, exit %.0f km/h" % [
				tag, float(r["t90"]), float(r["min_up"]), float(r["max_slip"]), float(r["end_kmh"])])
			check(float(r["t90"]) > 0.0 and float(r["t90"]) < 3.5, "%s: 90 deg took %.2f s" % [tag, float(r["t90"])])
			check(float(r["min_up"]) > 0.85, "%s: body tilted too far (up.y %.2f)" % [tag, float(r["min_up"])])
			check(float(r["max_slip"]) < 25.0, "%s: spun (slip %.1f deg)" % [tag, float(r["max_slip"])])
			check(float(r["end_kmh"]) > float(kmh) * 0.6, "%s: scrubbed too much speed (%.0f)" % [tag, float(r["end_kmh"])])


## Time to 100 km/h and speed after 40 s for a car with the given tuning (M5 acceptance:
## the difference between tuning levels is measured by a test).
func _run_tuned(def: VehicleDef, tuning: Dictionary) -> Array:
	var ground := get_node_or_null("FlatGround")
	if ground == null:
		make_flat_ground()
	var car := CarFactory.create(def, {"input_source": CarInput.Source.SCRIPTED, "tuning": tuning})
	add_child(car)
	car.global_transform = Transform3D(Basis.IDENTITY, START)
	await wait_physics(60)
	car.input.target_throttle = 1.0
	var t := 0.0
	var t100 := -1.0
	var v_max := 0.0
	while t < 40.0:
		await get_tree().physics_frame
		t += PHYSICS_DT
		var kmh := forward_speed(car) * 3.6
		v_max = maxf(v_max, kmh)
		if t100 < 0.0 and kmh >= 100.0:
			t100 = t
	var stab := car.stability
	await _remove(car)
	return [t100, v_max, stab]


func test_tuning_levels_are_measurable() -> void:
	var def := VehicleRegistry.get_def("pico_city")
	var stock: Array = await _run_tuned(def, {})
	var eng3: Array = await _run_tuned(def, {"engine": 3, "transmission": 3})
	var eng5: Array = await _run_tuned(def, {"engine": 5, "transmission": 5, "suspension": 5})
	Log.info("test", "pico 0-100 / top: stock %.2f s %.1f, L3 %.2f s %.1f, L5 %.2f s %.1f km/h" % [
		stock[0], stock[1], eng3[0], eng3[1], eng5[0], eng5[1]])
	check(eng3[0] < stock[0] * 0.95, "level 3 accelerates faster than stock")
	check(eng5[0] < eng3[0] * 0.95, "level 5 faster than level 3")
	check(eng5[1] > stock[1] * 1.05, "engine 5 raises the top speed (~+10 %)")
	check(float(eng5[2]) > float(stock[2]) + 0.1, "suspension 5 raises stability")
	var slider_acc: Array = await _run_tuned(def, {"bias": 1.0})
	var slider_top: Array = await _run_tuned(def, {"bias": -1.0})
	check(slider_acc[0] < slider_top[0], "transmission slider: acceleration side is quicker to 100")
	check(slider_top[1] > slider_acc[1], "and the speed side has the higher top speed")
