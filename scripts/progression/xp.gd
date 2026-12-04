class_name Xp
extends RefCounted
## Levels (GDD §10.1): xp_to_next(L) = 100 + 80 (L-1) + 12 (L-1)^2, max level 30.
## The lobby keeps the authoritative copy (server/lobby/service.py); this one is for
## the client HUD and for servers without a lobby.

const MAX_LEVEL := 30


static func to_next(level: int) -> int:
	var l := maxi(level, 1) - 1
	return 100 + 80 * l + 12 * l * l


## Adds `gained` XP to (level, xp-in-level). Returns {"level", "xp", "xp_next", "level_up"}.
static func add(level: int, xp: int, gained: int) -> Dictionary:
	var lv := clampi(level, 1, MAX_LEVEL)
	var cur := maxi(xp, 0) + maxi(gained, 0)
	var start := lv
	while lv < MAX_LEVEL and cur >= to_next(lv):
		cur -= to_next(lv)
		lv += 1
	return {"level": lv, "xp": cur, "xp_next": to_next(lv), "level_up": lv > start}
