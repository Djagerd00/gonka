class_name NetClient
extends Node
## Client side of the game protocol (GDD §13): connect + JOIN, send own car state
## at 20 Hz, receive roster / snapshots / events, keep one NetInterpolator per remote
## slot, ping for RTT, and reconnect automatically for up to 120 s (GDD §13.5).
## Lives under the Game autoload so it survives scene changes.

signal joined(slot: int, resume: bool)
signal join_failed(reason: int)
signal roster_changed
signal drive_started(map_id: String)
signal event_received(event: int, slot: int, state: NetCarState)
signal connection_lost
signal reconnected
signal gave_up
## M3: mission state / events / results from the server (the client only displays them).
signal mission_changed
signal mission_event(kind: int, slot: int, cp: int, ms: int)
signal results_received(results: Dictionary)
## M9: a world event appeared (op 1) or closed (op 2).
signal world_event_changed(op: int, ev: Dictionary)
## M7: traffic delays changed (TrafficView re-reads `traffic_delays`).
signal traffic_changed
## M4: a secret was found (credits 0 and duplicate = found before).
signal secret_found(id: String, credits: int, duplicate: bool, saved: bool)

enum Status { IDLE, CONNECTING, IN_ROOM, RECONNECTING, FAILED }

const RECONNECT_INTERVAL_MS := 2000
const RECONNECT_WINDOW_MS := NetProtocol.SLOT_KEEP_MS
const CONNECT_TIMEOUT_MS := 6000
const PING_INTERVAL_MS := 1000

var status: int = Status.IDLE
var host := ""
var port := NetProtocol.DEFAULT_PORT
## JOIN parameters: ticket, identity, nickname, car_id, room_code, color.
var params := {}
var slot := -1
var room_code := ""
var room_state: int = NetProtocol.RoomState.LOBBY
var host_slot := -1
var map_id := ""
var players: Array[Dictionary] = []
var rtt_ms := 0.0
var world_time_h := 10.0
## Weather index (WeatherCycle.STATES) from the server.
var weather := 0
var last_fail := 0
## Last own state the server knew (sent with JOIN_OK on resume).
var resume_state: NetCarState
var remote := {} # slot -> NetInterpolator
var ghosts := {} # slot -> bool
var clock := PlayoutClock.new()
## Last MISSION message (NetProtocol.decode) and when it arrived (local ms).
var mission := {}
var mission_rx_ms := 0
## Last RESULTS message.
var results := {}
## M7: NPC traffic delays from the server {npc id: ms}.
var traffic_delays := {}
## M9: the active world event {"id", "kind", "pos", "until_ms" (local clock)} or {}.
var world_event := {}
## Bytes received from the server (bandwidth budget, GDD §13.3).
var rx_bytes := 0

var _peer: ENetMultiplayerPeer
var _attempt_started_ms := 0
var _lost_at_ms := 0
var _next_retry_ms := 0
var _ping_at_ms := 0
var _seq := 0
var _server_dropped := false # set inside ENet poll, handled after it (never close a peer mid-poll)
var _closing: Array[ENetMultiplayerPeer] = [] # peers finishing a graceful leave
var _closing_until: Array[int] = []


func connect_to(p_host: String, p_port: int, p_params: Dictionary) -> Error:
	close()
	host = p_host
	port = p_port
	params = p_params
	slot = -1
	players.clear()
	remote.clear()
	ghosts.clear()
	clock.reset()
	mission = {}
	results = {}
	traffic_delays = {}
	world_event = {}
	var err := _open()
	if err == OK:
		status = Status.CONNECTING
	else:
		status = Status.FAILED
	return err


## Leave the room on purpose (the server frees the slot at once). The LEAVE packet is
## delivered before the disconnect (ENet disconnect_later); the old peer is polled a bit longer.
func leave() -> void:
	if _peer != null and status == Status.IN_ROOM:
		_send(NetProtocol.leave(), true)
		var p := _peer.get_peer(MultiplayerPeer.TARGET_PEER_SERVER)
		if p != null:
			p.peer_disconnect_later()
			_closing.append(_peer)
			_closing_until.append(now_ms() + 1500)
			_peer.peer_connected.disconnect(_on_connected)
			_peer.peer_disconnected.disconnect(_on_disconnected)
			_peer = null
	close()


func close() -> void:
	if _peer != null:
		_peer.close()
		_peer = null
	status = Status.IDLE


func is_in_room() -> bool:
	return status == Status.IN_ROOM


func is_online() -> bool:
	return status == Status.IN_ROOM or status == Status.RECONNECTING


func is_host() -> bool:
	return slot >= 0 and slot == host_slot


func now_ms() -> int:
	return Time.get_ticks_msec()


func render_time_ms() -> float:
	return clock.render_time(float(now_ms()))


