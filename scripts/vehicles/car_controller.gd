class_name CarController
extends RigidBody3D
## Arcade raycast car (GDD §3 "Физика машины", §6.1).
## RigidBody3D + 4 suspension rays. Per wheel: spring-damper, longitudinal force
## (drive/brake), lateral force (linear in lateral velocity, saturating at mu*N,
## friction circle). Assists: speed-sensitive steering that never asks for more
## than the tyres can give, anti-roll bars, tyre forces lifted toward the centre
## of mass (no rollovers), yaw-rate and body-slip limiters (no spin-outs on binary
## touch input), self-righting torque, auto-reset when stuck on the roof.
## Lateral/assist constants were tuned with tools/sim/handling_ref.py.

signal reset_requested
## Emitted by teleport() (respawn / server correction); the net sync marks the next state TELEPORT.
signal teleported
## M9: a hard hit added damage (0..100 total).
signal damaged(total: float, hit: float)

const G := 9.81
## Peak friction multiplier on dry asphalt (arcade, > 1 g).
const MU_BASE := 1.15
## Lateral stiffness, 1/s: F_lat = -v_lat * K_LAT * N / g.
const K_LAT := 12.0
## Lateral grip left under full drive/brake force (share of mu*N).
const MIN_LAT_BUDGET := 0.3
const YAW_LIMIT_SLACK := 1.25
const YAW_ASSIST_GAIN := 6.0
const BETA_LIM_MAX_DEG := 55.0
const BETA_LIM_MIN_DEG := 20.0
const BETA_GAIN := 25.0
## GDD §6.1: handbrake removes 60% of rear lateral grip.
const HANDBRAKE_REAR_GRIP := 0.4
const HANDBRAKE_DECEL_G := 0.25
const ENGINE_BRAKE_G := 0.05
## Arcade "auto hold": an idle car (no pedals, < 1.2 m/s) does not creep down slopes.
const HOLD_G := 0.25
const HOLD_SPEED := 1.2
const REVERSE_MAX_KMH := 25.0
const ANTI_ROLL := 0.6 # share of spring rate
const STAB_GROUND := 2.5
const STAB_AIR := 6.0
const STAB_DAMP_GROUND := 1.0
const STAB_DAMP_AIR := 2.5
## GDD §6.1 nitro: 100 units, 33/s drain (= 3 s), 6/s regen while driving.
const NITRO_MAX := 100.0
const NITRO_DRAIN := 33.0
const NITRO_REGEN := 6.0
const STUCK_RESET_TIME := 2.5
const FALL_RESET_Y := -30.0
## M9 damage (GDD §6.7, P2): a velocity change above IMPACT_DV in one physics step is a
## hit; damage costs up to 15 % of the drive force at 100.
const IMPACT_DV := 3.5
const DAMAGE_PER_DV := 4.0
const DAMAGE_POWER_LOSS := 0.0015
## M9 slipstream: up to 35 % less drag and double nitro refill right behind another car.
const DRAFT_DRAG := 0.35

var def: VehicleDef
var model: VehicleModel
var input: CarInput
var wheels: Array[CarWheel] = []
var tuning: Dictionary = {}
var weather := "clear"
var tyre := "road"
## VehicleDef.stability with suspension tuning applied.
var stability := 0.7
## When false the car ignores input (countdowns, pause screens, remote cars).
var controls_enabled := true

# Telemetry for HUD / audio / camera / network.
var speed_kmh := 0.0
var forward_speed := 0.0 # m/s, signed
var gear := 1 # -1 = reverse
var rpm := 900.0
var rpm_norm := 0.0 # 0 idle .. 1 redline
var nitro := NITRO_MAX
var nitro_active := false
var reversing := false
var grounded_wheels := 0
var slip_amount := 0.0 # 0..1, tyre squeal
var body_slip_deg := 0.0
var steer_angle := 0.0 # radians, positive = right
var is_drifting := false
## 0..100, cosmetic smoke + power loss; repaired in the garage.
var damage := 0.0
## 0..1, set every frame by Slipstream (world) when right behind another car.
var draft := 0.0

