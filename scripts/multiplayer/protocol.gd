class_name NetProtocol
extends RefCounted
## Network protocol shared by client and server (GDD §4 boundary, §13). See docs/PROTOCOL.md.
## Every message = u8 type + body. Raw ENet packets (no RPC), channel 0:
## reliable for events, unreliable-ordered for car states and snapshots.

enum Msg {
	JOIN = 1, STATE = 2, LEAVE = 3, PING = 4, READY = 5, START = 6, MISSION_CMD = 7, CAR = 8,
	JOIN_OK = 129, JOIN_FAIL = 130, ROSTER = 131, SNAPSHOT = 132, PONG = 133, EVENT = 134, WORLD = 135, STARTED = 136,
	MISSION = 137, MISSION_EVENT = 138, RESULTS = 139, SECRET = 140, TRAFFIC = 141, WORLD_EVENT = 142,
}
enum Fail { NONE = 0, BAD_VERSION = 1, BAD_TICKET = 2, ROOM_FULL = 3, NO_ROOM = 4, SERVER_FULL = 5, KICKED = 6, TIMEOUT = 7 }
## MISSION_GRID: the server puts the car on the start grid (same handling as CORRECTION).
enum Event { PLAYER_LOST = 1, PLAYER_BACK = 2, PLAYER_LEFT = 3, CORRECTION = 4, ROOM_CLOSING = 5, MISSION_GRID = 6 }
## Player -> server mission commands (M3). The client never reports progress itself.
enum MissionCmd { QUIT = 1, RETRY = 2, DISMISS = 3 }
enum Flag { THROTTLE = 1, BRAKE = 2, NITRO = 4, DRIFT = 8, GROUNDED = 16, DAMAGE = 32, TELEPORT = 64, REVERSE = 128 }
enum RoomState { LOBBY = 0, DRIVING = 1 }

## 6 = M9 drones, world events; 5 = M7 traffic, racers; 4 = M6 convoy/rescue; 3 = M4; 2 = M3 missions.
const VERSION := 6
const DEFAULT_PORT := 7777
const MAX_PLAYERS := 4
const STATE_HZ := 20 # client -> server (GDD §13.2)
const SNAPSHOT_HZ := 20 # server -> clients
const INTERP_DELAY_MS := 100.0 # GDD §13.4
const PEER_TIMEOUT_MS := 5000 # GDD §13.5: 5 s without packets -> "no connection"
const SLOT_KEEP_MS := 120000 # GDD §13.5: slot kept for 120 s
const EMPTY_ROOM_CLOSE_MS := 60000 # GDD §13.5: room closes 60 s after everyone left
const JOIN_DEADLINE_MS := 10000 # a connected peer must send JOIN within 10 s
const DIRECT_ROOM := "LAN"


# --- client -> server -------------------------------------------------------

static func join(ticket: String, identity: String, nickname: String, car_id: String, room_code: String, color: Color) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.JOIN).u8(VERSION).str8(ticket).str8(identity).str8(nickname).str8(car_id).str8(room_code)
	w.u32(color.to_rgba32())
	return w.bytes()


static func state(s: NetCarState) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.STATE)
	s.write(w)
	return w.bytes()


static func leave() -> PackedByteArray:
	return NetWriter.new().u8(Msg.LEAVE).bytes()


static func ping(client_ms: int) -> PackedByteArray:
	return NetWriter.new().u8(Msg.PING).u32(client_ms).bytes()


static func ready(is_ready: bool) -> PackedByteArray:
	return NetWriter.new().u8(Msg.READY).u8(1 if is_ready else 0).bytes()


static func start(map_id: String) -> PackedByteArray:
	return NetWriter.new().u8(Msg.START).str8(map_id).bytes()


## The player switched cars in the garage (M4).
static func car(car_id: String) -> PackedByteArray:
	return NetWriter.new().u8(Msg.CAR).str8(car_id).bytes()


static func mission_cmd(cmd: int, run_id: int) -> PackedByteArray:
	return NetWriter.new().u8(Msg.MISSION_CMD).u8(cmd).u32(run_id).bytes()


# --- server -> client -------------------------------------------------------

static func join_ok(slot: int, room_code: String, server_ms: int, room_state: int, resume: bool,
		last: NetCarState = null) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.JOIN_OK).u8(slot).str8(room_code).u32(server_ms).u8(room_state).u8(1 if resume else 0)
	w.u8(1 if last != null else 0)
	if last != null:
		last.write(w)
	return w.bytes()


static func join_fail(reason: int) -> PackedByteArray:
	return NetWriter.new().u8(Msg.JOIN_FAIL).u8(reason).bytes()


