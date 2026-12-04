"""Planar (top-down) 4-wheel reference of the raycast car's tyre/steer/assist logic.

Mirrors scripts/vehicles/car_controller.gd lateral model so steering numbers can be
checked without Godot. No load transfer (tyre forces are applied near COM height
in the 3D car, so roll/pitch moments are small by design).
"""
import math
from vehicle_model_ref import Model, G, DT, KMH

MU_BASE = 1.15        # peak friction multiplier on asphalt (arcade: > 1 g)
K_LAT = 12.0          # lateral stiffness, 1/s  (C = K_LAT * N / g)
MIN_LAT_BUDGET = 0.3  # lateral budget never drops below 30% under drive/brake
STEER_UP_TIME = 0.15
STEER_DOWN_TIME = 0.10
YAW_LIMIT_SLACK = 1.25  # allowed yaw rate = a_lat_max / v * slack * (1 + (1-assist)*1.5)
YAW_ASSIST_GAIN = 6.0   # torque = I * gain * excess
BETA_LIM_MAX_DEG = 55.0  # body slip limit with drift_assist = 0
BETA_LIM_MIN_DEG = 20.0  # body slip limit with drift_assist = 1
BETA_GAIN = 25.0         # torque = I * gain * excess(rad)
HANDBRAKE_REAR_GRIP = 0.4


def steer_max_rad(v, wheelbase, lock_deg, mu):
    v = max(v, 1.0)
    a = mu * G * 1.1
    kin = math.atan(wheelbase * a / (v * v))
    v_sat = mu * G / K_LAT
    slip = math.atan(v_sat / v) * 1.2
    return min(math.radians(lock_deg), kin + slip)


class Car2D:
    def __init__(self, mass=1100, top=160, t100=9.0, drive="FWD", wheelbase=2.4, track=1.44,
                 com_z=-0.1, grip_f=1.0, grip_r=1.05, lock_deg=35.0, drift_assist=0.6, box=(1.6, 3.6)):
        self.m = mass
        self.model = Model(mass, top, t100)
        self.I = mass * (box[0] ** 2 + box[1] ** 2) / 12.0
        hz = wheelbase / 2
        # wheel positions relative to COM (x right, z back; forward = -z)
        self.wheels = []
        for front in (True, False):
            for side in (-1, 1):
                z = (-hz if front else hz) - com_z
                self.wheels.append({"pos": (side * track / 2, z), "front": front})
        a = hz + com_z  # dist com->front axle  (com_z negative = toward front)
        b = hz - com_z
        Lf = b / wheelbase  # front load fraction
        for w in self.wheels:
            w["N"] = mass * G * (Lf if w["front"] else 1 - Lf) / 2
            w["grip"] = grip_f if w["front"] else grip_r
            w["driven"] = drive == "AWD" or (drive == "FWD" and w["front"]) or (drive == "RWD" and not w["front"])
        self.wheelbase = wheelbase
        self.lock = lock_deg
        self.assist = drift_assist
        self.x = self.z = 0.0
        self.psi = 0.0  # heading; forward vector = (sin psi? ) we use fwd=( -sin(psi)?? ) see below
        self.vx = self.vz = 0.0
        self.r = 0.0
        self.steer_in = 0.0

    def fwd(self):
        # psi = 0 -> forward = (0, -1). Positive psi = turned right (clockwise from above).
        return (math.sin(self.psi), -math.cos(self.psi))

    def right(self):
        return (math.cos(self.psi), math.sin(self.psi))

    def step(self, throttle, brake, steer_target, handbrake=False):
        # steering ramp
        rate = DT / (STEER_UP_TIME if abs(steer_target) > abs(self.steer_in) else STEER_DOWN_TIME)
        d = steer_target - self.steer_in
        self.steer_in += max(-rate, min(rate, d))
        f, rt = self.fwd(), self.right()
        v_long = self.vx * f[0] + self.vz * f[1]
        mu_ref = MU_BASE * min(w["grip"] for w in self.wheels)
        delta = self.steer_in * steer_max_rad(abs(v_long), self.wheelbase, self.lock, mu_ref)
        fdrive = self.model.drive_force(max(v_long, 0.0), throttle)
        n_driven = sum(1 for w in self.wheels if w["driven"])
        Fx_tot = Fz_tot = 0.0
        torque = 0.0
        max_lat_use = 0.0
        for w in self.wheels:
            px, pz = w["pos"]
            # world offset of wheel from COM
            ox = px * rt[0] + (-pz) * f[0]
            oz = px * rt[1] + (-pz) * f[1]
            # point velocity: v + r x o ; yaw rate r positive = clockwise from above (turn right)
            # in our x-right/z-back frame, clockwise rotation: d/dt o = r * (-oz, ox)?? derive: rotating vector (ox,oz) clockwise
            pvx = self.vx + (-self.r * oz)
            pvz = self.vz + (self.r * ox)
            ang = self.psi + (delta if w["front"] else 0.0)
            wf = (math.sin(ang), -math.cos(ang))
            wr = (math.cos(ang), math.sin(ang))
            vlat = pvx * wr[0] + pvz * wr[1]
            vlon = pvx * wf[0] + pvz * wf[1]
            N = w["N"]
            grip = w["grip"] * (HANDBRAKE_REAR_GRIP if (handbrake and not w["front"]) else 1.0)
            mu = MU_BASE * grip
            Fx = fdrive / n_driven if w["driven"] else 0.0
            if brake > 0:
                Fx += -max(-1, min(1, vlon * 2.0)) * brake * self.m * G * 0.9 * (0.6 if w["front"] else 0.4)
            if handbrake and not w["front"]:
                Fx += -max(-1, min(1, vlon * 2.0)) * self.m * G * 0.25
            Fy = -vlat * K_LAT * N / G
            tc = 1.0 - 0.5 * self.assist  # traction-control share of the friction circle
            budget = mu * N * math.sqrt(max(MIN_LAT_BUDGET ** 2, 1 - (Fx * tc / (mu * N)) ** 2))
            max_lat_use = max(max_lat_use, abs(Fy) / budget)
            Fy = max(-budget, min(budget, Fy))
            fxw = Fx * wf[0] + Fy * wr[0]
            fzw = Fx * wf[1] + Fy * wr[1]
            Fx_tot += fxw
            Fz_tot += fzw
            # torque (clockwise positive) = ox*fz - oz*fx
            torque += ox * fzw - oz * fxw
        # drag along velocity
        v = math.hypot(self.vx, self.vz)
        if v > 1e-6:
            dr = self.model.drag(v)
            Fx_tot -= dr * self.vx / v
            Fz_tot -= dr * self.vz / v
        # yaw assist (limits spin)
        speed = abs(v_long)
        if speed > 3.0:
            a_lat = MU_BASE * G * 1.1
            r_lim = a_lat / speed * YAW_LIMIT_SLACK * (1.0 + (1.0 - self.assist) * 1.5)
            if handbrake:
                r_lim *= 2.0
            ex = abs(self.r) - r_lim
            if ex > 0:
                torque -= math.copysign(1, self.r) * self.I * YAW_ASSIST_GAIN * ex
            # body slip limiter: rotate the nose toward the velocity once beta exceeds the limit
            vt = self.vx * rt[0] + self.vz * rt[1]
            beta = math.atan2(vt, abs(v_long))
            blim = math.radians(BETA_LIM_MAX_DEG + (BETA_LIM_MIN_DEG - BETA_LIM_MAX_DEG) * self.assist)
            bex = abs(beta) - blim
            if bex > 0:
                torque += math.copysign(1, beta) * self.I * BETA_GAIN * bex
                # kill yaw rate that increases slip
                if self.r * beta < 0:
                    torque -= self.I * 4.0 * self.r
        self.vx += Fx_tot / self.m * DT
        self.vz += Fz_tot / self.m * DT
        self.r += torque / self.I * DT
        self.psi += self.r * DT
        self.x += self.vx * DT
        self.z += self.vz * DT
        return max_lat_use

    def speed_kmh(self):
        f = self.fwd()
        return (self.vx * f[0] + self.vz * f[1]) / KMH

    def beta_deg(self):
        f, rt = self.fwd(), self.right()
        vl = self.vx * f[0] + self.vz * f[1]
        vt = self.vx * rt[0] + self.vz * rt[1]
        if math.hypot(vl, vt) < 2:
            return 0.0
        return math.degrees(math.atan2(vt, abs(vl)))