var _spring_k := 0.0
var _damper_c := 0.0
var _inertia_yaw := 1.0
var _inertia_rp := 1.0
var _shift_timer := 0.0
var _stuck_time := 0.0
var _pending_teleport := false
var _teleport_xf := Transform3D.IDENTITY
var _exclude: Array[RID] = []
var _prev_v := Vector3.ZERO


func _ready() -> void:
	assert(def != null, "CarController needs a VehicleDef before entering the tree")
	mass = def.mass_kg
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = def.center_of_mass
	can_sleep = false
	continuous_cd = true
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.05
	collision_layer = PhysicsLayers.VEHICLES
	collision_mask = PhysicsLayers.WORLD | PhysicsLayers.VEHICLES
	var pm := PhysicsMaterial.new()
	pm.friction = 0.35
	pm.bounce = 0.05
	physics_material_override = pm

	model = VehicleModel.create(def, tuning)
	tyre = String(tuning.get("tyre", tyre))
	# Suspension tuning (GDD §6.5): +5 % stability per level.
	stability = clampf(def.stability * (1.0 + 0.05 * clampi(int(tuning.get("suspension", 0)), 0, 5)), 0.0, 1.0)
	var m_w := def.mass_kg / 4.0
	var omega := TAU * def.suspension_stiffness
	_spring_k = m_w * omega * omega
	_damper_c = 2.0 * def.suspension_damping * sqrt(_spring_k * m_w)
	var bs := def.body_size
	_inertia_yaw = def.mass_kg * (bs.x * bs.x + bs.z * bs.z) / 12.0
	_inertia_rp = def.mass_kg * (bs.y * bs.y + bs.x * bs.x) / 12.0

	wheels.clear()
	for c in get_children():
		if c is CarWheel:
			wheels.append(c)
		elif c is CarInput:
			input = c
	if input == null:
		input = CarInput.new()
		input.name = "Input"
		add_child(input)
	input.steer_speed = def.steering_speed
	_exclude = [get_rid()]


func _check_impact(lin_v: Vector3) -> void:
	if _pending_teleport or _prev_v == Vector3.ZERO:
		_prev_v = lin_v
		return
	var dv := (lin_v - _prev_v).length()
	_prev_v = lin_v
	if dv > IMPACT_DV and controls_enabled:
		var hit := (dv - IMPACT_DV) * DAMAGE_PER_DV
		damage = minf(100.0, damage + hit)
		damaged.emit(damage, hit)


## Places the car at `xf` with zero velocity on the next physics step.
func teleport(xf: Transform3D) -> void:
	_teleport_xf = xf
	_pending_teleport = true
	_prev_v = Vector3.ZERO
	nitro = maxf(nitro, NITRO_MAX * 0.5)
	_stuck_time = 0.0
	if input != null:
		input.reset()
	teleported.emit()


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _pending_teleport:
		_pending_teleport = false
		state.transform = _teleport_xf
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO


