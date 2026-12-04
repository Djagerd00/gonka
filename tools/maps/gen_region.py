"""Generates data/maps/region.json — the whole region of GDD §5.1 (M6): zone A Coastal
(from gen_coastal.py, same coordinates) + zone B Wild Forest + zone C Mountain Pass,
west to east, linked by the coast highway and the mountain pass.

Run: python3 tools/maps/gen_region.py   (prints road lengths, radii, grades)
"""
import json, math, os, random, sys

HERE = os.path.dirname(__file__)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "sim"))
import gen_coastal as A  # noqa: E402
from track_check import analyse, build  # noqa: E402

ROOT = os.path.join(HERE, "..", "..")
FOREST_X = 830.0   # zone B starts here (level 3, GDD §10.1)
MOUNTAIN_X = 2330.0  # zone C (level 8)

FOREST_ROADS = [
    {"id": "forest_spur", "closed": False, "width": 8.0, "surface": "gravel", "speed_limit": 60, "layer": 1,
     "points": [[1380, 17, -70], [1366, 19, -140], [1330, 21, -200], [1300, 22, -240]]},
    {"id": "forest_loop", "closed": True, "width": 8.0, "surface": "gravel", "speed_limit": 0, "layer": 0,
     "points": [[1300, 22, -240], [1460, 24, -250], [1560, 26, -300], [1600, 28, -400], [1560, 30, -500],
                [1440, 31, -545], [1320, 29, -525], [1240, 26, -460], [1200, 24, -380], [1230, 22, -300]]},
    {"id": "logging_track", "closed": False, "width": 7.0, "surface": "dirt", "speed_limit": 50, "layer": 1,
     "points": [[1100, 11, -66], [1130, 9, 0], [1190, 7, 70], [1310, 6, 118], [1460, 7, 110], [1580, 9, 60],
                [1650, 14, -20], [1664, 20, -90], [1662, 24, -130]]},
]
MOUNTAIN_ROADS = [
    {"id": "mountain_pass", "closed": False, "width": 9.0, "surface": "asphalt", "speed_limit": 70, "layer": 0,
     "points": [[2340, 50, -320], [2460, 57, -350], [2570, 64, -400], [2600, 70, -480], [2560, 76, -560],
                [2640, 82, -620], [2760, 88, -620], [2860, 94, -570], [2960, 100, -530], [3080, 106, -540]]},
    {"id": "summit_road", "closed": False, "width": 9.0, "surface": "snow", "speed_limit": 60, "layer": 1,
     "points": [[3080, 106, -540], [3200, 112, -590], [3320, 116, -620], [3440, 113, -590], [3540, 108, -510],
                [3600, 102, -410], [3640, 96, -300], [3700, 90, -190]]},
    {"id": "ice_spur", "closed": False, "width": 8.0, "surface": "snow", "speed_limit": 40, "layer": 2,
     "points": [[3320, 116, -620], [3312, 117, -680], [3300, 118, -730]]},
    {"id": "ice_lake", "closed": True, "width": 10.0, "surface": "ice", "speed_limit": 0, "layer": 0,
     "points": [[3300, 118, -730], [3420, 118, -735], [3480, 118, -790], [3420, 118, -850], [3300, 118, -855],
                [3180, 118, -850], [3120, 118, -790], [3180, 118, -735]]},
]
# Hills of the forest, the mountain massif, the forest lake (below sea level = water).
BUMPS = [
    [1400, -380, 300, 14], [1000, -400, 250, 18], [1800, -450, 300, 20], [1900, 60, 200, 10],
    [1390, 200, 110, -16], [1500, 180, 80, -12],
    [2700, -820, 380, 45], [3000, -230, 300, 30], [3420, -280, 260, 25], [3750, -700, 300, 35],
    [2480, -120, 240, 25], [3750, 80, 300, 30], [2950, -760, 200, 30],
]
FOREST_PLACES = [
    {"id": "workshop_forest", "type": "workshop", "pos": [1240, -102], "radius": 9, "yaw": 0},
    {"id": "gas_forest", "type": "gas", "pos": [1810, -158], "radius": 8, "yaw": 0},
]
MOUNTAIN_PLACES = [
    {"id": "workshop_mountain", "type": "workshop", "pos": [3575, -395], "radius": 9, "yaw": 0},
    {"id": "gas_mountain", "type": "gas", "pos": [2585, -330], "radius": 8, "yaw": 0},
]
SECRETS = [
    {"id": "sec_lake_pier", "pos": [1395, 92], "reward": 300},
    {"id": "sec_old_mill", "pos": [1120, -330], "reward": 350},
    {"id": "sec_fallen_tree", "pos": [1680, -470], "reward": 300},
    {"id": "sec_bear_cave", "pos": [1960, -520], "reward": 450},
    {"id": "sec_ranger_tower", "pos": [2040, 40], "reward": 400},
    {"id": "sec_hunters_hut", "pos": [900, -560], "reward": 250},
    {"id": "sec_summit_cross", "pos": [3330, -560], "reward": 600},
    {"id": "sec_frozen_car", "pos": [3500, -870], "reward": 500},
    {"id": "sec_eagle_rock", "pos": [2700, -700], "reward": 550},
    {"id": "sec_ski_jump", "pos": [3720, -300], "reward": 400},
    {"id": "sec_waterfall", "pos": [2450, -470], "reward": 450},
]


