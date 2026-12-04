class_name TrafficSim
extends RefCounted
## The authority for traffic delays (server per room, or the client offline): an NPC
## whose lane is blocked by a player car 15 m ahead stops (its delay grows) until the
## way is clear (GDD §9.1 "торможение при препятствии"). Only NPCs within 200 m of a
## player are checked. Delays that changed are reported for the TRAFFIC message.

var plan: TrafficPlan
var delays := {} # npc id -> seconds
var changed := {} # npc id -> true since the last drain
var _last_sent := {} # npc id -> delay last reported


func _init(p_plan: TrafficPlan) -> void:
	plan = p_plan


func delay(id: int) -> float:
	return float(delays.get(id, 0.0))


## players: Array of Vector3 (positions of the cars); t: traffic clock (s); dt: step (s).
func tick(players: Array, t: float, dt: float) -> void:
	if players.is_empty():
		return
	var radius := float(plan.cfg.get("active_radius", 200))
	var ahead := float(plan.cfg.get("look_ahead", 15))
	for n in plan.npcs:
		var xf := plan.transform_at(n, t, delay(n.id))
		var near := false
		var blocked := false
		for p: Vector3 in players:
			var rel := p - xf.origin
			var dist := rel.length()
			if dist < radius:
				near = true
			if dist > ahead + n.length:
				continue
			var fwd := -xf.basis.z
			var along := rel.dot(fwd)
			var side := absf(rel.dot(xf.basis.x))
			if along > 0.0 and along < ahead + n.length * 0.5 and side < 2.6:
				blocked = true
		if near and blocked:
			delays[n.id] = delay(n.id) + dt
			if absf(delay(n.id) - float(_last_sent.get(n.id, 0.0))) >= 0.5:
				changed[n.id] = true
		elif delays.has(n.id) and absf(delay(n.id) - float(_last_sent.get(n.id, 0.0))) > 0.001:
			changed[n.id] = true # the way is clear again: send the final delay


## Delays to send: {id: delay_ms}; clears the change list.
func drain() -> Dictionary:
	var out := {}
	for id: int in changed:
		out[id] = roundi(delay(id) * 1000.0)
		_last_sent[id] = delay(id)
	changed.clear()
	return out


func all_delays_ms() -> Dictionary:
	var out := {}
	for id: int in delays:
		out[id] = roundi(float(delays[id]) * 1000.0)
	return out


func apply(delays_ms: Dictionary) -> void:
	for id: int in delays_ms:
		delays[id] = float(delays_ms[id]) / 1000.0
