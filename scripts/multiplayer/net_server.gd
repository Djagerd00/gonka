class_name NetServer
extends Node
## Game server (GDD §3, §13): ENet on UDP, up to 8 rooms per process, ticket check
## with the lobby, heartbeats, 20 Hz snapshots, reconnects. Used by the dedicated
## server (server/game/server_main.gd), by the "host on this phone" LAN mode and by
## the in-process integration test. No UI and no assets here.
##
## M3: every driving room has a MissionDirector (missions, checkpoints); rewards are
## computed here and saved through the lobby (/internal/apply_reward, idempotent by
## nonce). Without a lobby (Wi-Fi / direct IP) results are shown but not saved.
## The server clock is the sum of frame deltas: real time on a server, simulated time
## in headless tests (--fixed-fps), so bots and anti-cheat checks agree.

signal room_closed(code: String)

const SNAPSHOT_INTERVAL := 1.0 / float(NetProtocol.SNAPSHOT_HZ)
const HEARTBEAT_INTERVAL := 10.0 # GDD §13.1
const WORLD_INTERVAL := 5.0 # GDD §13.2
const MISSION_RESEND_MS := 2000 # GDD §13.2: mission state on change + every 2 s
const MAX_ROOMS := 8
const REWARD_TIMEOUT_S := 4.0
## Top speed allowance of a fully tuned car (GDD §6.5: engine 5 = +10 %, sport tyres
## +3 km/h, transmission slider up to +3 %), so tuning never looks like cheating.
const TUNED_TOP := 1.16
const TRAFFIC_INTERVAL := 0.1
const DAY_LENGTH_S := 1200.0 # GDD §5.3: 24 game hours = 20 real minutes

var port := NetProtocol.DEFAULT_PORT
## Lobby base URL, e.g. http://lobby:8080. Empty = no lobby (direct/LAN mode).
var lobby_url := ""
var server_secret := ""
var server_id := "game-1"
## Address the lobby hands to clients (public IP / DNS of this server).
var public_host := "127.0.0.1"
## Accept JOIN without a ticket (direct IP / LAN). Always true without a lobby.
var allow_direct := true
var rooms := {} # code -> NetRoom
var directors := {} # code -> MissionDirector (rooms that are driving)
var traffic := {} # code -> TrafficSim (rooms that are driving, M7)
## Bytes sent to each peer (bandwidth budget, GDD §13.3).
var tx_bytes := {}
## Anti-farm memory when there is no lobby to remember it.
var farm := Rewards.FarmTracker.new()

var _peer: ENetMultiplayerPeer
var _peer_room := {} # peer_id -> room code
var _connected_at := {} # peer_id -> ms, until JOIN is accepted
var _verifying := {} # peer_id -> true while the lobby checks the ticket
var _snap_acc := 0.0
var _hb_acc := 0.0
var _world_acc := 0.0
var _traffic_acc := 0.0
var _snap_count := 0
var _clock_ms := 0.0
var _mission_sent_ms := {} # room code -> server ms of the last mission state


func start_server(p_port: int, max_clients: int = 64) -> Error:
	stop()
	_peer = ENetMultiplayerPeer.new()
	var err := _peer.create_server(p_port, max_clients)
	if err != OK:
		_peer = null
		return err
	port = p_port
	_clock_ms = 0.0
	_peer.peer_connected.connect(_on_peer_connected)
	_peer.peer_disconnected.connect(_on_peer_disconnected)
	if lobby_url == "":
		allow_direct = true
	Log.info("net", "server on UDP %d (lobby: %s, direct: %s)" % [port, lobby_url if lobby_url != "" else "none", allow_direct])
	return OK


func stop() -> void:
	if _peer != null:
		_peer.close()
		_peer = null
	rooms.clear()
	directors.clear()
	_mission_sent_ms.clear()
	_peer_room.clear()
	_connected_at.clear()
	_verifying.clear()


func is_running() -> bool:
	return _peer != null


func server_ms() -> int:
	return int(_clock_ms) + 1


