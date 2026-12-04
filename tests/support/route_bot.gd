extends RefCounted
## Test bot: "drives" along a road of a map by distance (no physics) and produces the
## car states a real client would send. Used by the mission unit tests, the ENet
## integration test and the lobby end-to-end test.

var line: RoadIndex.RoadLine
var d := 0.0 # distance along the road, unwrapped (laps keep counting up)
var lateral := 0.0
var speed := 30.0 # m/s while moving
var target_d := INF # stops here
var teleport_pending := true # the first state after spawn is a teleport (like NetCarSync)
var seq := 0
var _v := 0.0


func _init(p_line: RoadIndex.RoadLine, start_d: float, p_lateral: float = 0.0, p_speed: float = 30.0) -> void:
	line = p_line
	d = start_d
	lateral = p_lateral
	speed = p_speed


func position() -> Vector3:
	var h := line.heading_at(d)
	return line.point_at(d) + h.cross(Vector3.UP).normalized() * lateral + Vector3.UP * 0.5


## Moves for `dt` seconds toward target_d and returns the state to send.
func step(dt: float) -> NetCarState:
	var before := d
	d = minf(d + speed * dt, target_d)
	if d < before:
		d = before
	_v = (d - before) / dt if dt > 0.0 else 0.0
	return state()


func state() -> NetCarState:
	var st := NetCarState.new()
	st.position = position()
	var h := line.heading_at(d)
	st.yaw = atan2(-h.x, -h.z)
	st.speed_kmh = _v * 3.6
	st.flags = NetProtocol.Flag.GROUNDED | (NetProtocol.Flag.THROTTLE if _v > 0.1 else 0)
	if teleport_pending:
		st.flags |= NetProtocol.Flag.TELEPORT
		teleport_pending = false
	seq = (seq + 1) & 0xFFFF
	st.seq = seq
	return st


## The server put us on the start grid: grid index i of a mission starting at start_d.
func to_grid(start_d: float, i: int) -> void:
	d = start_d - floorf(float(i) / 2.0) * MissionDef.GRID_ROW
	lateral = -MissionDef.GRID_SIDE if i % 2 == 0 else MissionDef.GRID_SIDE
	_v = 0.0
	teleport_pending = true


static func mission_json(id: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/missions/%s.json" % id))
	return parsed if parsed is Dictionary else {}


## Checkpoint distances along the road and paired flags from a mission file.
static func checkpoint_plan(id: String) -> Array:
	var out := []
	var raw := mission_json(id)
	var list: Array = raw.get("checkpoints", [])
	for c: Dictionary in list:
		out.append({"d": float(c.get("d", 0.0)), "paired": bool(c.get("paired", false))})
	return out
