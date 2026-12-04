"""Generates data/maps/coastal.json — zone A "Coastal" (GDD §5.2, M4).

Run: python3 tools/maps/gen_coastal.py   (prints road lengths, min radius, grades)
Data stays data (GDD §0.3): this script only writes the JSON; edit and re-run.
Roads ≈ 5.9 km (GDD §17 allows 60 % of the 9 km norm, see docs/CUTS.md).
"""
import json, math, os, random, sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "sim"))
from track_check import analyse, build  # noqa: E402

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")

ROADS = [
    {"id": "coast_hwy", "closed": False, "width": 10.0, "surface": "asphalt", "speed_limit": 90, "layer": 0,
     "points": [[-660, 4, 30], [-560, 3, 40], [-440, 2.5, 48], [-320, 2.5, 42], [-200, 2.8, 30], [-90, 3, 22],
                [0, 3, 20], [110, 3, 24], [210, 3.2, 26], [280, 4.5, 22], [320, 5, 20], [360, 4.5, 20],
                [420, 3.5, 26], [520, 3, 30], [620, 3, 26], [740, 3.5, 18]]},
    {"id": "town_loop", "closed": True, "width": 9.0, "surface": "asphalt", "speed_limit": 50, "layer": 1,
     "points": None},  # rounded rectangle, see town_points()
    {"id": "harbor_st", "closed": False, "width": 8.0, "surface": "asphalt", "speed_limit": 40, "layer": 2,
     "points": [[0, 3, -20], [0, 3, 20], [4, 2.5, 60], [8, 1.8, 100]]},
    {"id": "hill_road", "closed": False, "width": 9.0, "surface": "asphalt", "speed_limit": 70, "layer": 2,
     "points": [[0, 5.5, -182], [6, 8, -240], [-14, 12, -300], [-34, 17, -360], [-28, 22, -420], [-20, 24, -470],
                [-16, 25, -520], [-40, 28, -580], [-110, 32, -630], [-210, 35, -655], [-320, 33, -640],
                [-420, 28, -590], [-500, 22, -510], [-560, 16, -410], [-600, 11, -300], [-620, 8, -180],
                [-640, 5, -60], [-660, 4, 30]]},
    {"id": "circuit", "closed": True, "width": 11.0, "surface": "asphalt", "speed_limit": 0, "layer": 0,
     "points": [[420, 14, -240], [560, 14, -236], [640, 14, -255], [685, 14.5, -310], [685, 15, -390],
                [650, 15.5, -455], [580, 16, -482], [515, 15.5, -462], [480, 15, -412], [430, 14.5, -385],
                [370, 14.5, -398], [330, 14, -360], [330, 14, -290], [360, 14, -252]]},
    {"id": "circuit_access", "closed": False, "width": 9.0, "surface": "asphalt", "speed_limit": 60, "layer": 1,
     "points": [[560, 3, 29], [565, 5, -30], [560, 9, -110], [540, 12, -180], [500, 14, -237]]},
]

def town_points():
    """Rounded rectangle x -150..150, z -182..-20, corner radius 40, y rising to the north."""
    x0, x1, z0, z1, r = -150.0, 150.0, -182.0, -20.0, 40.0
    pts = []
    corners = [(x1 - r, z1 - r, 90, 0), (x1 - r, z0 + r, 0, -90), (x0 + r, z0 + r, -90, -180), (x0 + r, z1 - r, 180, 90)]
    for i, (cx, cz, a0, a1) in enumerate(corners):
        for k in range(5):
            a = math.radians(a0 + (a1 - a0) * k / 4)
            pts.append((cx + r * math.cos(a), cz + r * math.sin(a)))
        nxt = corners[(i + 1) % 4]
        # evenly spaced points on the straight towards the next corner (keeps Catmull-Rom tight)
        a = math.radians(a1)
        ex, ez = cx + r * math.cos(a), cz + r * math.sin(a)
        na = math.radians(nxt[2])
        sx, sz = nxt[0] + r * math.cos(na), nxt[1] + r * math.sin(na)
        n = max(1, round(math.hypot(sx - ex, sz - ez) / 30.0))
        for k in range(1, n):
            pts.append((ex + (sx - ex) * k / n, ez + (sz - ez) * k / n))
    out = []
    for x, z in pts:
        y = 3.0 + 2.5 * (-(z + 20.0) / 162.0)
        out.append([round(x, 1), round(y, 2), round(z, 1)])
    # start the loop on the south street at x = 0 so distance 0 is in front of the garage
    i0 = min(range(len(out)), key=lambda i: abs(out[i][0]) + abs(out[i][2] + 20))
    return out[i0:] + out[:i0]


# Terrain features: hills (+), the river inlet under the bridge (-), flat pads under places.
BUMPS = [
    [520, -360, 260, 11], [-300, -600, 320, 26], [0, -330, 170, 12], [-520, -420, 200, 14],
    [-200, -478, 95, 40], [-100, -478, 95, 46], [0, -478, 95, 46], [100, -478, 95, 40], [200, -478, 95, 30],
    [320, -40, 50, -9], [320, 40, 48, -11], [320, -120, 40, -7], [320, 110, 60, -8],
]
PLACES = [
    {"id": "garage", "type": "garage", "pos": [-60, -38], "radius": 9, "yaw": 0},
    {"id": "workshop", "type": "workshop", "pos": [60, -38], "radius": 9, "yaw": 0},
    {"id": "gas", "type": "gas", "pos": [-200, 12], "radius": 8, "yaw": 0},
    {"id": "parking", "type": "parking", "pos": [32, 106], "radius": 10, "yaw": 0},
]
SECRETS = [
    {"id": "sec_beach", "pos": [-380, 118], "reward": 250},
    {"id": "sec_bridge", "pos": [322, 52], "reward": 400},
    {"id": "sec_viewpoint", "pos": [-230, -700], "reward": 500},
    {"id": "sec_circuit", "pos": [520, -360], "reward": 300},
    {"id": "sec_lighthouse", "pos": [700, 70], "reward": 350},
    {"id": "sec_tunnel_top", "pos": [120, -520], "reward": 600},
]