func _process(delta: float) -> void:
	if _peer == null:
		return
	_clock_ms += delta * 1000.0
	_peer.poll()
	while _peer != null and _peer.get_available_packet_count() > 0:
		var from := _peer.get_packet_peer()
		var pkt := _peer.get_packet()
		_handle(from, pkt)
	if _peer == null:
		return
	var now := server_ms()
	_tick_rooms(now)
	_tick_missions(now)
	_traffic_acc += delta
	if _traffic_acc >= TRAFFIC_INTERVAL:
		_tick_traffic(now, _traffic_acc)
		_traffic_acc = 0.0
	_kick_silent_peers(now)
	_snap_acc += delta
	if _snap_acc >= SNAPSHOT_INTERVAL:
		_snap_acc = fmod(_snap_acc, SNAPSHOT_INTERVAL)
		_send_snapshots(now)
	_world_acc += delta
	if _world_acc >= WORLD_INTERVAL:
		_world_acc = 0.0
		_send_world(now)
	_hb_acc += delta
	if lobby_url != "" and _hb_acc >= HEARTBEAT_INTERVAL:
		_hb_acc = 0.0
		_heartbeat()


# --- connections -------------------------------------------------------------

func _on_peer_connected(id: int) -> void:
	_connected_at[id] = server_ms()
	var p := _peer.get_peer(id)
	if p != null:
		# ENet drops a silent peer after ~5 s (GDD §13.5).
		p.set_timeout(32, NetProtocol.PEER_TIMEOUT_MS - 2000, NetProtocol.PEER_TIMEOUT_MS)


func _on_peer_disconnected(id: int) -> void:
	_connected_at.erase(id)
	_verifying.erase(id)
	if not _peer_room.has(id):
		return
	var code: String = _peer_room[id]
	_peer_room.erase(id)
	var room: NetRoom = rooms.get(code)
	if room == null:
		return
	var slot := room.peer_lost(id, server_ms())
	if slot != null:
		Log.info("net", "room %s: slot %d lost connection" % [code, slot.id])
		_broadcast(room, NetProtocol.event(NetProtocol.Event.PLAYER_LOST, slot.id), true)


func _kick_silent_peers(now: int) -> void:
	for id: int in _connected_at.keys():
		if not _verifying.has(id) and now - int(_connected_at[id]) > NetProtocol.JOIN_DEADLINE_MS:
			_fail(id, NetProtocol.Fail.TIMEOUT)


# --- messages ----------------------------------------------------------------

func _handle(from: int, pkt: PackedByteArray) -> void:
	var m := NetProtocol.decode(pkt)
	if m.is_empty():
		return
	var t: int = m["type"]
	if t == NetProtocol.Msg.JOIN:
		_on_join(from, m)
		return
	if t == NetProtocol.Msg.PING:
		_send(from, NetProtocol.pong(int(m["client_ms"]), server_ms()), false)
		return
	var room := _room_of(from)
	if room == null:
		return
	match t:
		NetProtocol.Msg.STATE:
			_on_state(room, from, m["state"])
		NetProtocol.Msg.READY:
			room.set_ready(from, bool(m["ready"]))
		NetProtocol.Msg.START:
			if room.start(from, String(m["map_id"])):
				Log.info("net", "room %s: drive started on %s" % [room.code, room.map_id])
				var new_dir := MissionDirector.new(room, room.map_id)
				new_dir.events_world = WorldEvents.new(new_dir.roads)
				directors[room.code] = new_dir
				traffic[room.code] = TrafficSim.new(TrafficPlan.for_map(room.map_id))
				_broadcast(room, NetProtocol.started(room.map_id), true)
		NetProtocol.Msg.CAR:
			_on_car(room, from, String(m["car_id"]))
		NetProtocol.Msg.MISSION_CMD:
			var dir: MissionDirector = directors.get(room.code)
			var slot := room.find_by_peer(from)
			if dir != null and slot != null:
				dir.on_command(slot.id, int(m["cmd"]), int(m["run_id"]))
				_flush_mission(room, dir, server_ms())
		NetProtocol.Msg.LEAVE:
			var slot := room.leave(from)
			_peer_room.erase(from)
			if slot != null:
				_broadcast(room, NetProtocol.event(NetProtocol.Event.PLAYER_LEFT, slot.id), true)
			_disconnect_gracefully(from)
	_flush_roster(room)


