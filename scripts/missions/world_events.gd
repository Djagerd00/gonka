class_name WorldEvents
extends RefCounted
## Random world events (GDD §9.3, P2, M9): every 3-5 minutes, when no mission is
## running, the server puts one event on a road 250-450 m from a random player: a
## "cache" (found cargo, lives 4 min) or a "dash" (a spontaneous sprint: reach the
## point before the short timer). The first player to reach it takes the reward;
## credits go through the lobby like a secret (no anti-farm, nonce per event).
## Simplification of the GDD list (rescue / delivery / stuck car): docs/CUTS.md.

enum Kind { CACHE = 1, DASH = 2 }

const RADIUS := 10.0
const CACHE_LIFE_MS := 240_000
const DASH_SPEED := 20.0 # m/s the dash timer assumes
const REWARD := {Kind.CACHE: 250, Kind.DASH: 300}

var roads: RoadIndex
var active := {} # {"id", "kind", "pos", "expires_ms", "credits"}
var next_at_ms := -1
## Outputs for NetServer: spawned / closed events (taker slot or 255), reward jobs.
var spawned: Array[Dictionary] = []
var closed: Array[Dictionary] = []
var reward_jobs: Array[Dictionary] = []
var min_gap_ms := 180_000
var max_gap_ms := 300_000
var _next_id := 1
var _rng := RandomNumberGenerator.new()


func _init(p_roads: RoadIndex, seed: int = 0) -> void:
	roads = p_roads
	_rng.seed = seed if seed != 0 else randi()


## players: [{"slot", "identity", "pos"}]; busy = a mission is running in the room.
func tick(now_ms: int, players: Array, busy: bool) -> void:
	if next_at_ms < 0:
		next_at_ms = now_ms + _rng.randi_range(min_gap_ms, max_gap_ms)
	if not active.is_empty():
		if now_ms >= int(active["expires_ms"]):
			closed.append({"id": active["id"], "slot": 255, "credits": 0})
			active = {}
			next_at_ms = now_ms + _rng.randi_range(min_gap_ms, max_gap_ms)
		return
	if busy or players.is_empty() or roads == null or now_ms < next_at_ms:
		return
	var who: Dictionary = players[_rng.randi_range(0, players.size() - 1)]
	var spot := _spot_near(who["pos"])
	if spot == Vector3.INF:
		next_at_ms = now_ms + 30_000
		return
	var kind := Kind.CACHE if _rng.randf() < 0.5 else Kind.DASH
	var dist := Vector2(spot.x - (who["pos"] as Vector3).x, spot.z - (who["pos"] as Vector3).z).length()
	var life := CACHE_LIFE_MS if kind == Kind.CACHE else roundi((15.0 + dist / DASH_SPEED) * 1000.0)
	active = {"id": _next_id, "kind": kind, "pos": spot, "expires_ms": now_ms + life, "credits": int(REWARD[kind])}
	_next_id += 1
	spawned.append(active.duplicate())


## A road point 250-450 m along the road nearest to p (either direction).
func _spot_near(p: Vector3) -> Vector3:
	var near := roads.nearest(p)
	var ri := int(near["road"])
	if ri < 0 or float(near["distance"]) > 60.0:
		return Vector3.INF
	var line: RoadIndex.RoadLine = roads.roads[ri]
	var d0 := line.curve.get_closest_offset(near["point"])
	for _try in 4:
		var d := d0 + _rng.randf_range(250.0, 450.0) * (1.0 if _rng.randf() < 0.5 else -1.0)
		if line.closed or (d > 20.0 and d < line.length - 20.0):
			return line.point_at(d)
	return Vector3.INF


func on_state(slot_id: int, identity: String, p: Vector3, now_ms: int) -> void:
	if active.is_empty() or now_ms >= int(active["expires_ms"]):
		return
	var pos: Vector3 = active["pos"]
	if Vector2(p.x - pos.x, p.z - pos.z).length() > RADIUS:
		return
	var credits := int(active["credits"])
	closed.append({"id": active["id"], "slot": slot_id, "credits": credits})
	reward_jobs.append({
		"nonce": "event:%d:%d:%s" % [_rng.seed % 100000, int(active["id"]), identity], "identity": identity,
		"profile_id": identity.substr(2) if identity.begins_with("p:") else "",
		"mission_id": "event_%s" % ("cache" if int(active["kind"]) == Kind.CACHE else "dash"), "credits": credits,
		"xp": roundi(credits * 0.2), "rep_type": "street", "rep": 0, "coop_rep": 0, "completed": false, "time_ms": 0,
		"km": 0.0, "party_id": "", "secret": true,
	})
	active = {}
	next_at_ms = now_ms + _rng.randi_range(min_gap_ms, max_gap_ms)
