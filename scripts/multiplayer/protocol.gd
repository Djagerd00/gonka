class_name NetProtocol
extends RefCounted
## Network protocol shared by client and server (GDD §4 boundary, §13). See docs/PROTOCOL.md.
## Every message = u8 type + body. Raw ENet packets (no RPC), channel 0:
## reliable for events, unreliable-ordered for car states and snapshots.

enum Msg {
	JOIN = 1, STATE = 2, LEAVE = 3, PING = 4, READY = 5, START = 6,
	JOIN_OK = 129, JOIN_FAIL = 130, ROSTER = 131, SNAPSHOT = 132, PONG = 133, EVENT = 134, WORLD = 135, STARTED = 136,
}
enum Fail { NONE = 0, BAD_VERSION = 1, BAD_TICKET = 2, ROOM_FULL = 3, NO_ROOM = 4, SERVER_FULL = 5, KICKED = 6, TIMEOUT = 7 }
enum Event { PLAYER_LOST = 1, PLAYER_BACK = 2, PLAYER_LEFT = 3, CORRECTION = 4, ROOM_CLOSING = 5 }
enum Flag { THROTTLE = 1, BRAKE = 2, NITRO = 4, DRIFT = 8, GROUNDED = 16, DAMAGE = 32, TELEPORT = 64, REVERSE = 128 }
enum RoomState { LOBBY = 0, DRIVING = 1 }

const VERSION := 1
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
