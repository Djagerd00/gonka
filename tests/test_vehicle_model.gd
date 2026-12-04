extends "res://tests/base_test.gd"
## Pure (no physics engine) checks of the vehicle model, input ramp and grip table.


func test_every_vehicle_def_is_valid() -> void:
	var defs := VehicleRegistry.all()
	check(defs.size() >= 1, "at least one VehicleDef in resources/vehicles")
	for d in defs:
		var problems := d.validate()
		check(problems.is_empty(), "%s: %s" % [d.id, ", ".join(problems)])


func test_model_meets_table_numbers() -> void:
	for d in VehicleRegistry.all():
		var m := VehicleModel.create(d)
		var r := m.simulate_straight(60.0)
		check_rel(float(r["t100"]), d.accel_0_100_s, 0.02, "%s 0-100" % d.id)
		check_rel(float(r["v_max_kmh"]), d.top_speed_kph, 0.02, "%s top speed" % d.id)


func test_tuning_makes_car_faster() -> void:
	var d := VehicleRegistry.get_def("pico_city")
	check(d != null, "pico_city exists")
	if d == null:
		return
	var stock := VehicleModel.create(d).simulate_straight(60.0)
	var tuned := VehicleModel.create(d, {"engine": 5, "transmission": 5}).simulate_straight(60.0)
	check(float(tuned["v_max_kmh"]) > float(stock["v_max_kmh"]) * 1.05, "engine L5 raises top speed")
	check(float(tuned["t100"]) < float(stock["t100"]) * 0.9, "L5 shortens 0-100")


func test_steer_ramp_timing() -> void:
	# GDD §7.1: 0 -> 1 in 0.15 s.
	var s := 0.0
	var frames := 0
	while s < 0.999 and frames < 100:
		s = CarInput.ramp_steer(s, 1.0, PHYSICS_DT)
		frames += 1
	check(frames >= 8 and frames <= 10, "0->1 took %d frames (expected 9)" % frames)
	frames = 0
	while s > 0.001 and frames < 100:
		s = CarInput.ramp_steer(s, 0.0, PHYSICS_DT)
		frames += 1
	check(frames <= 7, "1->0 took %d frames (expected 6)" % frames)


func test_tilt_dead_zone() -> void:
	check_eq(CarInput.tilt_to_steer(2.0), 0.0, "inside 3 deg dead zone")
	check_near(CarInput.tilt_to_steer(25.0), 1.0, 0.001, "full at 25 deg")
	check(CarInput.tilt_to_steer(-10.0) < 0.0, "negative tilt steers left")
	check(CarInput.tilt_to_steer(10.0, true) < 0.0, "invert flips direction")


func test_steering_never_exceeds_lock() -> void:
	for v in [0.0, 5.0, 14.0, 30.0, 60.0]:
		var a := CarController.steer_max_rad(float(v), 2.4, 35.0, 1.15)
		check(a <= deg_to_rad(35.0) + 0.0001, "lock respected at %.0f m/s" % v)
		check(a > 0.0, "positive angle at %.0f m/s" % v)
	check(CarController.steer_max_rad(40.0, 2.4, 35.0, 1.15) < deg_to_rad(8.0), "small angle at high speed")


func test_surface_grip_table() -> void:
	check_near(SurfaceGrip.factor("asphalt", "clear", "road"), 1.0, 0.001, "dry asphalt, road tyres")
	check_near(SurfaceGrip.factor("grass", "clear", "road"), 0.55 * 0.75, 0.001, "grass, road tyres")
	check_near(SurfaceGrip.factor("asphalt", "rain", "road"), 0.82 * 0.9, 0.001, "wet asphalt, road tyres")
	# Rally tyres suit dirt: rain loss halved (0.65 -> 0.825), then x1.10.
	check_near(SurfaceGrip.factor("dirt", "rain", "rally"), (1.0 - 0.35 * 0.5) * 1.10, 0.001, "rally on wet dirt")
	check(SurfaceGrip.factor("ice", "snow", "sport") >= 0.2, "never below 0.2")


func test_quality_profiles() -> void:
	for p in QualityProfiles.NAMES:
		var d := QualityProfiles.get_profile(p)
		for key in ["fps", "shadows", "view_distance", "render_scale", "props_density"]:
			check(d.has(key), "%s has %s" % [p, key])
	check_eq(QualityProfiles.pick_from_benchmark(70.0), "high", "fast device")
	check_eq(QualityProfiles.pick_from_benchmark(40.0), "medium", "mid device")
	check_eq(QualityProfiles.pick_from_benchmark(20.0), "low", "slow device")
	check_eq(int(QualityProfiles.get_profile("low")["view_distance"]), 150, "GDD low = 150 m")