def main():
    A.ROADS[1]["points"] = A.town_points()
    hwy = A.ROADS[0]
    # The coast highway goes on east through the forest to the foot of the pass.
    hwy["points"] = hwy["points"] + [[860, 5, 0], [980, 8, -40], [1100, 11, -70], [1240, 14, -80], [1380, 17, -70],
                                     [1520, 20, -90], [1660, 24, -130], [1800, 28, -180], [1940, 33, -230],
                                     [2080, 38, -270], [2220, 44, -305], [2340, 50, -320]]
    roads = A.ROADS + FOREST_ROADS + MOUNTAIN_ROADS
    total = 0.0
    for r in roads:
        L, prof = analyse([tuple(p) for p in r["points"]], r["closed"])
        total += L
        inner = prof if r["closed"] else [q for q in prof if 8 < q[0] < L - 8]
        rmin = min(inner, key=lambda x: x[1])
        print(f'{r["id"]:15s} {r["surface"]:8s} length {L:7.1f}  min R {rmin[1]:6.1f} at {[round(v) for v in rmin[2]]}'
              f'  max grade {max(q[3] for q in inner) * 100:4.1f}%')
    print(f"total roads {total:.0f} m")
    A.ROADS[:] = roads  # d_at() below looks roads up in A.ROADS

    structures = {
        "coast_hwy": [{"type": "bridge", "from": A.d_at("coast_hwy", 270, 22), "to": A.d_at("coast_hwy", 372, 21)}],
        "hill_road": [{"type": "tunnel", "from": A.d_at("hill_road", -26, -440), "to": A.d_at("hill_road", -17, -515)}],
    }
    for r in roads:
        r.pop("structures", None)
        if r["id"] in structures:
            r["structures"] = structures[r["id"]]

    gates = [
        {"id": "gate_forest", "zone": "forest", "level": 3, "road": "coast_hwy", "d": A.d_at("coast_hwy", FOREST_X, 10)},
        {"id": "gate_mountain", "zone": "mountain", "level": 8, "road": "mountain_pass", "d": 20},
    ]
    print("gates", gates)

    coastal = json.load(open(os.path.join(ROOT, "data", "maps", "coastal.json")))
    samples = {r["id"]: build([tuple(p) for p in r["points"]], r["closed"], seg=40) for r in roads}

    def road_dist(x, z):
        return min(math.hypot(p[0] - x, p[2] - z) for pts in samples.values() for p in pts[::2])

    for s in SECRETS:
        d = road_dist(*s["pos"])
        if d < 8 or d > 120:
            print("WARN secret", s["id"], "road distance", round(d))
    terrain = dict(coastal["terrain"])
    terrain.update({"origin": [-720, -940], "size": [4560, 1200], "seed": 4242,
                    "bumps": A.BUMPS + BUMPS,
                    "flats": coastal["terrain"]["flats"] + [[p["pos"][0], p["pos"][1], p["radius"] + 4]
                                                             for p in FOREST_PLACES + MOUNTAIN_PLACES],
                    "coast_end_x": 820, "east_rise": [1700, 3000, 70], "snow_line": 92,
                    "zones": [{"id": "forest", "x": FOREST_X}, {"id": "mountain", "x": MOUNTAIN_X}]})
    rng = random.Random(7)
    forest_houses = []
    for cx, cz, n in [(1240, -140, 5), (3560, -440, 6), (2600, -380, 3)]:
        for _ in range(60):
            if len([h for h in forest_houses if math.hypot(h["pos"][0] - cx, h["pos"][1] - cz) < 120]) >= n:
                break
            x, z = cx + rng.uniform(-70, 70), cz + rng.uniform(-60, 60)
            if road_dist(x, z) > 13 and all(math.hypot(x - h["pos"][0], z - h["pos"][1]) > 14 for h in forest_houses) \
                    and all(math.hypot(x - p["pos"][0], z - p["pos"][1]) > 18 for p in FOREST_PLACES + MOUNTAIN_PLACES):
                forest_houses.append({"pos": [round(x, 1), round(z, 1)], "size": [7, 4.5, 6], "yaw": round(rng.uniform(-0.4, 0.4), 2)})
    data = {
        "_doc": "Whole region (M6), generated by tools/maps/gen_region.py: zone A Coastal (x < 830), zone B Wild Forest "
                "(830..2330), zone C Mountain Pass (x > 2330). Gates open zones by level (GDD §10.1).",
        "id": "region",
        "zone": "coastal",
        "terrain": terrain,
        "roads": roads,
        "spawn": coastal["spawn"],
        "places": coastal["places"] + FOREST_PLACES + MOUNTAIN_PLACES,
        "secrets": coastal["secrets"] + SECRETS,
        "gates": gates,
        # Roads that end on purpose (harbour pier, the far end of the pass towards the ski village).
        "dead_ends": ["harbor_st", "summit_road"],
        "buildings": coastal["buildings"] + forest_houses,
        "props": {"seed": 11, "palms": 420, "bushes": 1700, "rocks": 900, "pines": 9000, "min_road_distance": 10.0},
    }
    with open(os.path.join(ROOT, "data", "maps", "region.json"), "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print("written data/maps/region.json")


if __name__ == "__main__":
    main()
