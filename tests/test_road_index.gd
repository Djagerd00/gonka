extends "res://tests/base_test.gd"
## RoadIndex: server-side road lookups used by the anti-cheat and the missions.


func test_nearest_and_on_road() -> void:
	var idx := RoadIndex.for_map("test_track")
	check(idx != null, "test track loads")
	var road := idx.road("loop")
	check_near(road.length, 659.0, 2.0, "loop length")
	for d in [0.0, 123.0, 333.3, 640.0, 659.0 + 50.0]:
		var p := road.point_at(d)
		check(idx.is_on_road(p), "centre at %.0f m is on the road" % d)
		check_near(float(idx.nearest(p)["distance"]), 0.0, 0.3, "distance ~0 at %.0f m" % d)
		var side := road.heading_at(d).cross(Vector3.UP).normalized()
		check(idx.is_on_road(p + side * 4.0), "lane edge is road")
		check(not idx.is_on_road(p + side * 12.0), "12 m to the side is not")
		check_near(idx.off_road_distance(p + side * 12.0), 12.0 - road.half_width, 0.6, "distance beyond the edge")
	check(not idx.is_on_road(road.point_at(50.0) + Vector3.UP * 20.0), "far above the road is not on it")


func test_far_points_fall_back_to_a_full_scan() -> void:
	var idx := RoadIndex.for_map("test_track")
	var n := idx.nearest(Vector3(1500, 0, 1500))
	check(float(n["distance"]) < INF and float(n["distance"]) > 1000.0, "far point still finds the road")
	check(RoadIndex.for_map("no_such_map") == null, "unknown map -> null")


func test_heading_follows_driving_direction() -> void:
	var road := RoadIndex.for_map("test_track").road("loop")
	var h := road.heading_at(30.0)
	check(h.dot(Vector3(1, 0, 0)) > 0.95, "first straight runs along +X")
	check_eq(road.index_at(659.0 * 2.0 + 10.0), road.index_at(10.0), "distances wrap on a closed road")