func _on_join(from: int, m: Dictionary) -> void:
	if int(m["version"]) != NetProtocol.VERSION:
		_fail(from, NetProtocol.Fail.BAD_VERSION)
		return
	var ticket := String(m["ticket"])
	if ticket != "" and lobby_url != "":
		_verify_ticket(from, m)
		return
	if not allow_direct:
		_fail(from, NetProtocol.Fail.BAD_TICKET)
		return
	var code := String(m["room_code"]).strip_edges().to_upper()
	if code == "":
		code = NetProtocol.DIRECT_ROOM
	var identity := "dev:" + String(m["identity"])
	_admit(from, identity, String(m["nickname"]), String(m["car_id"]), m["color"], code)


func _admit(peer_id: int, identity: String, nickname: String, car_id: String, color: Color, code: String) -> void:
	_connected_at.erase(peer_id)
	_verifying.erase(peer_id)
	var room: NetRoom = rooms.get(code)
	if room == null:
		if rooms.size() >= MAX_ROOMS:
			_fail(peer_id, NetProtocol.Fail.SERVER_FULL)
			return
		room = NetRoom.new(code)
		rooms[code] = room
		Log.info("net", "room %s created" % code)
	var def := VehicleRegistry.get_def(car_id)
	if def == null:
		car_id = "pico_city"
		def = VehicleRegistry.get_def(car_id)
	var top := def.top_speed_kph * TUNED_TOP if def != null else 250.0
	var nick := nickname.strip_edges().left(16)
	if nick == "":
		nick = "Player"
	var res := room.join(identity, peer_id, nick, car_id, color, top, server_ms())
	if not bool(res["ok"]):
		_fail(peer_id, int(res["fail"]))
		return
	var slot: NetRoom.Slot = res["slot"]
	var replaced: int = res["replaced_peer"]
	if replaced != 0:
		_peer_room.erase(replaced)
		_disconnect_gracefully(replaced)
	_peer_room[peer_id] = code
	var resume: bool = res["resume"]
	_send(peer_id, NetProtocol.join_ok(slot.id, code, server_ms(), room.state, resume, slot.last_state if resume else null), true)
	if room.state == NetProtocol.RoomState.DRIVING:
		_send(peer_id, NetProtocol.started(room.map_id), true)
		var dir: MissionDirector = directors.get(code)
		if dir != null:
			# Back into a running mission (GDD §16.10): current state, results if shown.
			_send(peer_id, NetProtocol.mission_state(dir.state()), true)
			if dir.run != null and dir.run.phase == Mission.Phase.RESULTS:
				_send(peer_id, NetProtocol.results(dir.run.results), true)
		if dir != null and dir.events_world != null and not dir.events_world.active.is_empty():
			var ae := dir.events_world.active
			_send(peer_id, NetProtocol.world_event(1, ae, int(ae["expires_ms"]) - server_ms()), true)
		var sim: TrafficSim = traffic.get(code)
		if sim != null and not sim.delays.is_empty():
			_send(peer_id, NetProtocol.traffic(sim.all_delays_ms()), true)
	if resume:
		_broadcast(room, NetProtocol.event(NetProtocol.Event.PLAYER_BACK, slot.id), true)
	Log.info("net", "room %s: %s %s slot %d (peer %d)" % [code, nick, "resumed" if resume else "joined", slot.id, peer_id])
	_flush_roster(room)


