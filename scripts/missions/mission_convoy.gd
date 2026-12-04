class_name MissionConvoy
extends Mission
## Convoy (GDD §1, §8.2): two players, the first on the grid leads along the route and
## takes the checkpoints; the follower must stay within 60 m. Over 60 m counts toward a
## 15 s budget; over 100 m for 5 s in a row breaks the convoy (fail). The finish needs
## both cars there. Teamwork score = how little of the budget was used.

const GAP_WARN := 60.0
const GAP_BREAK := 100.0
const BUDGET_MS := 15000
const BREAK_MS := 5000

var team_next := 0
var over_ms := 0
var break_ms := 0
var gap := 0.0


func _mode_reset() -> void:
	team_next = 0
	over_ms = 0
	break_ms = 0
	gap = 0.0
	for m in members:
		m.next_cp = 0
		m.finished = false


func leader() -> Member:
	for m in members:
		if m.grid == 0:
			return m
	return members[0] if not members.is_empty() else null


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	if m != leader() or team_next >= def.checkpoints.size() - 1:
		return
	var cp := def.checkpoints[team_next]
	if passes(prev, pos, cp.pos, cp.radius) and _try_credit(m, pos):
		team_next += 1
		for o in members:
			o.next_cp = team_next
		dirty = true
		_emit(Ev.CHECKPOINT, m.slot_id, team_next - 1)


func _mode_tick(dt: int, connected: Array[Member]) -> void:
	if connected.size() < 2:
		return
	var a := room.find_by_identity(connected[0].identity)
	var b := room.find_by_identity(connected[1].identity)
	if a == null or b == null or a.last_state == null or b.last_state == null:
		return
	var new_gap := a.last_state.position.distance_to(b.last_state.position)
	if absf(new_gap - gap) > 5.0:
		dirty = true
	gap = new_gap
	if gap > GAP_WARN:
		if over_ms == 0 or over_ms % 3000 < dt:
			_emit(Ev.CONVOY_WARN, 255, roundi(gap))
		over_ms += dt
	break_ms = break_ms + dt if gap > GAP_BREAK else 0
	if break_ms >= BREAK_MS or over_ms > BUDGET_MS:
		_finish(Outcome.FAIL_TEAM)
		return
	# Finish: both cars inside the last checkpoint.
	if team_next == def.checkpoints.size() - 1:
		var cp := def.checkpoints[team_next]
		if passes(a.last_state.position, a.last_state.position, cp.pos, cp.radius) \
				and passes(b.last_state.position, b.last_state.position, cp.pos, cp.radius):
			for o in connected:
				if not _try_credit(o, room.find_by_identity(o.identity).last_state.position):
					return
			team_next += 1
			for o in members:
				o.next_cp = team_next
				o.finished = true
				o.finish_ms = elapsed_ms
			dirty = true


func _mode_success(_connected: Array[Member]) -> bool:
	return team_next >= def.checkpoints.size()


func _mode_progress(_m: Member) -> float:
	return float(team_next) / float(maxi(def.checkpoints.size(), 1))


func _mode_team_next() -> int:
	return team_next


## For the HUD: the gap in metres in the "cargo" byte (255 = n/a).
func _mode_cargo(_m: Member) -> int:
	return clampi(roundi(gap), 0, 254)


func scores_of(m: Member) -> Dictionary:
	var s := super.scores_of(m)
	s["teamwork"] = clampf(1.2 - float(over_ms) / float(BUDGET_MS), 0.0, 1.2)
	return s
