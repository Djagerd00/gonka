class_name MissionCheckpointRally
extends Mission
## Co-op Checkpoint Rally (GDD §8.2): the team shares one chain of checkpoints. A normal
## checkpoint counts when any team member drives through it; a paired one (every 3rd)
## only when every connected team member stays within `paired_radius` (25 m) of it for
## `paired_hold_s` (1.5 s) together. That is what makes the mode co-operative.

var team_next := 0
var hold_ms := 0
var _in_pair := {} # identity -> bool


func _mode_reset() -> void:
	team_next = 0
	hold_ms = 0
	_in_pair.clear()
	for m in members:
		m.next_cp = 0
		m.finished = false
		m.finish_ms = 0


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	if team_next >= def.checkpoints.size():
		return
	var cp := def.checkpoints[team_next]
	if cp.paired or not passes(prev, pos, cp.pos, cp.radius):
		return
	if not _try_credit(m, pos):
		return
	_advance()
	_emit(Ev.CHECKPOINT, m.slot_id, team_next - 1)


func _mode_tick(dt: int, connected: Array[Member]) -> void:
	if team_next >= def.checkpoints.size():
		return
	var cp := def.checkpoints[team_next]
	if not cp.paired:
		if not _in_pair.is_empty():
			_in_pair.clear()
			dirty = true
		return
	var everyone := connected.size() >= maxi(def.min_players, 2)
	var positions := {}
	for m in connected:
		var s := room.find_by_identity(m.identity)
		var inside := false
		if s != null and s.last_state != null:
			var p := s.last_state.position
			inside = passes(p, p, cp.pos, def.paired_radius)
			positions[m.identity] = p
		if bool(_in_pair.get(m.identity, false)) != inside:
			_in_pair[m.identity] = inside
			dirty = true
		everyone = everyone and inside
	var was_holding := hold_ms > 0
	hold_ms = hold_ms + dt if everyone else 0
	if was_holding != (hold_ms > 0):
		dirty = true
	if hold_ms < roundi(def.paired_hold_s * 1000.0):
		return
	hold_ms = 0
	for m in connected:
		if not _try_credit(m, positions[m.identity]):
			return # a cheater is out; the rest must gather again
	for m in connected:
		m.paired_taken += 1
	_in_pair.clear()
	_advance()
	_emit(Ev.PAIRED, 255, team_next - 1)


func _advance() -> void:
	team_next += 1
	for m in members:
		m.next_cp = team_next
	if team_next >= def.checkpoints.size():
		for m in members:
			if not m.dropped:
				m.finished = true
				m.finish_ms = elapsed_ms
	dirty = true


func _mode_success(_connected: Array[Member]) -> bool:
	return team_next >= def.checkpoints.size()


func _mode_progress(_m: Member) -> float:
	return float(team_next) / float(maxi(def.checkpoints.size(), 1))


func _mode_team_next() -> int:
	return team_next


func _mode_hold_ms() -> int:
	return hold_ms


func _mode_in_pair(m: Member) -> bool:
	return bool(_in_pair.get(m.identity, false))
