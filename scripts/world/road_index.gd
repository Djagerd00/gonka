class_name RoadIndex
extends RefCounted
## Server-safe road lookups for one map (no meshes, no nodes): nearest point on any
## road centreline, "is this on the road", position/heading at a distance along a road.
## Used by the server to validate respawn teleports and count off-road time (GDD §8.4),
## and by MissionDef to place checkpoints from road distances. Samples come from the
## same RoadBuilder.make_curve / sample_curve the client uses to build the road mesh.

const CELL := 32.0

var map_id := ""
var roads: Array[RoadLine] = []
var _grid := {} # Vector2i -> Array of [road_index, sample_index]


class RoadLine:
	var id := ""
	var closed := false
	var half_width := 4.5
	var length := 0.0
	var curve: Curve3D
	var samples: Array[RoadBuilder.RoadSample] = []

	## Sample index nearest to distance `d` along the road (wraps on closed roads).
	func index_at(d: float) -> int:
		if samples.is_empty():
			return 0
		if closed:
			d = fposmod(d, length)
		var step := length / float(samples.size() if closed else samples.size() - 1)
		return clampi(roundi(d / step), 0, samples.size() - 1)

	func point_at(d: float) -> Vector3:
		if closed:
			d = fposmod(d, length)
		return curve.sample_baked(clampf(d, 0.0, length), true)

	## Unit horizontal driving direction at distance `d`.
	func heading_at(d: float) -> Vector3:
		var a := point_at(d - 1.0)
		var b := point_at(d + 1.0)
		var flat := Vector3(b.x - a.x, 0.0, b.z - a.z)
		return flat.normalized() if flat.length_squared() > 1e-6 else Vector3.FORWARD


## Loads data/maps/<map_id>.json. Returns null if the map is missing or has no roads.
static func for_map(p_map_id: String) -> RoadIndex:
	var path := "res://data/maps/%s.json" % p_map_id
	if not FileAccess.file_exists(path):
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return null
	var idx := from_map(parsed)
	idx.map_id = p_map_id
	return idx if not idx.roads.is_empty() else null


static func from_map(map: Dictionary) -> RoadIndex:
	var idx := RoadIndex.new()
	idx.map_id = String(map.get("id", ""))
	var specs: Array = map.get("roads", [])
	for spec: Dictionary in specs:
		var line := RoadLine.new()
		line.id = String(spec.get("id", "road"))
		line.closed = bool(spec.get("closed", false))
		line.half_width = float(spec.get("width", 9.0)) * 0.5
		line.curve = RoadBuilder.make_curve(spec.get("points", []), line.closed)
		line.length = line.curve.get_baked_length()
		line.samples = RoadBuilder.sample_curve(line.curve, line.closed)
		if line.samples.size() >= 2:
			idx.roads.append(line)
	idx._build_grid()
	return idx


func road(id: String) -> RoadLine:
	for r in roads:
		if r.id == id:
			return r
	return roads[0] if not roads.is_empty() else null


## {"distance": horizontal distance to the nearest centreline segment, "point": Vector3,
##  "road": int, "half_width": float}. Looks in the 3×3 grid cells around `p` first;
## far from every road it falls back to scanning all samples (rare: car lost in a field).
func nearest(p: Vector3) -> Dictionary:
	var best := {"distance": INF, "point": p, "road": -1, "half_width": 0.0}
	var c := _cell(p)
	var seen := {}
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := Vector2i(c.x + dx, c.y + dz)
			if not _grid.has(key):
				continue
			for entry: Array in _grid[key]:
				var uid := int(entry[0]) * 100000 + int(entry[1])
				if seen.has(uid):
					continue
				seen[uid] = true
				_try_segment(p, int(entry[0]), int(entry[1]), best)
	if float(best["distance"]) > CELL:
		for ri in roads.size():
			for si in roads[ri].samples.size():
				_try_segment(p, ri, si, best)
	return best


## Checks the centreline segment from sample `si` to the next one; updates `best` in place.
func _try_segment(p: Vector3, ri: int, si: int, best: Dictionary) -> void:
	var line := roads[ri]
	var ni := si + 1
	if ni >= line.samples.size():
		if not line.closed:
			return
		ni = 0
	var q := _closest_on_segment_xz(p, line.samples[si].pos, line.samples[ni].pos)
	var d := Vector2(q.x - p.x, q.z - p.z).length()
	if d < float(best["distance"]):
		best["distance"] = d
		best["point"] = q
		best["road"] = ri
		best["half_width"] = line.half_width


## True if `p` lies on a road surface (+ margin), horizontally and roughly vertically.
func is_on_road(p: Vector3, margin: float = 1.5, max_height: float = 4.0) -> bool:
	var n := nearest(p)
	if float(n["distance"]) > float(n["half_width"]) + margin:
		return false
	var q: Vector3 = n["point"]
	return absf(p.y - q.y) <= max_height


## Distance from `p` to the road edge (0 when on the road).
func off_road_distance(p: Vector3) -> float:
	var n := nearest(p)
	return maxf(0.0, float(n["distance"]) - float(n["half_width"]))


func _build_grid() -> void:
	_grid.clear()
	for ri in roads.size():
		var line := roads[ri]
		for si in line.samples.size():
			var a := line.samples[si].pos
			var ni := si + 1
			if ni >= line.samples.size():
				if not line.closed:
					_add(_cell(a), ri, si)
					continue
				ni = 0
			var b := line.samples[ni].pos
			# Register the segment in every cell its end points touch (segments are 2 m long).
			_add(_cell(a), ri, si)
			var cb := _cell(b)
			if cb != _cell(a):
				_add(cb, ri, si)


func _add(key: Vector2i, ri: int, si: int) -> void:
	if not _grid.has(key):
		_grid[key] = []
	(_grid[key] as Array).append([ri, si])


static func _cell(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.z / CELL))


static func _closest_on_segment_xz(p: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var len2 := ab.length_squared()
	if len2 < 1e-9:
		return a
	var t := clampf((Vector2(p.x - a.x, p.z - a.z)).dot(ab) / len2, 0.0, 1.0)
	return a.lerp(b, t)