def corner_test(speed_kmh, steer=1.0, handbrake_time=0.0, **kw):
    c = Car2D(**kw)
    # accelerate
    t = 0
    while c.speed_kmh() < speed_kmh and t < 40:
        c.step(1.0, 0, 0)
        t += DT
    psi0 = c.psi
    max_beta = 0.0
    max_ay = 0.0
    t = 0.0
    t90 = None
    prev_v = None
    while t < 6.0:
        sp = c.speed_kmh()
        thr = max(0.0, min(1.0, (speed_kmh - sp) * 0.3))
        hb = t < handbrake_time
        c.step(thr, 0, steer, hb)
        t += DT
        max_beta = max(max_beta, abs(c.beta_deg()))
        ay = abs(c.r * math.hypot(c.vx, c.vz)) / G
        max_ay = max(max_ay, ay)
        if t90 is None and abs(c.psi - psi0) >= math.pi / 2:
            t90 = t
            v90 = c.speed_kmh()
    radius = (math.hypot(c.vx, c.vz) / abs(c.r)) if abs(c.r) > 1e-3 else float('inf')
    return dict(speed=speed_kmh, t90=t90, max_beta=round(max_beta, 1), max_ay_g=round(max_ay, 2),
                radius=round(radius, 1), end_speed=round(c.speed_kmh(), 1))


if __name__ == "__main__":
    for s in (20, 40, 50, 60, 100, 150):
        print("Pico FWD", corner_test(s))
    print("Pico handbrake 50", corner_test(50, handbrake_time=0.6))
    print("Kestrel RWD 60", corner_test(60, mass=1300, top=225, t100=5.5, drive="RWD", grip_f=1.0, grip_r=0.95, drift_assist=0.4))
    print("Kestrel RWD 120", corner_test(120, mass=1300, top=225, t100=5.5, drive="RWD", grip_f=1.0, grip_r=0.95, drift_assist=0.4))
