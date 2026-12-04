"""Reference (Python) mirror of scripts/vehicles/vehicle_model.gd.

Used to calibrate/verify the longitudinal model without Godot.
Keep formulas IDENTICAL to the GDScript version.
"""
import math

G = 9.81
DT = 1.0 / 60.0
KMH = 1.0 / 3.6
LAUNCH_FACTOR = 1.45      # F_max = m * LAUNCH_FACTOR * (27.78 / t100)
NATURAL_TOP_FACTOR = 1.06  # drag sized so the car would reach 1.06*v_top without limiter
LIMITER_BAND = 0.04        # drive force fades out over the last 4% before v_lim
LIMITER_OVER = 1.03
ROLL_COEF = 0.012


def rolling(m, v):
    return ROLL_COEF * m * G * min(1.0, abs(v) / 0.5)


def limiter(v, v_lim):
    return max(0.0, min(1.0, (v_lim - v) / (LIMITER_BAND * v_lim)))


class Model:
    def __init__(self, mass, top_kmh, t100, power_mult=1.0, top_mult=1.0, accel_mult=1.0):
        self.m = mass
        self.v_top = top_kmh * KMH * top_mult
        self.t100 = t100 / accel_mult
        self.f_max = mass * LAUNCH_FACTOR * (100 * KMH / self.t100)
        self.v_lim = self.v_top * LIMITER_OVER
        self.power = self._solve_power() * power_mult
        vn = self.v_top * NATURAL_TOP_FACTOR
        self.c_drag = max(0.0, (self.power / vn - ROLL_COEF * mass * G) / (vn * vn))

    def drive_force(self, v, throttle=1.0, nitro=False):
        p = self.power * (1.3 if nitro else 1.0)
        fmax = self.f_max * (1.3 if nitro else 1.0)
        vlim = self.v_lim * (1.09 if nitro else 1.0)
        f = min(fmax, p / max(v, 1.0))
        return f * throttle * limiter(v, vlim)

    def drag(self, v):
        return self.c_drag * v * abs(v) + rolling(self.m, v)

    def _t100_for_power(self, p):
        vn = self.v_top * NATURAL_TOP_FACTOR
        cd = max(0.0, (p / vn - ROLL_COEF * self.m * G) / (vn * vn))
        v, t = 0.0, 0.0
        while v < 100 * KMH and t < 60:
            f = min(self.f_max, p / max(v, 1.0)) * limiter(v, self.v_lim)
            a = (f - cd * v * v - rolling(self.m, v)) / self.m
            v += a * DT
            t += DT
        return t

    def _solve_power(self):
        # Upper bound: power at which the launch-force cap still applies at 100 km/h.
        # Above it extra power cannot shorten 0-100, while drag (sized from power) grows,
        # so t100(P) is monotonic only on [lo, hi].
        lo, hi = 1000.0, self.f_max * 100 * KMH
        for _ in range(40):
            mid = 0.5 * (lo + hi)
            if self._t100_for_power(mid) > self.t100:
                lo = mid
            else:
                hi = mid
        return 0.5 * (lo + hi)

    def run(self, seconds=60.0):
        v, t, t100 = 0.0, 0.0, None
        vmax = 0.0
        t95 = None
        while t < seconds:
            a = (self.drive_force(v) - self.drag(v)) / self.m
            v += a * DT
            t += DT
            vmax = max(vmax, v)
            if t100 is None and v >= 100 * KMH:
                t100 = t
            if t95 is None and v >= 0.95 * self.v_top:
                t95 = t
        return t100, vmax / KMH, t95


CARS = [
    ("Pico City", 1100, 160, 9.0), ("Vela Sedan", 1350, 185, 7.5),
    ("Kestrel GT", 1300, 225, 5.5), ("Zephyr RS", 1250, 235, 5.0),
    ("Apex V10", 1500, 300, 3.2), ("Volta X", 1450, 310, 3.0),
    ("Taiga R4", 1250, 205, 4.8), ("Fjord WRX", 1280, 215, 4.6),
    ("Bison 4x4", 2100, 175, 7.0), ("Ridge Raider", 1900, 185, 6.5),
    ("Thunder V8", 1700, 255, 4.5), ("Brawler SS", 1750, 265, 4.2),
]

if __name__ == "__main__":
    for name, m, top, t100 in CARS:
        mod = Model(m, top, t100)
        rt, vmax, t95 = mod.run(60)
        print(f"{name:13s} P={mod.power/1000:7.1f}kW Fmax={mod.f_max:7.0f}N cd={mod.c_drag:.3f} "
              f"t100={rt:5.2f} (target {t100}) vmax={vmax:6.1f} (target {top}) t95={t95 and round(t95,1)}s "
              f"launch_g={mod.f_max/m/G:.2f}")