## players: Array of {"slot", "nickname", "car_id", "color" (Color), "connected", "ready"}
static func roster(room_state: int, host_slot: int, players: Array) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.ROSTER).u8(room_state).u8(host_slot if host_slot >= 0 else 255).u8(players.size())
	for p: Dictionary in players:
		var color: Color = p.get("color", Color.WHITE)
		var bits := (1 if bool(p.get("connected", false)) else 0) | (2 if bool(p.get("ready", false)) else 0)
		w.u8(int(p.get("slot", 0))).str8(String(p.get("nickname", ""))).str8(String(p.get("car_id", "")))
		w.u32(color.to_rgba32()).u8(bits)
	return w.bytes()


## entries: Array of {"slot": int, "ghost": bool, "state": NetCarState}
static func snapshot(server_ms: int, entries: Array) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.SNAPSHOT).u32(server_ms).u8(entries.size())
	for e: Dictionary in entries:
		w.u8(int(e["slot"])).u8(1 if bool(e.get("ghost", false)) else 0)
		var s: NetCarState = e["state"]
		s.write(w)
	return w.bytes()


static func pong(client_ms: int, server_ms: int) -> PackedByteArray:
	return NetWriter.new().u8(Msg.PONG).u32(client_ms).u32(server_ms).bytes()


static func event(type: int, slot: int, s: NetCarState = null) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.EVENT).u8(type).u8(slot).u8(1 if s != null else 0)
	if s != null:
		s.write(w)
	return w.bytes()


static func world(server_ms: int, world_time_h: float, weather: int) -> PackedByteArray:
	return NetWriter.new().u8(Msg.WORLD).u32(server_ms).u16(roundi(world_time_h * 60.0)).u8(weather).bytes()


static func started(map_id: String) -> PackedByteArray:
	return NetWriter.new().u8(Msg.STARTED).str8(map_id).bytes()


## st: Mission.state() / MissionDirector.state(). Sent on change and every 2 s (GDD §13.2).
static func mission_state(st: Dictionary) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.MISSION).u8(int(st.get("phase", 0))).str8(String(st.get("mission_id", ""))).u32(int(st.get("run_id", 0)))
	w.u32(int(st.get("elapsed_ms", 0))).u16(clampi(int(st.get("countdown_ms", 0)), 0, 65535))
	w.u8(1 if bool(st.get("paused", false)) else 0).u32(int(st.get("pause_left_ms", 0)))
	w.u8(int(st.get("team_next", 0))).u16(clampi(int(st.get("paired_hold_ms", 0)), 0, 65535)).u8(int(st.get("outcome", 0)))
	var players: Array = st.get("players", [])
	w.u8(players.size())
	for p: Dictionary in players:
		w.u8(int(p["slot"])).u8(int(p.get("next", 0))).u8(int(p.get("bits", 0))).u32(int(p.get("finish_ms", 0)))
		w.u8(clampi(int(p.get("cargo", 255)), 0, 255))
	var racers: Array = st.get("racers", [])
	w.u8(racers.size())
	for rd: Dictionary in racers:
		w.u32(clampi(roundi(float(rd["d"]) * 100.0), 0, 0x7FFFFFFF)).u8(clampi(roundi(float(rd["v"]) * 3.6), 0, 255))
	var obj: Vector3 = st.get("obj", Vector3.INF)
	if obj == Vector3.INF:
		w.u8(0)
	else:
		w.u8(1).u32(_dm(obj.x)).u32(_dm(obj.y)).u32(_dm(obj.z)).u8(int(st.get("obj_slot", 255)))
	var chasers: Array = st.get("chasers", [])
	w.u8(chasers.size())
	for c: Vector3 in chasers:
		w.u32(_dm(c.x)).u32(_dm(c.z))
	return w.bytes()


## Metres -> unsigned decimetres around 2^31 (positions of mission objects).
static func _dm(v: float) -> int:
	return clampi(roundi(v * 10.0) + 0x7FFFFFFF, 0, 0xFFFFFFFF)


static func _undm(v: int) -> float:
	return float(v - 0x7FFFFFFF) / 10.0


## M9 world event: op 1 = appeared (kind, position, ms left), op 2 = closed (taker slot
## or 255 when it expired, credits for the taker).
static func world_event(op: int, ev: Dictionary, left_ms: int = 0) -> PackedByteArray:
	var pos: Vector3 = ev.get("pos", Vector3.ZERO)
	return NetWriter.new().u8(Msg.WORLD_EVENT).u8(op).u16(int(ev.get("id", 0)) & 0xFFFF).u8(int(ev.get("kind", 0))) \
		.u32(_dm(pos.x)).u32(_dm(pos.y)).u32(_dm(pos.z)).u32(clampi(left_ms, 0, 0x7FFFFFFF)).u8(int(ev.get("slot", 255))) \
		.u16(clampi(int(ev.get("credits", 0)), 0, 65535)).bytes()


