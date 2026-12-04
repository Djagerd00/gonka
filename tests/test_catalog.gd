extends "res://tests/base_test.gd"
## The lobby sells cars at the prices of server/lobby/catalog.json; they must match the
## VehicleDefs the game drives (GDD §6.3) — a new car needs both.


func test_catalog_matches_vehicle_defs() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://server/lobby/catalog.json"))
	check(parsed is Dictionary, "catalog parses")
	var cars: Dictionary = (parsed as Dictionary).get("cars", {})
	var defs := VehicleRegistry.all()
	check_eq(cars.size(), defs.size(), "same number of cars")
	for def in defs:
		check(cars.has(def.id), "%s is in the catalog" % def.id)
		var c: Dictionary = cars.get(def.id, {})
		check_eq(int(c.get("price", -1)), def.price, "%s price" % def.id)
		check_eq(int(c.get("unlock_level", -1)), def.unlock_level, "%s unlock level" % def.id)


func test_gdd_table_numbers() -> void:
	# GDD §6.3 for the four zone A cars.
	var table := {
		"pico_city": [0, 1, 160.0, 9.0, 1100.0, "FWD"], "vela_sedan": [3500, 1, 185.0, 7.5, 1350.0, "FWD"],
		"kestrel_gt": [18000, 4, 225.0, 5.5, 1300.0, "RWD"], "taiga_r4": [30000, 7, 205.0, 4.8, 1250.0, "AWD"],
	}
	for id: String in table:
		var d := VehicleRegistry.get_def(id)
		var t: Array = table[id]
		check(d != null, "%s exists" % id)
		if d == null:
			continue
		check(d.price == int(t[0]) and d.unlock_level == int(t[1]), "%s price/level" % id)
		check(is_equal_approx(d.top_speed_kph, float(t[2])) and is_equal_approx(d.accel_0_100_s, float(t[3])), "%s speed/accel" % id)
		check(is_equal_approx(d.mass_kg, float(t[4])) and d.drive == String(t[5]), "%s mass/drive" % id)


func test_garage_stat_bars_differ() -> void:
	var seen := {}
	for def in VehicleRegistry.all():
		var v := GarageScreen.stat_values(def)
		check_eq(v.size(), 5, "five bars (GDD §6.2)")
		seen[str(v)] = true
	check_eq(seen.size(), VehicleRegistry.all().size(), "every car looks different on the bars")


func test_tuning_prices_match_the_lobby() -> void:
	var cat: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://server/lobby/catalog.json"))
	var local: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/tuning.json"))
	var lobby_t: Dictionary = cat.get("tuning", {})
	check_eq(JSON.stringify(lobby_t.get("parts")), JSON.stringify(local.get("parts")), "part prices (GDD §6.5: 800/600/700 x L^2)")
	check_eq(JSON.stringify(lobby_t.get("tyres")), JSON.stringify(local.get("tyres")), "tyre price and kinds")
	check_eq(int(lobby_t.get("rims", 0)), int(local.get("rims", -1)), "rim styles")
	check_eq(int(local["parts"]["engine"]["base"]), 800, "engine base price")
	check_eq((local.get("palette", []) as Array).size(), 16, "palette of 16 colours (GDD §6.6)")
	check_eq(CarMeshGen.RIMS.size(), int(local["rims"]), "every rim style has a mesh")