func _physics_process(delta: float) -> void:
	if freeze or def == null:
		return
	var xf := global_transform
	var basis_n := xf.basis.orthonormalized()
	var up := basis_n.y
	var fwd := -basis_n.z
	var right := basis_n.x
	var com := xf.origin + basis_n * center_of_mass
	var lin_v := linear_velocity
	var ang_v := angular_velocity
	forward_speed = lin_v.dot(fwd)
	speed_kmh = absf(forward_speed) * 3.6
	_check_impact(lin_v)

	# --- input -----------------------------------------------------------
	input.update_input(delta)
	var throttle := input.throttle if controls_enabled else 0.0
	var brake := input.brake if controls_enabled else 0.0
	var handbrake := input.handbrake and controls_enabled
	var steer_in := input.steer if controls_enabled else 0.0
	if not controls_enabled:
		handbrake = speed_kmh < 3.0 # hold still during countdowns

	# --- reverse / brake logic --------------------------------------------
	if throttle > 0.05:
		reversing = false
	elif brake > 0.05 and forward_speed < 1.0:
		reversing = true
	var drive_f := 0.0
	var brake_amount := 0.0
	if reversing:
		if brake > 0.05:
			var rev_lim := REVERSE_MAX_KMH / 3.6
			var fade := clampf((rev_lim + forward_speed) / (rev_lim * 0.2), 0.0, 1.0)
			drive_f = -model.f_max * 0.5 * brake * fade
	else:
		if forward_speed < -0.5 and throttle > 0.05:
			brake_amount = throttle
		else:
			drive_f = model.drive_force(maxf(forward_speed, 0.0), throttle, nitro_active)
			drive_f *= 1.0 - damage * DAMAGE_POWER_LOSS
		brake_amount = maxf(brake_amount, brake)

	# --- nitro -------------------------------------------------------------
	var eff := maxf(def.nitro_efficiency, 0.1)
	nitro_active = controls_enabled and input.nitro and nitro > 0.0 and throttle > 0.05 and not reversing
	if nitro_active:
		nitro = maxf(0.0, nitro - NITRO_DRAIN / eff * delta)
	elif speed_kmh > 10.0:
		nitro = minf(NITRO_MAX, nitro + NITRO_REGEN * eff * delta * (1.0 + draft))

	# --- steering ------------------------------------------------------------
	var mu_ref := MU_BASE * minf(def.grip_front, def.grip_rear)
	steer_angle = steer_in * steer_max_rad(absf(forward_speed), def.wheelbase, def.steering_max_deg, mu_ref)

	# --- suspension rays --------------------------------------------------
	var space := get_world_3d().direct_space_state
	grounded_wheels = 0
	var driven_grounded := 0
	var driven_total := 0
	var ground_normal_sum := Vector3.ZERO
	for w in wheels:
		w.cast(space, xf, _exclude)
		if w.driven:
			driven_total += 1
		if w.hit:
			grounded_wheels += 1
			if w.driven:
				driven_grounded += 1

	var ray_len := def.ride_height + def.wheel_radius
	for w in wheels:
		if not w.hit:
			w.compression = 0.0
			w.load_n = 0.0
			continue
		var n := w.hit_normal
		if n.dot(up) < 0.0:
			n = -n
		ground_normal_sum += n
		var comp := clampf(ray_len - w.distance, 0.0, def.ride_height)
		var pv := lin_v + ang_v.cross(w.hit_pos - com)
		var f_s := _spring_k * comp - _damper_c * pv.dot(up)
		var bump_start := def.ride_height * 0.85
		if comp > bump_start:
			f_s += _spring_k * 4.0 * (comp - bump_start)
		w.compression = comp
		w.load_n = maxf(f_s, 0.0)

	# Anti-roll bars (front pair = wheels 0/1, rear pair = 2/3 by CarFactory order).
	if wheels.size() == 4:
		_anti_roll(wheels[0], wheels[1])
		_anti_roll(wheels[2], wheels[3])

	# --- tyre forces -------------------------------------------------------
	var tc := 1.0 - 0.5 * def.drift_assist
	var hold := throttle <= 0.05 and brake <= 0.05 and not reversing and absf(forward_speed) < HOLD_SPEED
	var lift_factor := lerpf(0.5, 0.95, stability)
	var max_usage := 0.0
	for w in wheels:
		if not w.hit or w.load_n <= 0.0:
			continue
		var n := w.hit_normal
		if n.dot(up) < 0.0:
			n = -n
		var p := w.hit_pos
		apply_force(up * w.load_n, p - xf.origin)

		var wf := fwd
		if w.is_front and steer_angle != 0.0:
			wf = fwd.rotated(up, -steer_angle)
		var wf_g := (wf - n * n.dot(wf)).normalized()
		var wr_g := wf_g.cross(n).normalized()
		var pv := lin_v + ang_v.cross(p - com)
		var v_lat := pv.dot(wr_g)
		var v_lon := pv.dot(wf_g)

		var grip := (def.grip_front if w.is_front else def.grip_rear) * SurfaceGrip.factor(w.surface, weather, tyre)
		if handbrake and not w.is_front:
			grip *= HANDBRAKE_REAR_GRIP
		var mu := MU_BASE * grip
		var n_load := w.load_n

		var fx := 0.0
		if w.driven and driven_grounded > 0:
			fx += drive_f / float(driven_grounded)
		if w.driven and throttle <= 0.05 and not reversing and driven_total > 0:
			fx -= clampf(v_lon * 0.5, -1.0, 1.0) * ENGINE_BRAKE_G * def.mass_kg * G / float(driven_total)
		if brake_amount > 0.0:
			var share := 0.3 if w.is_front else 0.2
			fx -= clampf(v_lon * 2.0, -1.0, 1.0) * brake_amount * def.brake_force * def.mass_kg * G * share
		if handbrake and not w.is_front:
			fx -= clampf(v_lon * 2.0, -1.0, 1.0) * HANDBRAKE_DECEL_G * def.mass_kg * G * 0.5
		if hold:
			fx -= clampf(v_lon * 3.0, -1.0, 1.0) * HOLD_G * def.mass_kg * G * 0.25

		var cap := maxf(mu * n_load, 1.0)
		var ratio := fx * tc / cap
		var budget := cap * sqrt(maxf(MIN_LAT_BUDGET * MIN_LAT_BUDGET, 1.0 - ratio * ratio))
		var fy := -v_lat * K_LAT * n_load / G
		max_usage = maxf(max_usage, absf(fy) / budget)
		fy = clampf(fy, -budget, budget)

		# Ground height in body space -> lift the force point toward the COM height.
		var ground_y := def.mount_height - w.distance
		var lift := maxf(0.0, (def.center_of_mass.y - ground_y) * lift_factor)
		apply_force(wf_g * fx + wr_g * fy, p + up * lift - xf.origin)

	# --- body forces ---------------------------------------------------------
	var speed := lin_v.length()
	if speed > 0.01:
		apply_central_force(-lin_v * speed * model.c_drag * (1.0 - DRAFT_DRAG * clampf(draft, 0.0, 1.0)))
	if grounded_wheels > 0:
		var roll := model.rolling_resistance(forward_speed) * signf(forward_speed)
		apply_central_force(-fwd * roll)
		apply_central_force(-up * model.c_downforce * forward_speed * forward_speed)

	# --- assists -------------------------------------------------------------
	var v_side := lin_v.dot(right)
	var beta := atan2(v_side, absf(forward_speed))
	body_slip_deg = rad_to_deg(beta) if speed > 3.0 else 0.0
	if grounded_wheels >= 2 and absf(forward_speed) > 3.0:
		_apply_yaw_assists(up, ang_v, beta, handbrake)
	_apply_stabiliser(up, ang_v, ground_normal_sum)

	slip_amount = clampf((max_usage - 0.85) * 3.0, 0.0, 1.0)
	if speed > 8.0:
		slip_amount = maxf(slip_amount, clampf((absf(body_slip_deg) - 8.0) / 20.0, 0.0, 1.0))
	is_drifting = speed > 8.0 and absf(body_slip_deg) > 12.0 and grounded_wheels >= 3

	_update_gearbox(delta, throttle)
	_update_wheel_visuals(delta, fwd)
	_check_stuck(delta, up, speed)


