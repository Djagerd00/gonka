class_name CarInput
extends Node
## Driver input for one car. PLAYER reads input actions (keyboard, gamepad and
## the touch controls, which press the same actions) plus optional tilt.
## SCRIPTED takes target_* values from code (tests, bots, replays).
## CarController calls update_input() at the start of its physics step.

enum Source { PLAYER, SCRIPTED }

## GDD §7.1: steering rises 0 -> 1 in 0.15 s and comes back faster.
const STEER_UP_TIME := 0.15
const STEER_DOWN_TIME := 0.10
## GDD §7.1: tilt dead zone 3 degrees.
const TILT_DEADZONE_DEG := 3.0
const TILT_FULL_DEG := 25.0

var source: int = Source.PLAYER

# Output, read by CarController.
var steer := 0.0 # -1 left .. +1 right (ramped)
var throttle := 0.0
var brake := 0.0
var nitro := false
var handbrake := false

# SCRIPTED targets.
var target_steer := 0.0
var target_throttle := 0.0
var target_brake := 0.0
var target_nitro := false
var target_handbrake := false

# Options (set from Settings by the world).
var tilt_enabled := false
var tilt_invert := false
var tilt_zero_deg := 0.0
var tilt_sensitivity := 1.0
var auto_gas := false
var steer_speed := 1.0


func update_input(delta: float) -> void:
	var s_target := 0.0
	if source == Source.PLAYER:
		s_target = Input.get_action_strength("steer_right") - Input.get_action_strength("steer_left")
		if tilt_enabled:
			s_target += tilt_to_steer(raw_tilt_deg() - tilt_zero_deg, tilt_invert, tilt_sensitivity)
		throttle = Input.get_action_strength("throttle")
		brake = Input.get_action_strength("brake")
		if auto_gas and brake < 0.05:
			throttle = 1.0
		nitro = Input.is_action_pressed("nitro")
		handbrake = Input.is_action_pressed("handbrake")
	else:
		s_target = target_steer
		throttle = clampf(target_throttle, 0.0, 1.0)
		brake = clampf(target_brake, 0.0, 1.0)
		nitro = target_nitro
		handbrake = target_handbrake
	steer = ramp_steer(steer, clampf(s_target, -1.0, 1.0), delta, steer_speed)


## Moves `current` toward `target`: 0.15 s for 0 -> 1, 0.10 s when releasing or reversing.
static func ramp_steer(current: float, target: float, delta: float, speed_mult: float = 1.0) -> float:
	var returning := absf(target) < absf(current) or (current != 0.0 and signf(target) != signf(current))
	var full_time := STEER_DOWN_TIME if returning else STEER_UP_TIME
	var rate := delta * maxf(speed_mult, 0.1) / full_time
	return move_toward(current, target, rate)


## Device roll angle in degrees (landscape: tilting like a steering wheel).
static func raw_tilt_deg() -> float:
	var a := Input.get_accelerometer()
	if a.length_squared() < 0.01:
		return 0.0
	return rad_to_deg(atan2(a.x, sqrt(a.y * a.y + a.z * a.z)))


static func tilt_to_steer(angle_deg: float, invert: bool = false, sensitivity: float = 1.0) -> float:
	var a := -angle_deg if invert else angle_deg
	var mag := absf(a)
	if mag <= TILT_DEADZONE_DEG:
		return 0.0
	var full := TILT_FULL_DEG / maxf(sensitivity, 0.1)
	var v := clampf((mag - TILT_DEADZONE_DEG) / maxf(full - TILT_DEADZONE_DEG, 1.0), 0.0, 1.0)
	return v * signf(a)


func reset() -> void:
	steer = 0.0
	throttle = 0.0
	brake = 0.0
	nitro = false
	handbrake = false
