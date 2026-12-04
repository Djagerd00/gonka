"""Zone B/C missions (M6): data/missions/forest_*.json, mountain_*.json on map "region".
Run after gen_region.py. Uses the same mission() helper as the zone A generator."""
import os, sys

HERE = os.path.dirname(__file__)
sys.path.insert(0, HERE)
import gen_coastal as A  # noqa: E402
import gen_coastal_missions as M  # noqa: E402
import gen_region as R  # noqa: E402


def setup_roads():
    A.ROADS[1]["points"] = A.town_points()
    A.ROADS[0]["points"] = A.ROADS[0]["points"] + [[860, 5, 0], [980, 8, -40], [1100, 11, -70], [1240, 14, -80],
        [1380, 17, -70], [1520, 20, -90], [1660, 24, -130], [1800, 28, -180], [1940, 33, -230], [2080, 38, -270],
        [2220, 44, -305], [2340, 50, -320]]
    A.ROADS[:] = A.ROADS + R.FOREST_ROADS + R.MOUNTAIN_ROADS


def mission(*args, **kw):
    M.mission(*args, **kw)
    # zone of the mission file
    mid = args[0]
    path = os.path.join(M.OUT, mid + ".json")
    import json
    data = json.load(open(path))
    data["zone"] = "forest" if mid.startswith("forest") else "mountain"
    json.dump(data, open(path, "w"), ensure_ascii=False, indent=1)
    open(path, "a").write("\n")


def main():
    setup_roads()
    d = A.d_at
    hwy_ws = d("coast_hwy", 1240, -80)
    hwy_1500 = d("coast_hwy", 1520, -90)
    hwy_end = d("coast_hwy", 2340, -320)
    sum_ws = d("summit_road", 3600, -402)
    print("hwy at workshop", hwy_ws, "hwy 1520", hwy_1500, "hwy end", hwy_end, "summit at workshop", sum_ws)
    mission("forest_rally_01", "checkpoint_rally", "MISSION_FOREST_RALLY_01", {"road": "forest_loop", "d": 600},
            [("forest_loop", 600, 2290, 140)], (2, 4), 3, 380, 140, 32, "rally", paired_every=3, speed=17.0)
    mission("forest_offroad_01", "offroad", "MISSION_FOREST_OFFROAD_01", {"road": "logging_track", "d": 30},
            [("logging_track", 30, 770, 92)], (1, 4), 2, 300, 100, 24, "offroad", speed=14.0)
    mission("forest_convoy_01", "convoy", "MISSION_FOREST_CONVOY_01", {"road": "coast_hwy", "d": 1580},
            [("coast_hwy", 1580, hwy_end - 30, 160)], (2, 2), 3, 360, 130, 30, "cooperation", speed=17.0)
    mission("forest_rescue_01", "rescue", "MISSION_FOREST_RESCUE_01", {"road": "coast_hwy", "d": hwy_ws - 70},
            [("coast_hwy", hwy_ws - 70, hwy_ws, 70)], (2, 2), 2, 360, 120, 30, "cooperation", gold=150,
            extra={"wreck": {"road": "logging_track", "d": 420, "lateral": 3}})
    mission("forest_time_attack_01", "time_attack", "MISSION_FOREST_TA_01", {"road": "forest_loop", "d": 100},
            [("forest_loop", 100, 1225, 113)], (1, 4), 2, 260, 90, 20, "rally", speed=19.0)
    mission("mountain_sprint_01", "sprint", "MISSION_MOUNTAIN_SPRINT_01", {"road": "mountain_pass", "d": 70},
            [("mountain_pass", 70, 991, 150), ("summit_road", 0, 860, 145)], (1, 4), 3, 380, 140, 30, "street", speed=18.0)
    mission("mountain_delivery_01", "delivery", "MISSION_MOUNTAIN_DELIVERY_01", {"road": "mountain_pass", "d": 560},
            [("mountain_pass", 560, 991, 145), ("summit_road", 0, sum_ws, 150)], (1, 4), 3, 360, 130, 28, "delivery",
            speed=14.0, extra={"cargo": "urgent"})
    mission("mountain_time_attack_01", "time_attack", "MISSION_MOUNTAIN_TA_01", {"road": "ice_lake", "d": 40},
            [("ice_lake", 40, 870, 104)], (1, 4), 3, 300, 110, 24, "street", speed=13.0)
    mission("mountain_rescue_01", "rescue", "MISSION_MOUNTAIN_RESCUE_01", {"road": "summit_road", "d": sum_ws - 160},
            [("summit_road", sum_ws - 160, sum_ws, 160)], (2, 2), 4, 420, 150, 34, "cooperation", gold=110,
            extra={"wreck": {"road": "summit_road", "d": 200, "lateral": 4}})
    # M8: more points per zone (GDD §5.2: 8 / 8 / 6).
    mission("forest_circuit_01", "circuit", "MISSION_FOREST_CIRCUIT_01", {"road": "forest_loop", "d": 350},
            [("forest_loop", 350, 1475, 112)], (1, 4), 3, 380, 130, 30, "rally", speed=17.0, laps=3,
            extra={"params": {"npc_racers": 3, "road": "forest_loop", "start_d": 350, "racer_top_kmh": 75,
                              "racer_grip": 0.55}})
    mission("forest_delivery_01", "delivery", "MISSION_FOREST_DELIVERY_01", {"road": "logging_track", "d": 740},
            [("logging_track", 740, 80, 110)], (1, 4), 2, 320, 110, 26, "delivery", speed=12.0,
            extra={"cargo": "fragile"})
    mission("mountain_rally_01", "checkpoint_rally", "MISSION_MOUNTAIN_RALLY_01", {"road": "ice_lake", "d": 450},
            [("ice_lake", 450, 1263, 100)], (2, 4), 4, 420, 150, 34, "rally", paired_every=3, speed=11.0)
    # M9 (P2): Survival Drive — flee the interceptor drones along the highway.
    mission("forest_survival_01", "survival", "MISSION_FOREST_SURVIVAL_01", {"road": "coast_hwy", "d": 1000},
            [("coast_hwy", 1000, 2950, 150)], (2, 4), 3, 400, 140, 32, "street", speed=27.0,
            extra={"params": {"chaser_top": 31.0, "chaser_accel": 6.0, "head_start_ms": 5000, "release_every_ms": 6000,
                              "spawn_back": 140.0}})
    mission("mountain_convoy_01", "convoy", "MISSION_MOUNTAIN_CONVOY_01", {"road": "mountain_pass", "d": 900},
            [("mountain_pass", 900, 120, 130)], (2, 2), 4, 400, 140, 32, "cooperation", speed=13.0)


if __name__ == "__main__":
    main()