## Max steering angle at speed v: enough to reach the grip limit, never much more.
static func steer_max_rad(v: float, wheelbase: float, lock_deg: float, mu: float) -> float:
	var vv := maxf(v, 1.0)
	var a_lat := mu * G * 1.1
	var kinematic := atan(wheelbase * a_lat / (vv * vv))
	var v_sat := mu * G / K_LAT
	var slip := atan(v_sat / vv) * 1.2
	return minf(deg_to_rad(lock_deg), kinematic + slip)


func _anti_roll(a: CarWheel, b: CarWheel) -> void:
	if not (a.hit and b.hit):
		return
	var f := (a.compression - b.compression) * _spring_k * ANTI_ROLL * stability
	a.load_n = maxf(0.0, a.load_n + f)
	b.load_n = maxf(0.0, b.load_n - f)


func _apply_yaw_assists(up: Vector3, ang_v: Vector3, beta: float, handbrake: bool) -> void:
	var speed := absf(forward_speed)
	var r := ang_v.dot(up) # Godot: positive = counter-clockwise seen from above (left turn)
	var torque := 0.0
	var a_lat := MU_BASE * G * 1.1
	var r_lim := a_lat / speed * YAW_LIMIT_SLACK * (1.0 + (1.0 - def.drift_assist) * 1.5)
	if handbrake:
		r_lim *= 2.0
	var excess := absf(r) - r_lim
	if excess > 0.0:
		torque -= signf(r) * _inertia_yaw * YAW_ASSIST_GAIN * excess
	# Body-slip limiter: beta > 0 = sliding to the right -> turn the nose right (negative yaw).
	var b_lim := deg_to_rad(lerpf(BETA_LIM_MAX_DEG, BETA_LIM_MIN_DEG, def.drift_assist))
	var b_excess := absf(beta) - b_lim
	if b_excess > 0.0:
		torque -= signf(beta) * _inertia_yaw * BETA_GAIN * b_excess
		if r * beta > 0.0: # rotating away from the velocity
			torque -= _inertia_yaw * 4.0 * r
	if torque != 0.0:
		apply_torque(up * torque)