func send_state(st: NetCarState) -> void:
	if status != Status.IN_ROOM:
		return
	_seq = (_seq + 1) & 0xFFFF
	st.seq = _seq
	st.ts = now_ms() & 0xFFFF
	_send(NetProtocol.state(st), false)


func send_ready(is_ready: bool) -> void:
	if status == Status.IN_ROOM:
		_send(NetProtocol.ready(is_ready), true)


func send_start(p_map_id: String) -> void:
	if status == Status.IN_ROOM:
		_send(NetProtocol.start(p_map_id), true)


func send_car(car_id: String) -> void:
	if status == Status.IN_ROOM:
		_send(NetProtocol.car(car_id), true)


func send_mission_cmd(cmd: int) -> void:
	if status == Status.IN_ROOM and not mission.is_empty():
		_send(NetProtocol.mission_cmd(cmd, int(mission.get("run_id", 0))), true)


func mission_phase() -> int:
	return int(mission.get("phase", Mission.Phase.IDLE))


## Running time of the mission now, extrapolated from the last state (paused = frozen).
func mission_elapsed_ms() -> int:
	var base := int(mission.get("elapsed_ms", 0))
	if mission_phase() != Mission.Phase.RUNNING or bool(mission.get("paused", false)):
		return base
	return base + (now_ms() - mission_rx_ms)


func mission_countdown_ms() -> int:
	return maxi(0, int(mission.get("countdown_ms", 0)) - (now_ms() - mission_rx_ms))


## This client's entry in the mission state ({} if not in the zone / team).
func mission_me() -> Dictionary:
	for p: Dictionary in mission.get("players", []):
		if int(p["slot"]) == slot:
			return p
	return {}


func in_mission_team() -> bool:
	var me := mission_me()
	return not me.is_empty() and (int(me["bits"]) & Mission.Bit.IN_TEAM) != 0 \
		and (int(me["bits"]) & Mission.Bit.DROPPED) == 0


func player(slot_id: int) -> Dictionary:
	for p in players:
		if int(p["slot"]) == slot_id:
			return p
	return {}


func _process(_delta: float) -> void:
	_poll_closing()
	if _peer == null:
		_tick_reconnect()
		return
	_server_dropped = false
	_peer.poll()
	while _peer != null and _peer.get_available_packet_count() > 0:
		var pkt := _peer.get_packet()
		rx_bytes += pkt.size() + 28 # + UDP/IP header
		_handle(pkt)
	if _server_dropped:
		_server_dropped = false
		_on_server_dropped()
	if _peer == null:
		return
	var now := now_ms()
	var cs := _peer.get_connection_status()
	if status == Status.CONNECTING or status == Status.RECONNECTING:
		if cs == MultiplayerPeer.CONNECTION_DISCONNECTED or now - _attempt_started_ms > CONNECT_TIMEOUT_MS:
			_attempt_failed()
	elif status == Status.IN_ROOM and now >= _ping_at_ms:
		_ping_at_ms = now + PING_INTERVAL_MS
		_send(NetProtocol.ping(now), false)


func _poll_closing() -> void:
	var i := _closing.size() - 1
	while i >= 0:
		var p := _closing[i]
		p.poll()
		while p.get_available_packet_count() > 0:
			p.get_packet()
		if p.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED or now_ms() > _closing_until[i]:
			p.close()
			_closing.remove_at(i)
			_closing_until.remove_at(i)
		i -= 1


func _open() -> Error:
	_peer = ENetMultiplayerPeer.new()
	var err := _peer.create_client(host, port)
	if err != OK:
		_peer = null
		return err
	_peer.peer_connected.connect(_on_connected)
	_peer.peer_disconnected.connect(_on_disconnected)
	_attempt_started_ms = now_ms()
	return OK


func _on_connected(id: int) -> void:
	if id != MultiplayerPeer.TARGET_PEER_SERVER:
		return
	var p := _peer.get_peer(MultiplayerPeer.TARGET_PEER_SERVER)
	if p != null:
		p.set_timeout(32, NetProtocol.PEER_TIMEOUT_MS - 2000, NetProtocol.PEER_TIMEOUT_MS)
	var c: Color = params.get("color", Color.WHITE)
	_send(NetProtocol.join(String(params.get("ticket", "")), String(params.get("identity", "")),
		String(params.get("nickname", "")), String(params.get("car_id", "pico_city")),
		String(params.get("room_code", "")), c), true)


func _on_disconnected(id: int) -> void:
	if id == MultiplayerPeer.TARGET_PEER_SERVER:
		_server_dropped = true


func _on_server_dropped() -> void:
	if status == Status.IN_ROOM:
		Log.warn("net", "connection to %s:%d lost, reconnecting" % [host, port])
		_drop_peer()
		status = Status.RECONNECTING
		_lost_at_ms = now_ms()
		_next_retry_ms = _lost_at_ms + 500
		connection_lost.emit()
	elif status == Status.CONNECTING or status == Status.RECONNECTING:
		_attempt_failed()