func _on_state(room: NetRoom, from: int, st: NetCarState) -> void:
	var res := room.on_state(from, st, server_ms())
	if bool(res.get("accepted", false)):
		var dir: MissionDirector = directors.get(room.code)
		var slot := room.find_by_peer(from)
		if dir != null and slot != null:
			dir.on_state(slot.id, res["prev"], st, bool(res["reset"]))
		return
	var correction: NetCarState = res.get("correction")
	if correction != null:
		var slot := room.find_by_peer(from)
		_send(from, NetProtocol.event(NetProtocol.Event.CORRECTION, slot.id if slot else 0, correction), true)
	if bool(res.get("kick", false)):
		Log.warn("net", "room %s: peer %d kicked after repeated violations" % [room.code, from])
		_fail(from, NetProtocol.Fail.KICKED)


func _fail(peer_id: int, reason: int) -> void:
	_connected_at.erase(peer_id)
	_verifying.erase(peer_id)
	_send(peer_id, NetProtocol.join_fail(reason), true)
	var room := _room_of(peer_id)
	if room != null:
		room.leave(peer_id)
		_peer_room.erase(peer_id)
		_flush_roster(room)
	_disconnect_gracefully(peer_id)


## ENet's plain disconnect drops queued packets (the JOIN_FAIL reason would be lost);
## disconnect_later sends everything queued first.
func _disconnect_gracefully(peer_id: int) -> void:
	if _peer == null:
		return
	var p := _peer.get_peer(peer_id)
	if p != null and p.get_state() == ENetPacketPeer.STATE_CONNECTED:
		p.peer_disconnect_later()
	elif p != null:
		_peer.disconnect_peer(peer_id)


# --- rooms -------------------------------------------------------------------

func _room_of(peer_id: int) -> NetRoom:
	if not _peer_room.has(peer_id):
		return null
	var room: NetRoom = rooms.get(_peer_room[peer_id])
	return room


func _tick_rooms(now: int) -> void:
	for code: String in rooms.keys():
		var room: NetRoom = rooms[code]
		for slot_id in room.tick(now):
			_broadcast(room, NetProtocol.event(NetProtocol.Event.PLAYER_LEFT, slot_id), true)
		_flush_roster(room)
		if room.closed:
			rooms.erase(code)
			directors.erase(code)
			traffic.erase(code)
			_mission_sent_ms.erase(code)
			Log.info("net", "room %s closed (empty for %d s)" % [code, NetProtocol.EMPTY_ROOM_CLOSE_MS / 1000])
			room_closed.emit(code)


func _flush_roster(room: NetRoom) -> void:
	if not room.roster_dirty:
		return
	room.roster_dirty = false
	_broadcast(room, NetProtocol.roster(room.state, room.host_slot, room.roster_players()), true)


func _send_snapshots(now: int) -> void:
	_snap_count += 1
	var full := _snap_count % 4 == 0
	for room: NetRoom in rooms.values():
		if room.state != NetProtocol.RoomState.DRIVING:
			continue
		for s in room.slots:
			if not s.connected():
				continue
			var entries := room.snapshot_entries(s.id, full)
			if not entries.is_empty():
				_send(s.peer_id, NetProtocol.snapshot(now, entries), false)


func _send_world(now: int) -> void:
	var t := float(now) / 1000.0
	var hours := WeatherCycle.hours(t)
	for room: NetRoom in rooms.values():
		# Each room has its own weather (seed from the room code), GDD §5.3.
		_broadcast(room, NetProtocol.world(now, hours, WeatherCycle.at(t, room.code.hash())), true)


## Traffic (GDD §9.1): NPCs stop behind players; changed delays go to the room.
func _tick_traffic(now: int, dt: float) -> void:
	for code: String in traffic.keys():
		var room: NetRoom = rooms.get(code)
		if room == null:
			traffic.erase(code)
			continue
		var sim: TrafficSim = traffic[code]
		var players: Array = []
		for s in room.slots:
			if s.connected() and s.last_state != null:
				players.append(s.last_state.position)
		sim.tick(players, float(now) / 1000.0, dt)
		var changed := sim.drain()
		if not changed.is_empty():
			_broadcast(room, NetProtocol.traffic(changed), true)