## Traffic delays (M7): {npc id: delay ms}. Only NPCs that a player held up.
static func traffic(delays_ms: Dictionary) -> PackedByteArray:
	var w := NetWriter.new().u8(Msg.TRAFFIC)
	var n := mini(delays_ms.size(), 255)
	w.u8(n)
	var i := 0
	for id: int in delays_ms:
		if i >= n:
			break
		w.u16(id).u32(int(delays_ms[id]))
		i += 1
	return w.bytes()


## A secret was found: credits granted (0 if it was found before), flags 1 = duplicate, 2 = saved.
static func secret(id: String, credits: int, duplicate: bool, saved: bool) -> PackedByteArray:
	return NetWriter.new().u8(Msg.SECRET).str8(id).u32(credits).u8((1 if duplicate else 0) | (2 if saved else 0)).bytes()


static func mission_event(kind: int, slot: int, cp: int, ms: int) -> PackedByteArray:
	return NetWriter.new().u8(Msg.MISSION_EVENT).u8(kind).u8(slot).u8(cp).u32(ms).bytes()


## r: Mission.results. Scores and quality go as percent (u8), farm factor as percent.
static func results(r: Dictionary) -> PackedByteArray:
	var w := NetWriter.new()
	w.u8(Msg.RESULTS).str8(String(r.get("mission_id", ""))).u32(int(r.get("run_id", 0))).u8(int(r.get("outcome", 0)))
	w.u32(int(r.get("time_ms", 0))).u8(int(r.get("party", 1)))
	var rows: Array = r.get("rows", [])
	w.u8(rows.size())
	for row: Dictionary in rows:
		w.u8(int(row["slot"])).str8(String(row.get("nickname", ""))).u8(int(row.get("status", 0))).u32(int(row.get("time_ms", 0)))
		var scores: Array = row.get("scores", [0, 0, 0, 0])
		for i in 4:
			w.u8(clampi(roundi(float(scores[i]) * 100.0), 0, 255))
		w.u8(clampi(roundi(float(row.get("quality", 0.0)) * 100.0), 0, 255))
		w.u32(int(row.get("credits", 0))).u32(int(row.get("xp", 0))).u16(clampi(int(row.get("rep", 0)), 0, 65535))
		w.u8(clampi(roundi(float(row.get("farm", 1.0)) * 100.0), 0, 255))
		var flags := (1 if bool(row.get("saved", false)) else 0) | (2 if bool(row.get("level_up", false)) else 0) \
			| (4 if bool(row.get("record", false)) else 0)
		w.u8(flags).u8(int(row.get("level", 0))).u32(int(row.get("credits_total", 0)))
		w.u32(int(row.get("xp_now", 0))).u32(int(row.get("xp_next", 0))).u8(int(row.get("place", 0)))
	return w.bytes()


# --- decoding ---------------------------------------------------------------

