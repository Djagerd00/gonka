class_name InputSetup
extends RefCounted
## Creates the input actions in code (keyboard + gamepad for desktop testing).
## Touch controls press the same actions via Input.action_press(), so the car
## only ever reads actions. Called by Game on start and by the test runner.

const ACTIONS := {
	"steer_left": {"keys": [KEY_A, KEY_LEFT], "axis": [JOY_AXIS_LEFT_X, -1.0]},
	"steer_right": {"keys": [KEY_D, KEY_RIGHT], "axis": [JOY_AXIS_LEFT_X, 1.0]},
	"throttle": {"keys": [KEY_W, KEY_UP], "axis": [JOY_AXIS_TRIGGER_RIGHT, 1.0]},
	"brake": {"keys": [KEY_S, KEY_DOWN], "axis": [JOY_AXIS_TRIGGER_LEFT, 1.0]},
	"nitro": {"keys": [KEY_SHIFT], "button": JOY_BUTTON_A},
	"handbrake": {"keys": [KEY_SPACE], "button": JOY_BUTTON_X},
	"reset_car": {"keys": [KEY_R], "button": JOY_BUTTON_Y},
	"pause": {"keys": [KEY_ESCAPE, KEY_P], "button": JOY_BUTTON_START},
	"toggle_debug": {"keys": [KEY_F3]},
}


static func ensure_actions() -> void:
	for action_name in ACTIONS:
		var action := StringName(action_name)
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, 0.2)
		var spec: Dictionary = ACTIONS[action_name]
		for code in spec.get("keys", []):
			var ev := InputEventKey.new()
			ev.physical_keycode = code
			InputMap.action_add_event(action, ev)
		if spec.has("axis"):
			var axis_spec: Array = spec["axis"]
			var jm := InputEventJoypadMotion.new()
			jm.axis = axis_spec[0]
			jm.axis_value = axis_spec[1]
			InputMap.action_add_event(action, jm)
		if spec.has("button"):
			var jb := InputEventJoypadButton.new()
			jb.button_index = spec["button"]
			InputMap.action_add_event(action, jb)


## Releases every car action (used when pausing so no key/finger stays "stuck").
static func release_all() -> void:
	for action_name in ACTIONS:
		Input.action_release(StringName(action_name))
