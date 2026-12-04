extends "res://tests/base_test.gd"
## GDD §14 "Награды": formulas of §8.3, anti-farm, edge values; levels of §10.1.


func _def(difficulty: int = 1) -> MissionDef:
	var d := MissionDef.new()
	d.id = "unit"
	d.difficulty = difficulty
	d.base_credits = 700
	d.base_xp = 120
	d.base_rep = 30
	d.rep_type = "rally"
	d.gold_time_s = 170.0
	d.time_limit_s = 240.0
	return d


func test_party_bonus_and_time_score() -> void:
	check_eq(Rewards.party_bonus(1), 1.0, "solo")
	check_eq(Rewards.party_bonus(2), 1.15, "two")
	check_eq(Rewards.party_bonus(3), 1.25, "three")
	check_eq(Rewards.party_bonus(4), 1.25, "four")
	check_eq(Rewards.time_score(100.0, 170.0, 240.0), 1.0, "under gold")
	check_eq(Rewards.time_score(170.0, 170.0, 240.0), 1.0, "at gold")
	check_near(Rewards.time_score(205.0, 170.0, 240.0), 0.75, 1e-6, "half way")
	check_eq(Rewards.time_score(240.0, 170.0, 240.0), 0.5, "at limit")
	check_eq(Rewards.time_score(999.0, 170.0, 240.0), 0.5, "never below 0.5")


func test_quality_is_clamped() -> void:
	check_eq(Rewards.quality(0.0, 0.0, 0.0, 0.0), Rewards.QUALITY_MIN, "floor 0.3")
	check_near(Rewards.quality(1.0, 1.0, 1.0, 1.0), 1.0, 1e-6, "perfect = 1.0")
	check_near(Rewards.quality(1.0, 1.0, 1.2, 1.0), 1.04, 1e-6, "teamwork bonus above 1")
	check(Rewards.quality(9.0, 9.0, 9.0, 9.0) <= Rewards.QUALITY_MAX, "cap 1.2")
	check_eq(Rewards.care_score(0), 1.0, "no respawns")
	check_eq(Rewards.care_score(10), 0.0, "care never negative")
	check_eq(Rewards.route_score(0.0), 1.0, "on the road")
	check_eq(Rewards.route_score(1.0), 0.0, "route never negative")
	check_eq(Rewards.teamwork_score(1, 0.0, 0.0), Rewards.SOLO_TEAMWORK, "solo neutral")
	check_near(Rewards.teamwork_score(2, 1.0, 1.0), 1.2, 1e-6, "together + all paired = 1.2")


func test_reward_formula_matches_gdd() -> void:
	# Appendix A rally: base 700 Cr / 120 XP, difficulty 2, two players, quality 0.9.
	var r := Rewards.compute(_def(2), 0.9, 2, true, 1.0)
	check_eq(int(r["credits"]), roundi(700.0 * 1.25 * 0.9 * 1.15), "credits = base*(1+0.25*(d-1))*q*party")
	check_eq(int(r["xp"]), roundi(120.0 * 1.2 * 0.9), "xp = base*(1+0.2*(d-1))*q")
	check_eq(int(r["rep"]), 27, "rep = base_rep*q")
	check_eq(int(r["coop_rep"]), 27, "Cooperation rep for a party")
	var solo := Rewards.compute(_def(1), 1.0, 1, true, 1.0)
	check_eq(int(solo["credits"]), 700, "difficulty 1, solo, perfect")
	check_eq(int(solo["coop_rep"]), 0, "no Cooperation rep alone")
	var hard := Rewards.compute(_def(5), 1.2, 4, true, 1.0)
	check_eq(int(hard["credits"]), roundi(700.0 * 2.0 * 1.2 * 1.25), "max difficulty, max quality, four players")


func test_failure_gives_partial_xp_only() -> void:
	var r := Rewards.compute(_def(3), 1.0, 2, false, 0.5)
	check_eq(int(r["credits"]), 0, "no credits for a failure")
	check_eq(int(r["xp"]), roundi(120.0 * Rewards.FAIL_XP_SHARE * 0.5), "partial XP by progress")
	check_eq(int(r["rep"]), 0, "no reputation")
	check_eq(int(Rewards.compute(_def(), 1.0, 2, false, 0.0)["xp"]), 0, "nothing for zero progress")


func test_anti_farm() -> void:
	check_eq(Rewards.farm_factor(0), 1.0, "first run")
	check_eq(Rewards.farm_factor(1), 0.5, "second within 30 min")
	check_eq(Rewards.farm_factor(2), 0.25, "third")
	check_eq(Rewards.farm_factor(9), 0.25, "and so on")
	var f := Rewards.FarmTracker.new()
	check_eq(f.count("p:a", "m", 0.0), 0, "empty")
	f.record("p:a", "m", 0.0)
	f.record("p:a", "m", 600.0)
	check_eq(f.count("p:a", "m", 700.0), 2, "two runs in the window")
	check_eq(f.count("p:b", "m", 700.0), 0, "per player")
	check_eq(f.count("p:a", "other", 700.0), 0, "per mission")
	check_eq(f.count("p:a", "m", 1900.0), 1, "the first run left the 30-minute window")
	check_eq(f.count("p:a", "m", 2500.0), 0, "reset after 30 minutes")
	var halved := Rewards.apply_factor({"credits": 805, "xp": 129, "rep": 27, "coop_rep": 27}, 0.5)
	check_eq(int(halved["credits"]), 403, "factor applied to credits")
	check_eq(int(halved["xp"]), 65, "and xp")


func test_levels() -> void:
	check_eq(Xp.to_next(1), 100, "L1 -> 2")
	check_eq(Xp.to_next(2), 192, "L2 -> 3")
	check_eq(Xp.to_next(3), 308, "L3 -> 4")
	var a := Xp.add(1, 90, 20)
	check(int(a["level"]) == 2 and int(a["xp"]) == 10 and bool(a["level_up"]), "level up with carry")
	var b := Xp.add(1, 0, 100 + 192 + 5)
	check(int(b["level"]) == 3 and int(b["xp"]) == 5, "two levels at once")
	var c := Xp.add(Xp.MAX_LEVEL, 0, 100000)
	check(int(c["level"]) == Xp.MAX_LEVEL and not bool(c["level_up"]), "level 30 is the cap")
	check_eq(int(Xp.add(1, 0, -50)["xp"]), 0, "negative gains ignored")