func _attempt_failed() -> void:
	_drop_peer()
	if status == Status.RECONNECTING:
		_next_retry_ms = now_ms() + RECONNECT_INTERVAL_MS
		return
	status = Status.FAILED
	join_failed.emit(NetProtocol.Fail.TIMEOUT if last_fail == 0 else last_fail)


func _tick_reconnect() -> void:
	if status != Status.RECONNECTING:
		return
	var now := now_ms()
	if now - _lost_at_ms > RECONNECT_WINDOW_MS:
		status = Status.FAILED
		Log.warn("net", "reconnect window (%d s) is over" % (RECONNECT_WINDOW_MS / 1000))
		gave_up.emit()
		return
	if now >= _next_retry_ms:
		_next_retry_ms = now + RECONNECT_INTERVAL_MS
		if _open() != OK:
			_peer = null


func _drop_peer() -> void:
	if _peer != null:
		_peer.close()
		_peer = null


func _handle(pkt: PackedByteArray) -> void:
	var m := NetProtocol.decode(pkt)
	if m.is_empty():
		return
	match int(m["type"]):
		NetProtocol.Msg.JOIN_OK:
			var was_reconnecting := status == Status.RECONNECTING
			slot = int(m["slot"])
			room_code = String(m["room_code"])
			room_state = int(m["room_state"])
			resume_state = m.get("last_state")
			status = Status.IN_ROOM
			last_fail = 0
			_ping_at_ms = 0
			if was_reconnecting:
				reconnected.emit()
			joined.emit(slot, bool(m["resume"]))
		NetProtocol.Msg.JOIN_FAIL:
			last_fail = int(m["reason"])
			Log.warn("net", "join refused, reason %d" % last_fail)
			_drop_peer()
			status = Status.FAILED
			join_failed.emit(last_fail)
		NetProtocol.Msg.ROSTER:
			room_state = int(m["room_state"])
			host_slot = int(m["host_slot"])
			players.assign(m["players"])
			var alive := {}
			for p in players:
				alive[int(p["slot"])] = true
			for s: int in remote.keys():
				if not alive.has(s):
					remote.erase(s)
					ghosts.erase(s)
			roster_changed.emit()
		NetProtocol.Msg.STARTED:
			map_id = String(m["map_id"])
			room_state = NetProtocol.RoomState.DRIVING
			drive_started.emit(map_id)
		NetProtocol.Msg.SNAPSHOT:
			var server_t := float(m["server_ms"])
			clock.observe(server_t, float(now_ms()))
			for e: Dictionary in m["entries"]:
				var s := int(e["slot"])
				if s == slot:
					continue
				if not remote.has(s):
					remote[s] = NetInterpolator.new()
				var interp: NetInterpolator = remote[s]
				interp.push(server_t, e["state"])
				ghosts[s] = bool(e["ghost"])
		NetProtocol.Msg.PONG:
			var sample := float(now_ms() - int(m["client_ms"]))
			rtt_ms = sample if rtt_ms <= 0.0 else lerpf(rtt_ms, sample, 0.2)
		NetProtocol.Msg.EVENT:
			var st: NetCarState = m.get("state")
			event_received.emit(int(m["event"]), int(m["slot"]), st)
		NetProtocol.Msg.WORLD:
			world_time_h = float(m["world_time_h"])
			weather = int(m["weather"])
		NetProtocol.Msg.MISSION:
			mission = m
			mission_rx_ms = now_ms()
			mission_changed.emit()
		NetProtocol.Msg.MISSION_EVENT:
			mission_event.emit(int(m["kind"]), int(m["slot"]), int(m["cp"]), int(m["ms"]))
		NetProtocol.Msg.RESULTS:
			results = m
			results_received.emit(m)
		NetProtocol.Msg.WORLD_EVENT:
			if int(m["op"]) == 1:
				world_event = {"id": m["id"], "kind": m["kind"], "pos": m["pos"], "until_ms": now_ms() + int(m["left_ms"])}
			elif world_event.is_empty() or int(world_event["id"]) == int(m["id"]):
				world_event = {}
			world_event_changed.emit(int(m["op"]), m)
		NetProtocol.Msg.TRAFFIC:
			var delays: Dictionary = m["delays"]
			for id: int in delays:
				traffic_delays[id] = int(delays[id])
			traffic_changed.emit()
		NetProtocol.Msg.SECRET:
			secret_found.emit(String(m["id"]), int(m["credits"]), bool(m["duplicate"]), bool(m["saved"]))


func _send(bytes: PackedByteArray, reliable: bool) -> void:
	if _peer == null or _peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	_peer.set_target_peer(MultiplayerPeer.TARGET_PEER_SERVER)
	_peer.transfer_channel = 0
	_peer.transfer_mode = (MultiplayerPeer.TRANSFER_MODE_RELIABLE if reliable
		else MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED)
	_peer.put_packet(bytes)
