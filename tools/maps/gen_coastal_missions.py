"""Writes the zone A missions data/missions/coastal_*.json (M4). Run after gen_coastal.py.

Routes are lists of (road, from_d, to_d, step) pieces; checkpoints are spread along them.
Gold time assumes ~22 m/s average (Pico City on these roads) plus the paired stops;
the limit is gold x 1.8. Rewards follow GDD §10.2 for ~1-3 minute missions.
"""
import json, os

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
OUT = os.path.join(ROOT, "data", "missions")


def route(pieces, paired_every=0, radius=12):
    cps, length = [], 0.0
    for road, a, b, step in pieces:
        n = max(1, round(abs(b - a) / step))
        for k in range(1, n + 1):
            cps.append({"road": road, "d": round(a + (b - a) * k / n, 1), "radius": radius})
        length += abs(b - a)
    if paired_every:
        for i, c in enumerate(cps):
            c["paired"] = (i + 1) % paired_every == 0
    return cps, length


def mission(mid, mtype, name, start, pieces, players, difficulty, credits, xp, rep, rep_type,
            paired_every=0, speed=22.0, extra=None, laps=1, gold=None):
    cps, length = route(pieces, paired_every)
    paired = sum(1 for c in cps if c.get("paired"))
    gold = gold or round(length * laps / speed + paired * 5 + 3)
    m = {
        "id": mid, "type": mtype, "map": "region", "zone": "coastal", "name_key": name,
        "min_players": players[0], "max_players": players[1], "difficulty": difficulty,
        "time_limit_s": round(gold * 1.8), "gold_time_s": gold,
        "start": dict(start, radius=16),
        "checkpoints": cps,
        "rewards": {"base_credits": credits, "base_xp": xp, "base_rep": rep, "rep_type": rep_type},
    }
    if laps > 1:
        m["laps"] = laps
    if paired_every:
        m["paired_radius"], m["paired_hold_s"] = 25, 1.5
    if extra:
        m.update(extra)
    with open(os.path.join(OUT, mid + ".json"), "w") as f:
        json.dump(m, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print(f"{mid:24s} {len(cps) * laps:3d} cps  {length * laps:6.0f} m  gold {gold:4d} s  limit {m['time_limit_s']} s")


def main():
    mission("coastal_sprint_01", "sprint", "MISSION_COASTAL_SPRINT_01", {"road": "coast_hwy", "d": 80},
            [("coast_hwy", 80, 1223, 160), ("circuit_access", 0, 282, 95)], (1, 4), 1, 260, 70, 18, "street")
    mission("coastal_sprint_02", "sprint", "MISSION_COASTAL_SPRINT_02", {"road": "hill_road", "d": 200},
            [("hill_road", 200, 1511, 145), ("coast_hwy", 0, 420, 140)], (1, 4), 2, 260, 80, 20, "street", speed=20.0)
    mission("coastal_rally_01", "checkpoint_rally", "MISSION_COASTAL_RALLY_01", {"road": "town_loop", "d": 200},
            [("town_loop", 200, 1340, 95)], (2, 4), 2, 320, 110, 28, "rally", paired_every=3, speed=18.0)
    mission("coastal_rally_02", "checkpoint_rally", "MISSION_COASTAL_RALLY_02", {"road": "circuit", "d": 520},
            [("circuit", 520, 2050, 128)], (2, 4), 3, 330, 120, 30, "rally", paired_every=3, speed=24.0)
    mission("coastal_delivery_01", "delivery", "MISSION_COASTAL_DELIVERY_01", {"road": "harbor_st", "d": 95, "reverse": True},
            [("harbor_st", 95, 5, 90), ("town_loop", 16, 443, 140), ("hill_road", 0, 600, 150)], (1, 4), 2, 300, 90, 22,
            "delivery", speed=21.0, extra={"cargo": "urgent"})
    mission("coastal_delivery_02", "delivery", "MISSION_COASTAL_DELIVERY_02", {"road": "town_loop", "d": 720},
            [("town_loop", 720, 855, 135), ("harbor_st", 0, 40, 40), ("coast_hwy", 662, 1223, 140),
             ("circuit_access", 0, 282, 141)], (1, 4), 2, 300, 90, 22, "delivery", speed=17.0, extra={"cargo": "fragile"})
    mission("coastal_delivery_03", "delivery", "MISSION_COASTAL_DELIVERY_03", {"road": "town_loop", "d": 120},
            [("town_loop", 120, 443, 108), ("hill_road", 0, 250, 125)], (1, 4), 1, 240, 70, 18, "delivery",
            speed=16.0, extra={"cargo": "big"})
    mission("coastal_circuit_01", "circuit", "MISSION_COASTAL_CIRCUIT_01", {"road": "circuit", "d": 60},
            [("circuit", 60, 1078, 102)], (1, 4), 2, 300, 100, 25, "street", speed=25.0, laps=3,
            extra={"params": {"npc_racers": 4, "road": "circuit", "start_d": 60, "racer_top_kmh": 150}})


if __name__ == "__main__":
    main()
