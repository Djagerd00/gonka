class_name TrafficPlan
extends RefCounted
## Road traffic (GDD §9.1), deterministic: NPC i drives along its road lane at its own
## speed, so its position is a function of time. The server only adds a delay while a
## player blocks the lane (the NPC waits), and sends the delays; clients compute the
## same positions. Closed roads loop; open roads go to the end and come back on the
## other lane. Used by TrafficSim (server/offline) and TrafficView (client).

const PATH := "res://data/traffic.json"

static var _cache := {} # map id -> TrafficPlan (plans never change)

var npcs: Array[Npc] = []
var roads: RoadIndex
var cfg := {}


class Npc:
	var id := 0
	var kind := "car"
	var line: RoadIndex.RoadLine
	var start_d := 0.0
	var speed := 12.0 # m/s
	var lane := 1.0 # +1 right lane of the driving direction
	var length := 4.2
	var width := 1.8
	var height := 1.4
	var color := Color.WHITE


## Shared plan of a map (server rooms and the client use the same one).
static func for_map(map_id: String) -> TrafficPlan:
	if _cache.has(map_id):
		return _cache[map_id]
	var map := {}
	var path := "res://data/maps/%s.json" % map_id
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			map = parsed
	var plan := create(MissionRegistry.roads_for(map_id), map)
	_cache[map_id] = plan
	return plan


static func load_cfg() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return parsed if parsed is Dictionary else {}


static func create(p_roads: RoadIndex, map: Dictionary = {}) -> TrafficPlan:
	var plan := TrafficPlan.new()
	plan.roads = p_roads
	plan.cfg = load_cfg()
	if p_roads == null:
		return plan
	var rng := RandomNumberGenerator.new()
	rng.seed = int(plan.cfg.get("seed", 77))
	var per_km: Dictionary = plan.cfg.get("per_km", {})
	var skip: Array = plan.cfg.get("skip_roads", [])
	var kinds: Dictionary = plan.cfg.get("kinds", {})
	var limits := {}
	for r: Dictionary in map.get("roads", []):
		limits[String(r.get("id", ""))] = float(r.get("speed_limit", 0))
	var surfaces := {}
	for r: Dictionary in map.get("roads", []):
		surfaces[String(r.get("id", ""))] = String(r.get("surface", "asphalt"))
	var weights := 0.0
	for k: String in kinds:
		weights += float(kinds[k]["weight"])
	for line in p_roads.roads:
		if skip.has(line.id):
			continue
		var count := floori(line.length / 1000.0 * float(per_km.get(surfaces.get(line.id, "asphalt"), 2.0)))
		var limit := float(limits.get(line.id, 0.0))
		if limit <= 0.0:
			limit = float(plan.cfg.get("default_limit_kmh", 60))
		for k in count:
			var n := Npc.new()
			n.id = plan.npcs.size()
			var r := rng.randf() * weights
			for kind: String in kinds:
				r -= float(kinds[kind]["weight"])
				if r <= 0.0:
					n.kind = kind
					break
			var kd: Dictionary = kinds[n.kind]
			var sp: Array = kd["speed"]
			n.speed = limit / 3.6 * rng.randf_range(float(sp[0]), float(sp[1]))
			n.length = float(kd["length"])
			n.width = float(kd["width"])
			n.height = float(kd["height"])
			n.line = line
			n.start_d = (float(k) + rng.randf_range(0.0, 0.6)) / float(maxi(count, 1)) * line.length * (1.0 if line.closed else 2.0)
			n.lane = 1.0 if rng.randf() < 0.5 or not line.closed else -1.0
			n.color = Color.from_hsv(rng.randf(), rng.randf_range(0.2, 0.7), rng.randf_range(0.5, 0.95))
			plan.npcs.append(n)
	return plan


## Distance travelled along the lane "loop" at time t (s) with a delay (s).
func travelled(n: Npc, t: float, delay: float) -> float:
	return n.start_d + n.speed * maxf(0.0, t - delay)


## World transform of NPC n at time t (s) given its delay (s).
func transform_at(n: Npc, t: float, delay: float) -> Transform3D:
	var s := travelled(n, t, delay)
	var line := n.line
	var d := 0.0
	var dir := 1.0
	var lane := n.lane
	if line.closed:
		d = fposmod(s if n.lane > 0.0 else -s, line.length)
		dir = 1.0 if n.lane > 0.0 else -1.0
	else:
		var cyc := fposmod(s, line.length * 2.0)
		if cyc <= line.length:
			d = cyc
		else:
			d = line.length * 2.0 - cyc
			dir = -1.0
	var h := line.heading_at(d) * dir
	var right := h.cross(Vector3.UP).normalized()
	var p := line.point_at(d) + right * float(cfg.get("lane_offset", 2.3)) * absf(lane)
	return Transform3D(Basis.looking_at(h, Vector3.UP), p)
