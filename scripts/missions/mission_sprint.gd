class_name MissionSprint
extends Mission
## Sprint A→B (GDD §8.2): every player drives the checkpoints in order on their own;
## the run succeeds when every team member who is still connected has finished.
## A partner who lost the connection does not block the others (they get partial XP).


func _mode_reset() -> void:
	for m in members:
		m.next_cp = 0
		m.finished = false
		m.finish_ms = 0


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	if m.finished or m.next_cp >= def.checkpoints.size():
		return
	var cp := def.checkpoints[m.next_cp]
	if not passes(prev, pos, cp.pos, cp.radius):
		return
	if not _try_credit(m, pos):
		return
	var index := m.next_cp
	m.next_cp += 1
	dirty = true
	if m.next_cp >= def.checkpoints.size():
		m.finished = true
		m.finish_ms = elapsed_ms
		_emit(Ev.FINISHED, m.slot_id, index)
	else:
		_emit(Ev.CHECKPOINT, m.slot_id, index)


func _mode_success(connected: Array[Member]) -> bool:
	if connected.is_empty():
		return false
	for m in connected:
		if not m.finished:
			return false
	return true