def d_at(road_id, x, z):
    """Distance along a road to the point nearest to (x, z)."""
    road = next(r for r in ROADS if r["id"] == road_id)
    pts = build([tuple(p) for p in road["points"]], road["closed"], seg=200)
    acc, best = 0.0, (1e9, 0.0)
    for i, p in enumerate(pts):
        if i:
            acc += math.dist(p, pts[i - 1])
        key = math.hypot(p[0] - x, p[2] - z)
        if key < best[0]:
            best = (key, acc)
    return round(best[1])


def sampled(road, step=2.0):
    pts = build([tuple(p) for p in road["points"]], road["closed"], seg=60)
    return pts


def main():
    ROADS[1]["points"] = town_points()
    samples = {r["id"]: sampled(r) for r in ROADS}
    total = 0.0
    for r in ROADS:
        L, prof = analyse([tuple(p) for p in r["points"]], r["closed"])
        total += L
        rmin = min(prof, key=lambda x: x[1])
        inner = prof if r["closed"] else [q for q in prof if 8 < q[0] < L - 8]
        print(f'{r["id"]:15s} length {L:7.1f}  min R {rmin[1]:6.1f} at {[round(v) for v in rmin[2]]}'
              f'  max grade {max(q[3] for q in inner) * 100:4.1f}%')
    print(f"total roads {total:.0f} m")

    def road_dist(x, z):
        best = 1e9
        for pts in samples.values():
            for p in pts[::3]:
                best = min(best, math.hypot(p[0] - x, p[2] - z))
        return best

    # Bridge over the inlet on the highway, tunnel (gallery) through the ridge on the hill road.
    structures = {
        "coast_hwy": [{"type": "bridge", "from": d_at("coast_hwy", 270, 22), "to": d_at("coast_hwy", 372, 21)}],
        "hill_road": [{"type": "tunnel", "from": d_at("hill_road", -26, -440), "to": d_at("hill_road", -17, -515)}],
    }
    for r in ROADS:
        if r["id"] in structures:
            r["structures"] = structures[r["id"]]
            print(r["id"], r["structures"])

    rng = random.Random(42)
    buildings = []
    place_xy = [(p["pos"][0], p["pos"][1], p["radius"] + 6) for p in PLACES]

    def free(x, z, need):
        if road_dist(x, z) < need:
            return False
        if any(math.hypot(x - px, z - pz) < pr for px, pz, pr in place_xy):
            return False
        return all(math.hypot(x - b["pos"][0], z - b["pos"][1]) > 13 for b in buildings)

    # Town blocks inside the loop and along it outside, plus the harbor row.
    for gz in range(-50, -165, -26):
        for gx in range(-118, 125, 24):
            x, z = gx + rng.uniform(-4, 4), gz + rng.uniform(-4, 4)
            if free(x, z, 11):
                buildings.append({"pos": [round(x, 1), round(z, 1)],
                                  "size": [round(rng.uniform(6, 10), 1), round(rng.uniform(3.5, 9), 1), round(rng.uniform(5, 9), 1)],
                                  "yaw": round(rng.choice([0.0, 0.0, 0.1, -0.1]), 2)})
    for _ in range(400):
        if len(buildings) >= 46:
            break
        x, z = rng.uniform(-260, 260), rng.uniform(-240, 70)
        if free(x, z, 12):
            buildings.append({"pos": [round(x, 1), round(z, 1)],
                              "size": [round(rng.uniform(6, 9), 1), round(rng.uniform(3.5, 6), 1), round(rng.uniform(5, 8), 1)],
                              "yaw": round(rng.uniform(-0.3, 0.3), 2)})
    print("buildings", len(buildings))

    data = {
        "_doc": "Zone A Coastal (M4), generated by tools/maps/gen_coastal.py. Town Port-Surf in the middle, coast highway with a bridge, hill road with a tunnel (gallery), race circuit on the east plateau.",
        "id": "coastal",
        "zone": "coastal",
        "terrain": {"origin": [-720, -780], "size": [1520, 1040], "chunk": 128, "step": 4, "amp": 6.0, "base_height": 6.0, "seed": 4242,
                    "frequency": 0.005, "sea_level": -2.0, "coast_z": 70, "coast_width": 80, "border_height": 40,
                    "border_width": 110, "road_blend": 14, "surface": "grass",
                    "bumps": BUMPS, "flats": [[p["pos"][0], p["pos"][1], p["radius"] + 4] for p in PLACES]},
        "roads": ROADS,
        "spawn": {"road": "town_loop", "distance": 60.0},
        "places": PLACES,
        "secrets": SECRETS,
        "buildings": buildings,
        "props": {"seed": 11, "palms": 420, "bushes": 900, "rocks": 260, "min_road_distance": 10.0},
    }
    for r in ROADS:  # json order: id first
        pass
    out = os.path.join(ROOT, "data", "maps", "coastal.json")
    with open(out, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print("written", os.path.relpath(out, ROOT))


if __name__ == "__main__":
    main()
