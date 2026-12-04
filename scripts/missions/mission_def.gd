class_name MissionDef
extends RefCounted
## Mission definition (GDD §8.1, appendix A) loaded from data/missions/<id>.json.
## Shared by the server (rules) and the client (markers, HUD). Positions can be given
## directly ("pos": [x, y, z]) or as a distance along a road of the map
## ("road": "loop", "d": 210) — then they are resolved with the map's RoadIndex.

const TYPE_SPRINT := "sprint"
const TYPE_RALLY := "checkpoint_rally"
const TYPE_DELIVERY := "delivery"
const TYPE_CIRCUIT := "circuit"
const TYPE_OFFROAD := "offroad"
const TYPE_TIME_ATTACK := "time_attack"
const TYPE_CONVOY := "convoy"
const TYPE_RESCUE := "rescue"
const TYPE_SURVIVAL := "survival"
const TYPES: Array[String] = [TYPE_SPRINT, TYPE_RALLY, TYPE_DELIVERY, TYPE_CIRCUIT, TYPE_OFFROAD, TYPE_TIME_ATTACK,
	TYPE_CONVOY, TYPE_RESCUE, TYPE_SURVIVAL]
## Delivery cargo kinds (GDD §8.2): damage sensitivity, speed limit (km/h, 0 = none).
const CARGO := {
	"normal": {"sensitivity": 1.0, "max_kmh": 0.0},
	"urgent": {"sensitivity": 1.0, "max_kmh": 0.0},
	"fragile": {"sensitivity": 2.5, "max_kmh": 0.0},
	"big": {"sensitivity": 1.5, "max_kmh": 100.0},
}
const REP_TYPES: Array[String] = ["street", "rally", "offroad", "delivery", "cooperation"]
## Start grid: two columns, one car length + gap between rows (GDD §8.1 COUNTDOWN).
const GRID_ROW := 8.0
const GRID_SIDE := 2.2
const GRID_LIFT := 0.9

var id := ""
var type := ""
var map_id := ""
var zone := ""
var name_key := ""
var min_players := 1
var max_players := 4
var difficulty := 1
var time_limit_s := 120.0
var gold_time_s := 60.0
var start_pos := Vector3.ZERO
var start_heading := Vector3.FORWARD
var start_radius := 16.0
var checkpoints: Array[Checkpoint] = []
var paired_radius := 25.0
var paired_hold_s := 1.5
var base_credits := 0
var base_xp := 0
var base_rep := 0
var rep_type := "street"
var params := {}
## Circuit: laps of the checkpoint list (the list is repeated, the last one is the finish).
var laps := 1
## Checkpoints of one lap (checkpoints holds all laps).
var lap_size := 0
## Delivery cargo kind (CARGO key).
var cargo := "normal"
## Rescue: where the broken car waits.
var wreck_pos := Vector3.ZERO
## Start grid transforms (index = position in the team), resolved with the road.
var grid: Array[Transform3D] = []
## Straight-line route length start -> cp1 -> ... -> finish (m), for HUD/tests.
var route_length := 0.0


class Checkpoint:
	var pos := Vector3.ZERO
	var radius := 12.0
	var paired := false
	var heading := Vector3.FORWARD


static func from_dict(d: Dictionary, roads: RoadIndex) -> MissionDef:
	var m := MissionDef.new()
	m.id = String(d.get("id", ""))
	m.type = String(d.get("type", ""))
	m.map_id = String(d.get("map", ""))
	m.zone = String(d.get("zone", "coastal"))
	m.name_key = String(d.get("name_key", ""))
	m.min_players = int(d.get("min_players", 1))
	m.max_players = int(d.get("max_players", 4))
	m.difficulty = int(d.get("difficulty", 1))
	m.time_limit_s = float(d.get("time_limit_s", 120.0))
	m.gold_time_s = float(d.get("gold_time_s", 60.0))
	m.paired_radius = float(d.get("paired_radius", 25.0))
	m.paired_hold_s = float(d.get("paired_hold_s", 1.5))
	m.params = d.get("params", {})
	m.laps = maxi(1, int(d.get("laps", 1)))
	m.cargo = String(d.get("cargo", "normal"))
	if d.has("wreck"):
		m.wreck_pos = _resolve(d["wreck"], roads)["pos"]
	var rw: Dictionary = d.get("rewards", {})
	m.base_credits = int(rw.get("base_credits", 0))
	m.base_xp = int(rw.get("base_xp", 0))
	m.base_rep = int(rw.get("base_rep", 0))
	m.rep_type = String(rw.get("rep_type", "street"))

	var start: Dictionary = d.get("start", {})
	m.start_radius = float(start.get("radius", 16.0))
	var sp := _resolve(start, roads)
	m.start_pos = sp["pos"]
	m.start_heading = sp["heading"]
	for i in 4:
		m.grid.append(_grid_transform(start, roads, i, m.start_pos, m.start_heading))

	var list: Array = d.get("checkpoints", [])
	var prev := m.start_pos
	for c: Dictionary in list:
		var cp := Checkpoint.new()
		var r := _resolve(c, roads)
		cp.pos = r["pos"]
		cp.heading = r["heading"]
		cp.radius = float(c.get("radius", 12.0))
		cp.paired = bool(c.get("paired", false))
		m.checkpoints.append(cp)
		m.route_length += prev.distance_to(cp.pos)
		prev = cp.pos
	m.lap_size = m.checkpoints.size()
	for _lap in range(1, m.laps):
		for i in m.lap_size:
			var c0 := m.checkpoints[i]
			var c := Checkpoint.new()
			c.pos = c0.pos
			c.radius = c0.radius
			c.paired = c0.paired
			c.heading = c0.heading
			m.checkpoints.append(c)
			m.route_length += prev.distance_to(c.pos)
			prev = c.pos
	return m


