class_name NetCarSync
extends Node
## Puts the online session into the driving world: sends the local car state at
## 20 Hz, draws the other players' cars from interpolated snapshots, applies a soft
## push when cars overlap (GDD §3: no rigid-body contact between players), handles
## server corrections and reports partner distance / connection state to the HUD.

## The server put our car on a mission start grid.
signal grid_teleported

const SEND_INTERVAL := 1.0 / float(NetProtocol.STATE_HZ)
## Cars are treated as circles of this radius for the soft push.
const PUSH_RADIUS := 1.3
const PUSH_STIFFNESS := 12000.0 # N per metre of overlap
const PUSH_MAX_HEIGHT := 2.0

var net: NetClient
var car: CarController
var hud: Hud
var remote_cars := {} # slot -> RemoteCar

var _acc := 0.0
var _teleport_pending := true # the first state after spawn is a teleport
## Physics frames to skip after a teleport: the new transform is applied inside the next
## physics step, and a TELEPORT state with the old position would look like a cheat.
var _teleport_wait := 0


func setup(p_net: NetClient, p_car: CarController, p_hud: Hud) -> void:
	net = p_net
	car = p_car
	hud = p_hud
	attach_car(car)
	net.event_received.connect(_on_event)
	net.connection_lost.connect(func() -> void: Events.toast.emit(tr("NET_LOST")))
	net.reconnected.connect(func() -> void:
		Events.toast.emit(tr("NET_BACK"))
		_teleport_pending = true
	)
	net.roster_changed.connect(_on_roster_changed)


func _physics_process(delta: float) -> void:
	if net == null or car == null or not is_instance_valid(car):
		return
	_acc += delta
	if _teleport_wait > 0:
		_teleport_wait -= 1
	elif _acc >= SEND_INTERVAL:
		_acc = fmod(_acc, SEND_INTERVAL)
		net.send_state(build_state(car, _teleport_pending))
		_teleport_pending = false
	_apply_soft_push()


func _process(delta: float) -> void:
	if net == null:
		return
	var rt := net.render_time_ms()
	for s: int in net.remote.keys():
		var interp: NetInterpolator = net.remote[s]
		var rc: RemoteCar = remote_cars.get(s)
		if rc == null:
			rc = _spawn_remote(s)
			if rc == null:
				continue
		rc.apply(interp.sample(rt), bool(net.ghosts.get(s, false)), delta)
		interp.trim(rt)
	for s: int in remote_cars.keys():
		if not net.remote.has(s):
			(remote_cars[s] as RemoteCar).queue_free()
			remote_cars.erase(s)
	_update_hud()


static func build_state(c: CarController, teleport: bool) -> NetCarState:
	var st := NetCarState.new()
	st.set_from_transform(c.global_transform)
	st.speed_kmh = c.speed_kmh
	st.steer = c.input.steer if c.input != null else 0.0
	var f := 0
	if c.input != null and c.input.throttle > 0.05:
		f |= NetProtocol.Flag.THROTTLE
	if c.input != null and c.input.brake > 0.05:
		f |= NetProtocol.Flag.BRAKE
	if c.nitro_active:
		f |= NetProtocol.Flag.NITRO
	if c.is_drifting:
		f |= NetProtocol.Flag.DRIFT
	if c.grounded_wheels > 0:
		f |= NetProtocol.Flag.GROUNDED
	if c.forward_speed < -0.1:
		f |= NetProtocol.Flag.REVERSE
	if teleport:
		f |= NetProtocol.Flag.TELEPORT
	st.flags = f
	return st


## Follows a (new) local car: teleports are reported to the server as such.
func attach_car(c: CarController) -> void:
	car = c
	car.teleported.connect(func() -> void:
		_teleport_pending = true
		_teleport_wait = 2
	)
	_teleport_pending = true
	_teleport_wait = 2


func _spawn_remote(s: int) -> RemoteCar:
	var p := net.player(s)
	if p.is_empty():
		return null # roster not received yet
	var def := VehicleRegistry.get_def(String(p.get("car_id", "")))
	if def == null:
		def = VehicleRegistry.get_def("pico_city")
	if def == null:
		return null
	var rc := RemoteCar.new()
	rc.setup(s, def, p.get("color", Color.WHITE), String(p.get("nickname", "")))
	rc.set_meta("car_id", def.id)
	get_parent().add_child(rc)
	remote_cars[s] = rc
	return rc


func _apply_soft_push() -> void:
	var me := car.global_position
	var total := Vector3.ZERO
	for rc: RemoteCar in remote_cars.values():
		if not rc.visible or rc.ghost:
			continue
		var d := me - rc.global_position
		if absf(d.y) > PUSH_MAX_HEIGHT:
			continue
		d.y = 0.0
		var dist := d.length()
		var overlap := PUSH_RADIUS * 2.0 - dist
		if overlap <= 0.0:
			continue
		var dir := d / dist if dist > 0.01 else -car.global_transform.basis.x
		total += dir * overlap * PUSH_STIFFNESS
	if total != Vector3.ZERO:
		car.apply_central_force(total)


func _on_event(event: int, slot: int, st: NetCarState) -> void:
	match event:
		NetProtocol.Event.CORRECTION:
			if slot == net.slot and st != null:
				Log.warn("net", "server correction: back to %s" % str(st.position))
				car.teleport(Transform3D(st.basis(), st.position + Vector3.UP * 0.5))
		NetProtocol.Event.MISSION_GRID:
			if slot == net.slot and st != null:
				# Start grid: the position already includes the lift above the road.
				car.teleport(Transform3D(Basis.from_euler(Vector3(0.0, st.yaw, 0.0)), st.position))
				grid_teleported.emit()
		NetProtocol.Event.PLAYER_LOST:
			Events.toast.emit(tr("NET_PLAYER_LOST") % _nick(slot))
		NetProtocol.Event.PLAYER_BACK:
			Events.toast.emit(tr("NET_PLAYER_BACK") % _nick(slot))
		NetProtocol.Event.PLAYER_LEFT:
			Events.toast.emit(tr("NET_PLAYER_LEFT") % _nick(slot))


func _on_roster_changed() -> void:
	for s: int in remote_cars.keys():
		var p := net.player(s)
		# Gone, or changed the car in the garage (M4): rebuilt on the next snapshot.
		if p.is_empty() or String(p.get("car_id", "")) != String((remote_cars[s] as RemoteCar).get_meta("car_id", "")):
			(remote_cars[s] as RemoteCar).queue_free()
			remote_cars.erase(s)


func _nick(slot: int) -> String:
	var p := net.player(slot)
	return String(p.get("nickname", "?"))


func _update_hud() -> void:
	if hud == null:
		return
	var best: RemoteCar = null
	var best_d := INF
	for rc: RemoteCar in remote_cars.values():
		if not rc.visible:
			continue
		var d := rc.global_position.distance_to(car.global_position)
		if d < best_d:
			best_d = d
			best = rc
	var partner := ""
	if best != null:
		partner = tr("HUD_PARTNER") % [best.nickname, best_d]
	elif net.players.size() <= 1:
		partner = tr("HUD_ALONE") % net.room_code
	var link := ""
	if net.status == NetClient.Status.RECONNECTING:
		link = tr("HUD_RECONNECTING")
	elif net.rtt_ms > 0.0:
		link = tr("HUD_PING") % net.rtt_ms
	hud.set_net_info(partner, link)
