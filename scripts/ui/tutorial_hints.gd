class_name TutorialHints
extends Node
## First drive tutorial (GDD §15 M8: "первые 3 минуты — туториал-подсказки"): a short
## chain of hints shown through the HUD toast line. Each step waits for the player to
## do it (or for a timeout), then the next one. Shown once; reset in the settings.

## [hint key, done condition, min seconds, max seconds]
const STEPS: Array = [
	["TUT_GAS", "speed_20", 3.0, 25.0],
	["TUT_STEER", "steered", 3.0, 20.0],
	["TUT_CAMERA", "", 6.0, 6.0],
	["TUT_RESET", "", 6.0, 6.0],
	["TUT_NITRO", "", 6.0, 6.0],
	["TUT_MAP", "", 7.0, 7.0],
	["TUT_MISSIONS", "", 8.0, 8.0],
	["TUT_GARAGE", "", 7.0, 7.0],
	["TUT_ONLINE", "", 7.0, 7.0],
]

var car: CarController
var hud: Node # needs show_toast(text, seconds)
var step := -1
var _t := 0.0
var _steer_t := 0.0


static func needed() -> bool:
	return not Settings.get_bool("general", "tutorial_done")


func setup(p_car: CarController, p_hud: Node) -> void:
	car = p_car
	hud = p_hud
	_next()


func _process(delta: float) -> void:
	if step < 0 or step >= STEPS.size() or car == null or not is_instance_valid(car):
		return
	_t += delta
	if absf(car.input.steer) > 0.3:
		_steer_t += delta
	var s: Array = STEPS[step]
	var done := _t >= float(s[3])
	if _t >= float(s[2]):
		match String(s[1]):
			"speed_20":
				done = done or car.speed_kmh > 20.0
			"steered":
				done = done or _steer_t > 1.0
			_:
				done = done or _t >= float(s[2])
	if done:
		_next()
	elif _t > 0.0 and fmod(_t, 4.0) < delta and String(s[1]) != "":
		hud.show_toast(tr(String(s[0])), 4.5) # keep the waiting hint on screen


func _next() -> void:
	step += 1
	_t = 0.0
	if step >= STEPS.size():
		Settings.set_value("general", "tutorial_done", true)
		set_process(false)
		return
	var s: Array = STEPS[step]
	hud.show_toast(tr(String(s[0])), float(s[3]) + 0.5)