## Problems that make the definition unusable (empty = fine). Checked by tests for every file.
func validate() -> PackedStringArray:
	var out := PackedStringArray()
	if id == "" or not id.is_valid_identifier():
		out.append("bad id '%s'" % id)
	if not TYPES.has(type):
		out.append("unknown type '%s'" % type)
	if map_id == "":
		out.append("no map")
	if name_key == "":
		out.append("no name_key")
	if min_players < 1 or max_players > NetProtocol.MAX_PLAYERS or min_players > max_players:
		out.append("bad player range %d..%d" % [min_players, max_players])
	if type == TYPE_RALLY and min_players < 2:
		out.append("checkpoint rally is co-op: min_players must be >= 2 (GDD §8.2)")
	if difficulty < 1 or difficulty > 5:
		out.append("difficulty %d not in 1..5" % difficulty)
	if gold_time_s <= 0.0 or time_limit_s <= gold_time_s:
		out.append("need 0 < gold_time_s < time_limit_s")
	if checkpoints.is_empty():
		out.append("no checkpoints")
	if checkpoints.size() > 250:
		out.append("too many checkpoints (wire format: u8)")
	if not REP_TYPES.has(rep_type):
		out.append("unknown rep_type '%s'" % rep_type)
	if base_credits < 0 or base_xp < 0 or base_rep < 0:
		out.append("negative rewards")
	if type == TYPE_DELIVERY and not CARGO.has(cargo):
		out.append("unknown cargo '%s'" % cargo)
	if type == TYPE_CIRCUIT and laps < 1:
		out.append("circuit needs laps >= 1")
	if type == TYPE_CONVOY and (min_players != 2 or max_players != 2):
		out.append("convoy is for exactly 2 players (GDD §8.2)")
	if type == TYPE_RESCUE and wreck_pos == Vector3.ZERO:
		out.append("rescue needs a wreck position")
	return out


func is_rally() -> bool:
	return type == TYPE_RALLY


func cargo_info() -> Dictionary:
	return CARGO.get(cargo, CARGO["normal"])


func time_limit_ms() -> int:
	return roundi(time_limit_s * 1000.0)


## {"pos": Vector3, "heading": Vector3} from {"pos": [...], "yaw_deg"} or {"road", "d"}.
static func _resolve(spec: Dictionary, roads: RoadIndex) -> Dictionary:
	if spec.has("pos"):
		var p: Array = spec["pos"]
		var yaw := deg_to_rad(float(spec.get("yaw_deg", 0.0)))
		return {"pos": Vector3(float(p[0]), float(p[1]), float(p[2])), "heading": Vector3(-sin(yaw), 0.0, -cos(yaw))}
	if roads != null and spec.has("d"):
		var line := roads.road(String(spec.get("road", "")))
		if line != null:
			var dist := float(spec["d"])
			var lateral := float(spec.get("lateral", 0.0))
			var h := line.heading_at(dist)
			if bool(spec.get("reverse", false)):
				h = -h
			var right := h.cross(Vector3.UP).normalized()
			return {"pos": line.point_at(dist) + right * lateral, "heading": h}
	Log.warn("missions", "cannot resolve position %s" % str(spec))
	return {"pos": Vector3.ZERO, "heading": Vector3.FORWARD}


static func _grid_transform(start: Dictionary, roads: RoadIndex, i: int, pos: Vector3, heading: Vector3) -> Transform3D:
	var row := floorf(float(i) / 2.0) * GRID_ROW
	var side := -GRID_SIDE if i % 2 == 0 else GRID_SIDE
	var p := pos
	var h := heading
	if roads != null and start.has("d") and not start.has("pos"):
		var line := roads.road(String(start.get("road", "")))
		if line != null:
			var rev := bool(start.get("reverse", false))
			var dist := float(start["d"]) + (row if rev else -row)
			h = -line.heading_at(dist) if rev else line.heading_at(dist)
			p = line.point_at(dist)
			row = 0.0
	var right := h.cross(Vector3.UP).normalized()
	p += -h * row + right * side + Vector3.UP * GRID_LIFT
	return Transform3D(Basis.looking_at(h, Vector3.UP), p)