func _apply_stabiliser(up: Vector3, ang_v: Vector3, ground_normal_sum: Vector3) -> void:
	var grounded := grounded_wheels >= 2
	var target_up := Vector3.UP
	if grounded and ground_normal_sum.length_squared() > 0.01:
		target_up = ground_normal_sum.normalized()
	var axis := up.cross(target_up) # |axis| = sin(tilt)
	var tilt_deg := rad_to_deg(acos(clampf(up.dot(target_up), -1.0, 1.0)))
	var k := (STAB_GROUND if grounded else STAB_AIR) * stability
	if grounded and tilt_deg < 8.0:
		k = 0.0 # normal body roll on the road is fine; anti-roll bars handle it
	var rp_vel := ang_v - up * ang_v.dot(up)
	var damp := STAB_DAMP_GROUND if grounded else STAB_DAMP_AIR
	var torque := (axis * k - rp_vel * damp * stability) * _inertia_rp
	apply_torque(torque)


func _update_gearbox(delta: float, throttle: float) -> void:
	var ratios := def.gear_ratios
	var n := ratios.size()
	var idle := def.idle_rpm
	var red := def.redline_rpm
	var target := idle
	if reversing and forward_speed < -0.3:
		gear = -1
		target = lerpf(idle, red * 0.7, clampf(-forward_speed / (REVERSE_MAX_KMH / 3.6), 0.0, 1.0))
	else:
		gear = clampi(gear, 1, n)
		var v := maxf(forward_speed, 0.0)
		var top := model.v_lim
		var last := ratios[n - 1]
		_shift_timer -= delta
		if _shift_timer <= 0.0:
			var r_now := v / (top * last / ratios[gear - 1])
			if r_now > 0.95 and gear < n:
				gear += 1
				_shift_timer = 0.35
			elif gear > 1 and v / (top * last / ratios[gear - 2]) < 0.6:
				gear -= 1
				_shift_timer = 0.35
		var ratio_in_gear := clampf(v / (top * last / ratios[gear - 1]), 0.0, 1.0)
		target = lerpf(idle, red, ratio_in_gear)
		if gear == 1 and throttle > 0.05:
			target = maxf(target, lerpf(idle, red, 0.25 + 0.2 * throttle))
		if grounded_wheels == 0 and throttle > 0.05:
			target = lerpf(target, red, 0.6)
	rpm = lerpf(rpm, target, clampf(delta * 10.0, 0.0, 1.0))
	rpm_norm = clampf((rpm - idle) / maxf(red - idle, 1.0), 0.0, 1.0)


func _update_wheel_visuals(delta: float, fwd: Vector3) -> void:
	var v := linear_velocity.dot(fwd)
	for w in wheels:
		var spin_speed := v
		if w.driven and grounded_wheels == 0:
			spin_speed = input.throttle * 25.0
		w.update_visual(delta, spin_speed, steer_angle)


func _check_stuck(delta: float, up: Vector3, speed: float) -> void:
	if global_position.y < FALL_RESET_Y:
		_stuck_time = 0.0
		reset_requested.emit()
		return
	if up.y < 0.25 and speed < 3.0:
		_stuck_time += delta
		if _stuck_time > STUCK_RESET_TIME:
			_stuck_time = 0.0
			reset_requested.emit()
	else:
		_stuck_time = 0.0
