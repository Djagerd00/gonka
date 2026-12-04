"""Checks a closed road polyline the same way RoadBuilder builds it (Catmull-Rom -> cubic Bezier)."""
import math, bisect, json, sys

def build(P, closed=True, seg=200):
    n = len(P)
    def g(i):
        if closed: return P[i % n]
        return P[max(0, min(n - 1, i))]
    pts = []
    rng = range(n) if closed else range(n - 1)
    for i in rng:
        p0, p1 = g(i), g(i + 1)
        t0 = [(a - b) / 6 for a, b in zip(g(i + 1), g(i - 1))]
        t1 = [(a - b) / 6 for a, b in zip(g(i + 2), g(i))]
        c0 = [a + b for a, b in zip(p0, t0)]
        c1 = [a - b for a, b in zip(p1, t1)]
        for k in range(seg):
            t = k / seg; u = 1 - t
            pts.append(tuple(u*u*u*a + 3*u*u*t*b + 3*u*t*t*c + t*t*t*d for a, b, c, d in zip(p0, c0, c1, p1)))
    return pts

def analyse(P, closed=True):
    pts = build(P, closed)
    acc = [0.0]
    for i in range(1, len(pts)):
        acc.append(acc[-1] + math.dist(pts[i], pts[i - 1]))
    L = acc[-1] + (math.dist(pts[0], pts[-1]) if closed else 0)
    def at(s):
        s %= L
        i = min(bisect.bisect_left(acc, s), len(pts) - 1)
        return pts[i]
    prof = []
    s = 0.0
    while s < L:
        a, b, c = at(s - 6), at(s), at(s + 6)
        area = abs((b[0]-a[0])*(c[2]-a[2]) - (b[2]-a[2])*(c[0]-a[0])) / 2
        r = (math.dist((a[0],a[2]),(b[0],b[2])) * math.dist((b[0],b[2]),(c[0],c[2])) * math.dist((a[0],a[2]),(c[0],c[2])) / (4*area)) if area > 1e-6 else 1e9
        prof.append((s, r, b, abs(c[1]-a[1]) / 12))
        s += 2
    return L, prof

if __name__ == "__main__":
    data = json.load(open(sys.argv[1]))
    for road in data["roads"]:
        L, prof = analyse([tuple(p) for p in road["points"]], road.get("closed", False))
        r_min = min(prof, key=lambda x: x[1])
        print(road["id"], "length", round(L, 1), "min R", round(r_min[1], 1), "at", [round(v) for v in r_min[2]],
              "max grade %", round(max(p[3] for p in prof) * 100, 1))
        # list corners (R < 60)
        corner = None
        for s, r, b, _ in prof:
            if r < 60 and corner is None: corner = [s, r, b]
            elif r < 60: corner[1] = min(corner[1], r)
            elif corner is not None:
                print(f"  corner s={corner[0]:.0f}..{s:.0f} m  Rmin={corner[1]:.1f}  near {[round(v) for v in corner[2]]}")
                corner = None
