class_name Rewards
extends RefCounted
## Mission reward formulas (GDD §8.3). Only the server calls these; the lobby applies
## the anti-farm factor again from its own history (server/lobby/service.py, same
## constants) because it is the only place that sees every server and restart.

const QUALITY_MIN := 0.3
const QUALITY_MAX := 1.2
## Anti-farm (GDD §8.3): repeats of one mission within 30 min pay x0.5, then x0.25.
const FARM_WINDOW_S := 1800.0
const FARM_FACTORS: Array[float] = [1.0, 0.5, 0.25]
## Solo runs have no partner to stay close to; neutral teamwork score (DECISIONS №33).
const SOLO_TEAMWORK := 0.7
## Failed runs give no credits, only part of the XP ("частичный опыт", GDD §8.1).
const FAIL_XP_SHARE := 0.25
## Care score until damage exists (M9): every respawn on the road costs 15 %.
const CARE_PER_RESET := 0.15
## Route score: share of the run spent off the road counts double.
const OFFROAD_WEIGHT := 1.5


static func party_bonus(party_size: int) -> float:
	if party_size >= 3:
		return 1.25
	if party_size == 2:
		return 1.15
	return 1.0


## 1.0 at or below the gold time, 0.5 at the time limit, linear in between.
static func time_score(time_s: float, gold_s: float, limit_s: float) -> float:
	if time_s <= gold_s:
		return 1.0
	if limit_s <= gold_s:
		return 0.5
	return clampf(1.0 - 0.5 * (time_s - gold_s) / (limit_s - gold_s), 0.5, 1.0)


static func care_score(resets: int) -> float:
	return clampf(1.0 - CARE_PER_RESET * float(resets), 0.0, 1.0)


## near_fraction: share of the run within 40 m of a partner; paired_fraction: share of
## paired checkpoints taken. Solo -> SOLO_TEAMWORK.
static func teamwork_score(party_size: int, near_fraction: float, paired_fraction: float) -> float:
	if party_size < 2:
		return SOLO_TEAMWORK
	return clampf(near_fraction + 0.2 * paired_fraction, 0.0, 1.2)


static func route_score(offroad_fraction: float) -> float:
	return clampf(1.0 - OFFROAD_WEIGHT * offroad_fraction, 0.0, 1.0)


static func quality(time_s: float, care: float, teamwork: float, route: float) -> float:
	return clampf(0.4 * time_s + 0.2 * care + 0.2 * teamwork + 0.2 * route, QUALITY_MIN, QUALITY_MAX)


## Base reward of one player before the anti-farm factor:
## {"credits": int, "xp": int, "rep": int, "rep_type": String, "coop_rep": int}.
static func compute(def: MissionDef, q: float, party_size: int, success: bool, progress: float) -> Dictionary:
	if not success:
		var xp_fail := float(def.base_xp) * FAIL_XP_SHARE * clampf(progress, 0.0, 1.0)
		return {"credits": 0, "xp": roundi(xp_fail), "rep": 0, "rep_type": def.rep_type, "coop_rep": 0}
	var diff := float(def.difficulty - 1)
	var credits := float(def.base_credits) * (1.0 + 0.25 * diff) * q * party_bonus(party_size)
	var xp := float(def.base_xp) * (1.0 + 0.2 * diff) * q
	var rep := roundi(float(def.base_rep) * q)
	return {
		"credits": roundi(credits), "xp": roundi(xp), "rep": rep, "rep_type": def.rep_type,
		"coop_rep": rep if party_size >= 2 else 0,
	}


## Anti-farm factor from the number of rewarded completions in the last 30 minutes.
static func farm_factor(recent_completions: int) -> float:
	return FARM_FACTORS[clampi(recent_completions, 0, FARM_FACTORS.size() - 1)]


static func apply_factor(reward: Dictionary, factor: float) -> Dictionary:
	var out := reward.duplicate()
	for key in ["credits", "xp", "rep", "coop_rep"]:
		out[key] = roundi(float(reward.get(key, 0)) * factor)
	return out


## Anti-farm memory for servers without a lobby (Wi-Fi / direct IP). Per identity and
## mission, sliding 30-minute window, in seconds of the server clock.
class FarmTracker:
	var _history := {} # "identity|mission" -> Array[float] completion times (s)

	func count(identity: String, mission_id: String, now_s: float) -> int:
		var key := identity + "|" + mission_id
		var kept: Array = []
		for t: float in _history.get(key, []):
			if now_s - t < FARM_WINDOW_S:
				kept.append(t)
		_history[key] = kept
		return kept.size()

	func record(identity: String, mission_id: String, now_s: float) -> void:
		var key := identity + "|" + mission_id
		if not _history.has(key):
			_history[key] = []
		(_history[key] as Array).append(now_s)
