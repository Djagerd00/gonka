extends SceneTree
## Headless test runner (GDD §14).
##   godot --headless --path . --fixed-fps 60 -s res://tests/run_all.gd
##   ... -- --only=vehicle      (run files whose name contains "vehicle")
## Exit code 0 = all green, 1 = failures. Run tools/ci/import.sh once first so
## the global class cache exists.
## Note: autoloads are fetched with get_node() here because this script is
## compiled before they are registered.

const TEST_DIR := "res://tests"
const SETTINGS_PATH := "user://settings_test.cfg"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await process_frame
	InputSetup.ensure_actions()
	var settings := root.get_node_or_null("Settings")
	if settings != null:
		settings.call("use_path", SETTINGS_PATH)
		settings.get("store").call("reset_to_defaults")
		settings.call("set_value", "graphics", "quality", "low")

	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.substr(7)

	var files := Array(DirAccess.get_files_at(TEST_DIR))
	files.sort()
	var total := 0
	var failed_tests := 0
	var all_failures: Array[String] = []
	var t_start := Time.get_ticks_msec()
	for f in files:
		var fname: String = f
		if not (fname.begins_with("test_") and fname.ends_with(".gd")):
			continue
		if only != "" and not fname.contains(only):
			continue
		var script := load("%s/%s" % [TEST_DIR, fname]) as GDScript
		if script == null or not script.can_instantiate():
			all_failures.append("%s: cannot load (parse error?)" % fname)
			failed_tests += 1
			continue
		var inst: Object = script.new()
		var node := inst as Node
		if node == null:
			all_failures.append("%s: test must extend tests/base_test.gd" % fname)
			failed_tests += 1
			continue
		node.name = fname.get_basename()
		root.add_child(node)
		for m in node.get_method_list():
			var mname: String = m["name"]
			if not mname.begins_with("test_"):
				continue
			node.call("begin_test", mname)
			var t0 := Time.get_ticks_msec()
			await node.call(mname)
			total += 1
			var ok: bool = not bool(node.call("current_failed"))
			if not ok:
				failed_tests += 1
			Log.info("test", "%s %s/%s (%d ms)" % ["PASS" if ok else "FAIL", fname, mname, Time.get_ticks_msec() - t0])
		var fails: Array = node.get("failures")
		for msg in fails:
			all_failures.append("%s: %s" % [fname, String(msg)])
		node.queue_free()
		await process_frame
		Engine.max_fps = 0

	for msg in all_failures:
		Log.error("test", msg)
	Log.info("test", "%d tests, %d failed, %.1f s" % [total, failed_tests, (Time.get_ticks_msec() - t_start) / 1000.0])
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))
	quit(1 if failed_tests > 0 or total == 0 else 0)
