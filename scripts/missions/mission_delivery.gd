class_name MissionDelivery
extends MissionSprint
## Delivery (GDD §8.2): every player carries a cargo along the route to the destination
## (the last checkpoint). The server watches each car's speed from its accepted
## positions: a sudden drop (a crash) costs integrity, more for fragile cargo; big cargo
## also suffers above 100 km/h; a respawn costs 25. Integrity 0 = cargo broken, the
## player is out (GDD: "груз разбит"). Care score = integrity.

const IMPACT_KMH := 15.0 # speed drop within one state that counts as a hit
const IMPACT_WINDOW_MS := 250
const IMPACT_COST := 1.2 # integrity per km/h above the threshold, x sensitivity
const RESET_COST := 25.0
const OVERSPEED_COST := 4.0 # integrity per second above the cargo speed limit, x sensitivity


func _mode_reset() -> void:
	super._mode_reset()
	for m in members:
		m.extra = {"integrity": 100.0, "last_ms": -1, "last_v": 0.0, "resets": 0, "broken": false}


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	_cargo_check(m, prev, pos)
	if bool(m.extra.get("broken", false)):
		return
	super._mode_on_state(m, prev, pos)


func _cargo_check(m: Member, prev: Vector3, pos: Vector3) -> void:
	if m.finished or bool(m.extra.get("broken", false)):
		return
	var info := def.cargo_info()
	var sens := float(info["sensitivity"])
	var integrity := float(m.extra.get("integrity", 100.0))
	if m.resets > int(m.extra.get("resets", 0)):
		m.extra["resets"] = m.resets
		integrity -= RESET_COST
		m.extra["last_ms"] = -1
	var last_ms := int(m.extra.get("last_ms", -1))
	var dt_ms := elapsed_ms - last_ms
	if last_ms >= 0 and dt_ms > 0:
		var v := prev.distance_to(pos) / (float(dt_ms) / 1000.0)
		var drop := (float(m.extra.get("last_v", 0.0)) - v) * 3.6
		if dt_ms <= IMPACT_WINDOW_MS and drop > IMPACT_KMH:
			integrity -= (drop - IMPACT_KMH) * IMPACT_COST * sens
			dirty = true
		var max_kmh := float(info["max_kmh"])
		if max_kmh > 0.0 and v * 3.6 > max_kmh + 5.0:
			integrity -= OVERSPEED_COST * sens * float(dt_ms) / 1000.0
		m.extra["last_v"] = v
	if dt_ms > 0 or last_ms < 0:
		m.extra["last_ms"] = elapsed_ms
	var before := roundi(float(m.extra.get("integrity", 100.0)))
	integrity = clampf(integrity, 0.0, 100.0)
	m.extra["integrity"] = integrity
	if roundi(integrity) != before:
		dirty = true
	if integrity <= 0.0:
		m.extra["broken"] = true
		_emit(Ev.CARGO_BROKEN, m.slot_id, 0)
		_drop(m)


func _mode_care(m: Member) -> float:
	return clampf(float(m.extra.get("integrity", 100.0)) / 100.0, 0.0, 1.0)


func _mode_cargo(m: Member) -> int:
	return roundi(float(m.extra.get("integrity", 100.0)))
