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
	# GDD §6.3: all 12 cars.
	var table := {
		"pico_city": [0, 1, 160.0, 9.0, 1100.0, "FWD"], "vela_sedan": [3500, 1, 185.0, 7.5, 1350.0, "FWD"],
		"kestrel_gt": [18000, 4, 225.0, 5.5, 1300.0, "RWD"], "zephyr_rs": [24000, 6, 235.0, 5.0, 1250.0, "AWD"],
		"apex_v10": [90000, 12, 300.0, 3.2, 1500.0, "RWD"], "volta_x": [120000, 15, 310.0, 3.0, 1450.0, "AWD"],
		"taiga_r4": [30000, 7, 205.0, 4.8, 1250.0, "AWD"], "fjord_wrx": [38000, 9, 215.0, 4.6, 1280.0, "AWD"],
		"bison_4x4": [22000, 5, 175.0, 7.0, 2100.0, "AWD"], "ridge_raider": [32000, 8, 185.0, 6.5, 1900.0, "AWD"],
		"thunder_v8": [45000, 10, 255.0, 4.5, 1700.0, "RWD"], "brawler_ss": [55000, 13, 265.0, 4.2, 1750.0, "RWD"],
	}
	check_eq(VehicleRegistry.all().size(), 12, "12 cars (GDD §6.3)")
	check(is_equal_approx(VehicleRegistry.get_def("brawler_ss").nitro_efficiency, 1.2), "Brawler SS: nitro +20 %")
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
	check_eq(JSON.stringify(cat.get("rep_paints")), JSON.stringify(local.get("rep_paints")), "reputation paints")
	check_eq(JSON.stringify(cat.get("cosmetics")), JSON.stringify(local.get("cosmetics")), "cosmetic prices (M9)")
	check_eq(int(cat.get("repair_per_pct", 0)), GarageScreen.repair_cost(1), "repair price per percent")
	for slot: String in (local["cosmetics"] as Dictionary):
		check(CarCosmetics.SLOTS.has(slot), "cosmetic slot %s is built" % slot)
	check_eq((local["cosmetics"]["neon"] as Dictionary).keys(), CarCosmetics.NEON.keys(), "neon colours")
	for hex: String in (local["rep_paints"] as Dictionary).values():
		check(not (local["palette"] as Array).has(hex), "special paint %s is not in the free palette" % hex)


## GDD §10.4: at least 20 achievements; the lobby unlocks them from the same file.
func test_achievements_match_the_lobby() -> void:
	var a := FileAccess.get_file_as_string("res://data/achievements.json")
	check_eq(a, FileAccess.get_file_as_string("res://server/lobby/achievements.json"), "lobby copy is identical")
	var list: Array = (JSON.parse_string(a) as Dictionary)["achievements"]
	check(list.size() >= 20, "at least 20 achievements (%d)" % list.size())
	var ids := {}
	var en := Localization.read_csv("res://data/localization/en.csv")
	for e: Dictionary in list:
		var id := String(e["id"])
		check(not ids.has(id), "unique id %s" % id)
		ids[id] = true
		check(float(e["goal"]) > 0.0 and int(e["credits"]) > 0, "%s has a goal and a reward" % id)
		check(en.has("ACH_%s" % id.to_upper()) and en.has("ACH_%s_DESC" % id.to_upper()), "%s has a name and a description" % id)