func _broadcast(room: NetRoom, bytes: PackedByteArray, reliable: bool) -> void:
	for peer_id in room.connected_peers():
		_send(peer_id, bytes, reliable)


func _send(peer_id: int, bytes: PackedByteArray, reliable: bool) -> void:
	if _peer == null or peer_id == 0:
		return
	var p := _peer.get_peer(peer_id)
	if p == null or p.get_state() != ENetPacketPeer.STATE_CONNECTED:
		return # disconnecting: ENet would complain "max channels: 0"
	tx_bytes[peer_id] = int(tx_bytes.get(peer_id, 0)) + bytes.size() + 28
	_peer.set_target_peer(peer_id)
	_peer.transfer_channel = 0
	_peer.transfer_mode = (MultiplayerPeer.TRANSFER_MODE_RELIABLE if reliable
		else MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED)
	_peer.put_packet(bytes)


# --- garage (M4) -------------------------------------------------------------

## A player switched cars. With a lobby the server asks whether the profile owns it.
func _on_car(room: NetRoom, from: int, car_id: String) -> void:
	var def := VehicleRegistry.get_def(car_id)
	var slot := room.find_by_peer(from)
	if def == null or slot == null:
		return
	var dir: MissionDirector = directors.get(room.code)
	if dir != null and dir.run != null and dir.run.member_by_slot(slot.id) != null \
			and dir.run.phase in [Mission.Phase.COUNTDOWN, Mission.Phase.RUNNING]:
		return # not in the middle of a mission
	var top := def.top_speed_kph * TUNED_TOP
	if lobby_url == "" or not slot.identity.begins_with("p:"):
		room.change_car(from, car_id, top)
		return
	var req := HTTPRequest.new()
	req.timeout = REWARD_TIMEOUT_S
	add_child(req)
	req.request_completed.connect(func(result: int, http: int, _h: PackedStringArray, raw: PackedByteArray) -> void:
		req.queue_free()
		var data: Variant = JSON.parse_string(raw.get_string_from_utf8()) if result == HTTPRequest.RESULT_SUCCESS else null
		if http == 200 and data is Dictionary and bool((data as Dictionary).get("owned", false)) and rooms.get(room.code) == room:
			room.change_car(from, car_id, top)
		else:
			Log.warn("net", "car change to %s refused for %s" % [car_id, slot.identity])
	)
	var body := JSON.stringify({"profile_id": slot.identity.substr(2), "car_id": car_id})
	if req.request(lobby_url.trim_suffix("/") + "/internal/owns",
			PackedStringArray(["Content-Type: application/json", "X-Server-Secret: " + server_secret]),
			HTTPClient.METHOD_POST, body) != OK:
		req.queue_free()


# --- missions ----------------------------------------------------------------

func _tick_missions(now: int) -> void:
	for code: String in directors.keys():
		var room: NetRoom = rooms.get(code)
		if room == null:
			directors.erase(code)
			continue
		var dir: MissionDirector = directors[code]
		dir.tick(now)
		_flush_mission(room, dir, now)


