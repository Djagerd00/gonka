extends Node
## Base class for headless tests (tests/run_all.gd). Test files extend this by
## path and define methods named test_*. Methods may await (physics tests).

const PHYSICS_DT := 1.0 / 60.0

var failures: Array[String] = []
var current_test := ""
var _fail_count_at_start := 0


func begin_test(test_name: String) -> void:
	current_test = test_name
	_fail_count_at_start = failures.size()


func current_failed() -> bool:
	return failures.size() > _fail_count_at_start


func fail(msg: String) -> void:
	failures.append("%s: %s" % [current_test, msg])


func check(cond: bool, msg: String) -> bool:
	if not cond:
		fail(msg)
	return cond


func check_eq(actual: Variant, expected: Variant, msg: String = "") -> bool:
	var ok: bool = typeof(actual) == typeof(expected) and actual == expected
	if not ok and typeof(actual) in [TYPE_INT, TYPE_FLOAT] and typeof(expected) in [TYPE_INT, TYPE_FLOAT]:
		ok = is_equal_approx(float(actual), float(expected))
	if not ok:
		fail("%s expected <%s> got <%s>" % [msg, str(expected), str(actual)])
	return ok


func check_near(actual: float, expected: float, tolerance: float, msg: String = "") -> bool:
	var ok := absf(actual - expected) <= tolerance
	if not ok:
		fail("%s expected %.4f ± %.4f, got %.4f" % [msg, expected, tolerance, actual])
	return ok


## Relative tolerance check (0.1 = ±10%).
func check_rel(actual: float, expected: float, rel: float, msg: String = "") -> bool:
	return check_near(actual, expected, absf(expected) * rel, msg)


func wait_physics(frames: int) -> void:
	for _i in frames:
		await get_tree().physics_frame