## Parses any message into a Dictionary with "type"; returns {} for malformed packets.
static func decode(data: PackedByteArray) -> Dictionary:
	var r := NetReader.new(data)
	var t := r.u8()
	var m := {"type": t}
	match t:
		Msg.JOIN:
			m["version"] = r.u8()
			m["ticket"] = r.str8()
			m["identity"] = r.str8()
			m["nickname"] = r.str8()
			m["car_id"] = r.str8()
			m["room_code"] = r.str8()
			m["color"] = Color.hex(r.u32())
		Msg.STATE:
			m["state"] = NetCarState.read(r)
		Msg.LEAVE:
			pass
		Msg.PING:
			m["client_ms"] = r.u32()
		Msg.READY:
			m["ready"] = r.u8() != 0
		Msg.START, Msg.STARTED:
			m["map_id"] = r.str8()
		Msg.CAR:
			m["car_id"] = r.str8()
		Msg.MISSION_CMD:
			m["cmd"] = r.u8()
			m["run_id"] = r.u32()
		Msg.MISSION:
			_read_mission(r, m)
		Msg.MISSION_EVENT:
			m["kind"] = r.u8()
			m["slot"] = r.u8()
			m["cp"] = r.u8()
			m["ms"] = r.u32()
		Msg.RESULTS:
			_read_results(r, m)
		Msg.WORLD_EVENT:
			m["op"] = r.u8()
			m["id"] = r.u16()
			m["kind"] = r.u8()
			var ex := _undm(r.u32())
			var ey := _undm(r.u32())
			m["pos"] = Vector3(ex, ey, _undm(r.u32()))
			m["left_ms"] = r.u32()
			m["slot"] = r.u8()
			m["credits"] = r.u16()
		Msg.TRAFFIC:
			var d := {}
			for _i in r.u8():
				var id := r.u16()
				d[id] = r.u32()
			m["delays"] = d
		Msg.SECRET:
			m["id"] = r.str8()
			m["credits"] = r.u32()
			var f := r.u8()
			m["duplicate"] = (f & 1) != 0
			m["saved"] = (f & 2) != 0
		Msg.JOIN_OK:
			m["slot"] = r.u8()
			m["room_code"] = r.str8()
			m["server_ms"] = r.u32()
			m["room_state"] = r.u8()
			m["resume"] = r.u8() != 0
			if r.u8() != 0:
				m["last_state"] = NetCarState.read(r)
		Msg.JOIN_FAIL:
			m["reason"] = r.u8()
		Msg.ROSTER:
			m["room_state"] = r.u8()
			var hs := r.u8()
			m["host_slot"] = -1 if hs == 255 else hs
			var n := r.u8()
			var players: Array[Dictionary] = []
			for _i in n:
				var p := {}
				p["slot"] = r.u8()
				p["nickname"] = r.str8()
				p["car_id"] = r.str8()
				p["color"] = Color.hex(r.u32())
				var bits := r.u8()
				p["connected"] = (bits & 1) != 0
				p["ready"] = (bits & 2) != 0
				players.append(p)
			m["players"] = players
		Msg.SNAPSHOT:
			m["server_ms"] = r.u32()
			var n := r.u8()
			var entries: Array[Dictionary] = []
			for _i in n:
				var e := {}
				e["slot"] = r.u8()
				e["ghost"] = r.u8() != 0
				e["state"] = NetCarState.read(r)
				entries.append(e)
			m["entries"] = entries
		Msg.PONG:
			m["client_ms"] = r.u32()
			m["server_ms"] = r.u32()
		Msg.EVENT:
			m["event"] = r.u8()
			m["slot"] = r.u8()
			if r.u8() != 0:
				m["state"] = NetCarState.read(r)
		Msg.WORLD:
			m["server_ms"] = r.u32()
			m["world_time_h"] = float(r.u16()) / 60.0
			m["weather"] = r.u8()
		_:
			return {}
	if not r.ok:
		return {}
	return m


static func _read_mission(r: NetReader, m: Dictionary) -> void:
	m["phase"] = r.u8()
	m["mission_id"] = r.str8()
	m["run_id"] = r.u32()
	m["elapsed_ms"] = r.u32()
	m["countdown_ms"] = r.u16()
	m["paused"] = r.u8() != 0
	m["pause_left_ms"] = r.u32()
	m["team_next"] = r.u8()
	m["paired_hold_ms"] = r.u16()
	m["outcome"] = r.u8()
	var n := r.u8()
	var players: Array[Dictionary] = []
	for _i in n:
		players.append({"slot": r.u8(), "next": r.u8(), "bits": r.u8(), "finish_ms": r.u32(), "cargo": r.u8()})
	m["players"] = players
	var racers: Array[Dictionary] = []
	for _i in r.u8():
		racers.append({"d": float(r.u32()) / 100.0, "v": float(r.u8()) / 3.6})
	m["racers"] = racers
	m["obj"] = Vector3.INF
	m["obj_slot"] = 255
	if r.u8() == 1:
		m["obj"] = Vector3(_undm(r.u32()), _undm(r.u32()), _undm(r.u32()))
		m["obj_slot"] = r.u8()
	var chasers: Array[Vector3] = []
	for _i in r.u8():
		var cx := _undm(r.u32())
		chasers.append(Vector3(cx, 0.0, _undm(r.u32())))
	m["chasers"] = chasers


static func _read_results(r: NetReader, m: Dictionary) -> void:
	m["mission_id"] = r.str8()
	m["run_id"] = r.u32()
	m["outcome"] = r.u8()
	m["time_ms"] = r.u32()
	m["party"] = r.u8()
	var n := r.u8()
	var rows: Array[Dictionary] = []
	for _i in n:
		var row := {}
		row["slot"] = r.u8()
		row["nickname"] = r.str8()
		row["status"] = r.u8()
		row["time_ms"] = r.u32()
		var scores: Array[float] = []
		for _k in 4:
			scores.append(float(r.u8()) / 100.0)
		row["scores"] = scores
		row["quality"] = float(r.u8()) / 100.0
		row["credits"] = r.u32()
		row["xp"] = r.u32()
		row["rep"] = r.u16()
		row["farm"] = float(r.u8()) / 100.0
		var flags := r.u8()
		row["saved"] = (flags & 1) != 0
		row["level_up"] = (flags & 2) != 0
		row["record"] = (flags & 4) != 0
		row["level"] = r.u8()
		row["credits_total"] = r.u32()
		row["xp_now"] = r.u32()
		row["xp_next"] = r.u32()
		row["place"] = r.u8()
		rows.append(row)
	m["rows"] = rows