## Sends what the director produced: grid teleports, events, state, results; starts
## reward jobs.
func _flush_mission(room: NetRoom, dir: MissionDirector, now: int) -> void:
	for t: Dictionary in dir.teleports:
		var slot := room.find_slot(int(t["slot"]))
		if slot == null:
			continue
		var st := NetCarState.new()
		st.set_from_transform(t["xf"])
		room.issue_teleport(slot.id, st.position)
		_send(slot.peer_id, NetProtocol.event(NetProtocol.Event.MISSION_GRID, slot.id, st), true)
	dir.teleports.clear()
	for e: Dictionary in dir.events:
		_broadcast(room, NetProtocol.mission_event(int(e["kind"]), int(e["slot"]), int(e["cp"]), int(e["ms"])), true)
	dir.events.clear()
	var last := int(_mission_sent_ms.get(room.code, -MISSION_RESEND_MS))
	if dir.is_dirty() or now - last >= MISSION_RESEND_MS:
		dir.clear_dirty()
		_mission_sent_ms[room.code] = now
		_broadcast(room, NetProtocol.mission_state(dir.state()), true)
	if not dir.results.is_empty():
		_broadcast(room, NetProtocol.results(dir.results), true)
		Log.info("missions", "room %s: results of %s sent (outcome %d)" % [
			room.code, String(dir.results.get("mission_id", "")), int(dir.results.get("outcome", 0))])
		dir.results = {}
	for job: Dictionary in dir.reward_jobs:
		_start_reward(room.code, job)
	dir.reward_jobs.clear()
	for sr: Dictionary in dir.secret_results:
		var slot := room.find_by_identity(String(sr["identity"]))
		if slot != null and slot.connected():
			_send(slot.peer_id, NetProtocol.secret(String(sr["id"]), int(sr["credits"]), bool(sr["duplicate"]), bool(sr["saved"])), true)
	dir.secret_results.clear()
	var we := dir.events_world
	if we != null:
		for ev: Dictionary in we.spawned:
			_broadcast(room, NetProtocol.world_event(1, ev, int(ev["expires_ms"]) - server_ms()), true)
		we.spawned.clear()
		for ev: Dictionary in we.closed:
			_broadcast(room, NetProtocol.world_event(2, ev), true)
		we.closed.clear()


## Saves one player's reward: through the lobby for lobby profiles, otherwise in memory
## (Wi-Fi / direct IP: anti-farm applies, nothing is saved).
func _start_reward(code: String, job: Dictionary) -> void:
	var profile_id := String(job.get("profile_id", ""))
	if lobby_url == "" or profile_id == "":
		_reward_local(code, job)
		return
	var rep := {}
	if int(job["rep"]) > 0:
		rep[String(job["rep_type"])] = int(job["rep"])
	if int(job["coop_rep"]) > 0:
		rep["cooperation"] = int(job["coop_rep"])
	var body := {
		"profile_id": profile_id, "mission_id": job["mission_id"], "nonce": job["nonce"],
		"credits": job["credits"], "xp": job["xp"], "rep": rep, "party_id": job["party_id"],
		"completed": job["completed"], "time_ms": job["time_ms"], "km": job["km"],
		"mode": job.get("mode", ""), "quality": clampf(float(job.get("quality", 0.0)), 0.0, 1.0),
		"party": clampi(int(job.get("party", 1)), 1, 4),
	}
	_post_reward(code, job, body, 1)


func _post_reward(code: String, job: Dictionary, body: Dictionary, attempts_left: int) -> void:
	var req := HTTPRequest.new()
	req.timeout = REWARD_TIMEOUT_S
	add_child(req)
	req.request_completed.connect(func(result: int, http: int, _h: PackedStringArray, raw: PackedByteArray) -> void:
		req.queue_free()
		var data: Variant = JSON.parse_string(raw.get_string_from_utf8()) if result == HTTPRequest.RESULT_SUCCESS else null
		if http == 200 and data is Dictionary:
			_reward_finished(code, String(job["nonce"]), _lobby_result(data, job))
		elif attempts_left > 0 and (result != HTTPRequest.RESULT_SUCCESS or http >= 500):
			# Same nonce: the lobby never pays twice (GDD appendix B).
			_post_reward(code, job, body, attempts_left - 1)
		else:
			Log.warn("missions", "reward for %s not saved (http %d, result %d)" % [String(job["identity"]), http, result])
			_reward_finished(code, String(job["nonce"]), {"saved": false})
	)
	var headers := PackedStringArray(["Content-Type: application/json", "X-Server-Secret: " + server_secret])
	if req.request(lobby_url.trim_suffix("/") + "/internal/apply_reward", headers, HTTPClient.METHOD_POST,
			JSON.stringify(body)) != OK:
		req.queue_free()
		_reward_finished(code, String(job["nonce"]), {"saved": false})


