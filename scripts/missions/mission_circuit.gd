class_name MissionCircuit
extends MissionSprint
## Circuit (GDD §8.2): several laps of a closed track; MissionDef repeats the lap's
## checkpoints `laps` times. Everyone races on their own; the results rank the players
## by finishing time. NPC racers join in M7 (docs/CUTS.md).


func _mode_on_state(m: Member, prev: Vector3, pos: Vector3) -> void:
	var before := m.next_cp
	super._mode_on_state(m, prev, pos)
	if def.lap_size > 0 and m.next_cp != before and m.next_cp % def.lap_size == 0 and not m.finished:
		_emit(Ev.LAP, m.slot_id, floori(float(m.next_cp) / float(def.lap_size)))


func _mode_place(m: Member) -> int:
	if not m.finished:
		return 0
	var place := 1
	for o in members:
		if o != m and o.finished and o.finish_ms < m.finish_ms:
			place += 1
	return place
