class_name Log
extends RefCounted
## Central logger. This is the ONLY script allowed to call print()/printerr()
## (enforced by tests/test_code_rules.gd). Static, so it also works in headless
## test runs and on the dedicated server where autoloads may not matter.

enum Level { DEBUG, INFO, WARN, ERROR }

const _LEVEL_TAGS: Array[String] = ["D", "I", "W", "E"]

static var min_level: int = Level.DEBUG
static var _configured := false


static func debug(tag: String, msg: String) -> void:
	_write(Level.DEBUG, tag, msg)


static func info(tag: String, msg: String) -> void:
	_write(Level.INFO, tag, msg)


static func warn(tag: String, msg: String) -> void:
	_write(Level.WARN, tag, msg)


static func error(tag: String, msg: String) -> void:
	_write(Level.ERROR, tag, msg)


static func _write(level: int, tag: String, msg: String) -> void:
	if not _configured:
		_configured = true
		if not OS.is_debug_build():
			min_level = Level.INFO
	if level < min_level:
		return
	var line := "[%s][%s][%s] %s" % [_timestamp(), _LEVEL_TAGS[level], tag, msg]
	if level == Level.ERROR:
		push_error(line)
		printerr(line)
	elif level == Level.WARN:
		push_warning(line)
		print(line)
	else:
		print(line)


static func _timestamp() -> String:
	var ms := Time.get_ticks_msec()
	return "%d.%03d" % [ms / 1000, ms % 1000]
