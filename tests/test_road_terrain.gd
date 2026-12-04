extends "res://tests/base_test.gd"
## RoadBuilder / TerrainBuilder on the real M1 map.

const MAP := "res://data/maps/test_track.json"


func _map() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MAP))
	return parsed if parsed is Dictionary else {}


func test_test_track_road() -> void:
	var map := _map()
	var specs: Array = map.get("roads", [])
	check_eq(specs.size(), 1, "one road")
	var road := RoadBuilder.build(specs[0])
	check(road.closed, "loop is closed")
	check(road.length > 600.0 and road.length < 720.0, "loop length %.1f m (designed ~659)" % road.length)
	check(absf(float(road.samples.size()) - road.length / RoadBuilder.SAMPLE_STEP) < 2.0, "samples every ~2 m")
	var max_gap := 0.0
	for i in road.samples.size():
		var a := road.samples[i]
		var b := road.samples[(i + 1) % road.samples.size()]
		max_gap = maxf(max_gap, a.pos.distance_to(b.pos))
		check(absf(a.tangent.length() - 1.0) < 0.001 and absf(a.right.y) < 0.001, "unit tangent / flat right")
	check(max_gap < 2.6, "max sample gap %.2f m" % max_gap)
	var xf := road.transform_at(10, 1.0)
	check((-xf.basis.z).dot(road.samples[10].tangent) > 0.95, "spawn faces driving direction")
	check_eq(road.nearest_index(road.samples[42].pos + road.samples[42].right * 1.5), 42, "nearest sample")
	check(road.node.get_node_or_null("Collider") != null, "road has a collider")
	check_eq(String(road.node.get_meta("surface")), "asphalt", "road surface meta")
	add_child(road.node)
	road.node.queue_free()


func test_terrain_follows_road() -> void:
	var map := _map()
	var road := RoadBuilder.build((map["roads"] as Array)[0])
	var result := TerrainBuilder.build(map["terrain"], [road])
	var hf: TerrainBuilder.Heightfield = result["heightfield"]
	var chunks: Array = result["chunks"]
	check_eq(chunks.size(), 16, "512 m / 128 m = 4 x 4 chunks")
	var worst := -INF
	for i in range(0, road.samples.size(), 10):
		var s := road.samples[i]
		var under := hf.get_height(s.pos.x, s.pos.z)
		worst = maxf(worst, under - s.pos.y)
	check(worst < 0.0, "terrain stays below the road surface (worst %.2f m)" % worst)
	Log.info("test", "terrain vs road: worst %.2f m (negative = below the asphalt)" % worst)
	var node: Node3D = result["node"]
	add_child(node)
	add_child(road.node)
	node.queue_free()
	road.node.queue_free()
