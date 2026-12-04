extends "res://tests/base_test.gd"
## The region of three zones (GDD §5, M6): roads connected, zones and gates, surfaces,
## weather cycle and day/night.


func _map() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://data/maps/region.json"))


func test_roads_are_connected() -> void:
	var map := _map()
	var idx := RoadIndex.from_map(map)
	var dead_ends: Array = map.get("dead_ends", [])
	check(idx.roads.size() >= 12, "region roads (%d)" % idx.roads.size())
	var total := 0.0
	for r in idx.roads:
		total += r.length
		if r.closed:
			continue
		for end_d in ([0.0] if dead_ends.has(r.id) else [0.0, r.length]):
			var p := r.point_at(end_d)
			var best := INF
			for o in idx.roads:
				if o == r:
					continue
				var n := RoadIndex.new()
				n.roads = [o]
				n._build_grid()
				best = minf(best, float(n.nearest(p)["distance"]))
			check(best < 8.0, "%s end at %.0f m joins another road (%.1f m)" % [r.id, end_d, best])
	check(total > 11000.0, "about 11-12 km of roads (%.0f m)" % total)


func test_zones_surfaces_and_gates() -> void:
	var map := _map()
	var surfaces := {}
	for r: Dictionary in map["roads"]:
		surfaces[String(r["surface"])] = true
	for s in ["asphalt", "gravel", "dirt", "snow", "ice"]:
		check(surfaces.has(s), "%s road in the region (GDD §5.2)" % s)
	var gates: Array = map.get("gates", [])
	check_eq(gates.size(), 2, "gates to zone B and C")
	var levels := {}
	for g: Dictionary in gates:
		levels[String(g["zone"])] = int(g["level"])
	check_eq(levels, {"forest": 3, "mountain": 8}, "GDD §10.1: Forest from 3, Mountain from 8")
	check(SurfaceGrip.factor("ice", "clear", "road") < SurfaceGrip.factor("snow", "clear", "road"), "ice is the slipperiest")
	check(SurfaceGrip.factor("snow", "snow", "offroad") > SurfaceGrip.factor("snow", "snow", "sport"), "off-road tyres win on snow")
	check(SurfaceGrip.factor("ice", "snow", "sport") >= 0.2, "grip never below 0.2 (GDD §5.3)")


func test_weather_cycle_is_deterministic_and_varied() -> void:
	var seen := {}
	for t in range(0, 6 * 3600, 60):
		var w := WeatherCycle.at(float(t), 1234)
		check_eq(w, WeatherCycle.at(float(t), 1234), "same seed, same weather")
		seen[w] = true
	check(seen.size() >= 4, "several weather states over 6 hours (%d)" % seen.size())
	var changes := 0
	var last := -1
	for t in range(0, 3600, 10):
		var w := WeatherCycle.at(float(t), 99)
		if w != last:
			changes += 1
			last = w
	check(changes >= 2 and changes <= 22, "changes every 3-6 minutes (%d in an hour)" % changes)
	check_eq(WeatherCycle.effective("rain", true), "snow", "rain falls as snow in the mountains")
	check_eq(WeatherCycle.effective("snow", false), "rain", "snow is rain below")
	check_near(WeatherCycle.hours(600.0), 22.0, 0.01, "half a day after 10 minutes (20 min = 24 h)")
	check_eq(WeatherController.night_amount(13.0), 0.0, "noon is day")
	check_eq(WeatherController.night_amount(2.0), 1.0, "2 am is night")