static func _lobby_result(d: Dictionary, job: Dictionary) -> Dictionary:
	var applied: Dictionary = d.get("applied", {})
	var profile: Dictionary = d.get("profile", {})
	var rep: Dictionary = applied.get("rep", {})
	return {
		"saved": true, "credits": int(applied.get("credits", 0)), "xp": int(applied.get("xp", 0)),
		"rep": int(rep.get(String(job["rep_type"]), 0)), "farm": float(d.get("farm_factor", 1.0)),
		"level": int(profile.get("level", 0)), "xp_now": int(profile.get("xp", 0)),
		"xp_next": int(profile.get("xp_next", 0)), "credits_total": int(profile.get("credits", 0)),
		"level_up": bool(d.get("level_up", false)), "duplicate": bool(d.get("duplicate", false)),
		"record": bool(d.get("record", false)), "best_ms": int(d.get("best_ms", 0)),
	}


func _reward_local(code: String, job: Dictionary) -> void:
	var now_s := float(server_ms()) / 1000.0
	var identity := String(job["identity"])
	var mission_id := String(job["mission_id"])
	var factor := 1.0 if bool(job.get("secret", false)) else Rewards.farm_factor(farm.count(identity, mission_id, now_s))
	if bool(job["completed"]):
		farm.record(identity, mission_id, now_s)
	var r := Rewards.apply_factor(job, factor)
	_reward_finished(code, String(job["nonce"]), {
		"saved": false, "credits": int(r["credits"]), "xp": int(r["xp"]), "rep": int(r["rep"]), "farm": factor,
	})


func _reward_finished(code: String, nonce: String, result: Dictionary) -> void:
	var dir: MissionDirector = directors.get(code)
	if dir != null:
		dir.reward_done(nonce, result)


# --- lobby (HTTP) ------------------------------------------------------------

func _verify_ticket(peer_id: int, m: Dictionary) -> void:
	_verifying[peer_id] = true
	var req := HTTPRequest.new()
	req.timeout = 5.0
	add_child(req)
	req.request_completed.connect(_on_verified.bind(peer_id, m, req))
	var headers := PackedStringArray(["Content-Type: application/json", "X-Server-Secret: " + server_secret])
	var body := JSON.stringify({"join_ticket": String(m["ticket"])})
	if req.request(lobby_url.trim_suffix("/") + "/internal/verify", headers, HTTPClient.METHOD_POST, body) != OK:
		req.queue_free()
		_fail(peer_id, NetProtocol.Fail.BAD_TICKET)


func _on_verified(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray,
		peer_id: int, m: Dictionary, req: HTTPRequest) -> void:
	req.queue_free()
	if not _verifying.has(peer_id):
		return # peer left while we were asking
	var data: Variant = JSON.parse_string(body.get_string_from_utf8()) if result == HTTPRequest.RESULT_SUCCESS else null
	if code != 200 or not (data is Dictionary):
		Log.warn("net", "ticket rejected for peer %d (http %d, result %d)" % [peer_id, code, result])
		_fail(peer_id, NetProtocol.Fail.BAD_TICKET)
		return
	var d: Dictionary = data
	_admit(peer_id, "p:" + String(d.get("profile_id", "")), String(d.get("nickname", m["nickname"])),
		String(d.get("car_id", m["car_id"])), m["color"], String(d.get("room_code", "")).to_upper())


func _heartbeat() -> void:
	var list := []
	for room: NetRoom in rooms.values():
		list.append({"code": room.code, "players": room.connected_count()})
	var req := HTTPRequest.new()
	req.timeout = 5.0
	add_child(req)
	req.request_completed.connect(func(_r: int, c: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
		if c != 200:
			Log.warn("net", "lobby heartbeat failed (http %d)" % c)
		req.queue_free()
	)
	var headers := PackedStringArray(["Content-Type: application/json", "X-Server-Secret: " + server_secret])
	var body := JSON.stringify({"server_id": server_id, "host": public_host, "port": port, "rooms": list})
	if req.request(lobby_url.trim_suffix("/") + "/internal/heartbeat", headers, HTTPClient.METHOD_POST, body) != OK:
		req.queue_free()
