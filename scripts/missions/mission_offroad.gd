class_name MissionOffroad
extends MissionSprint
## Offroad Challenge (GDD §8.2): checkpoints across rough ground; leaving the road is the
## point, so the route score does not punish it. Rating = time, errors (respawns) and
## care, like the GDD says.


func _mode_route(_m: Member, _offroad_fraction: float) -> float:
	return 1.0
