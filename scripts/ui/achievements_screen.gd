class_name AchievementsScreen
extends CanvasLayer
## Achievements and reputation (GDD §10.3, §10.4, §12): five reputation branches with
## their level bars, then every achievement with progress and reward. All numbers come
## from the lobby profile ("stat_values", "achievements", "reputation"); the lobby
## decides what is unlocked. From the main menu.

signal closed

const REP_BRANCHES: Array[String] = ["street", "rally", "offroad", "delivery", "cooperation"]
const REP_THRESHOLDS: Array[int] = [100, 300, 700, 1500, 3000]

var _root: Control


func _ready() -> void:
	layer = 25
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


## Level 0..5 and the points of the current band (GDD §10.3).
static func rep_progress(points: int) -> Dictionary:
	var level := 0
	for t in REP_THRESHOLDS:
		if points >= t:
			level += 1
	if level >= REP_THRESHOLDS.size():
		return {"level": level, "now": 0, "need": 0}
	var lo := 0 if level == 0 else REP_THRESHOLDS[level - 1]
	return {"level": level, "now": points - lo, "need": REP_THRESHOLDS[level] - lo}


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.theme = UiTheme.get_theme()
	add_child(_root)
	_root.add_child(UiTheme.make_background())
	var m := UiTheme.safe_margins(get_viewport())
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", int(40.0 + float(m["left"])))
	margin.add_theme_constant_override("margin_right", int(40.0 + float(m["right"])))
	margin.add_theme_constant_override("margin_top", int(20.0 + float(m["top"])))
	margin.add_theme_constant_override("margin_bottom", int(16.0 + float(m["bottom"])))
	_root.add_child(margin)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 12)
	margin.add_child(outer)
	var top := HBoxContainer.new()
	outer.add_child(top)
	var title := UiTheme.make_label(tr("ACH_TITLE"), 40)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var back := UiTheme.make_button(tr("BACK"), 220)
	back.pressed.connect(_close)
	top.add_child(back)

	var p: Dictionary = Game.profile.profile if Game.profile != null else {}
	if p.is_empty():
		var l := UiTheme.make_label(tr("ACH_OFFLINE"), 26, UiTheme.TEXT_DIM)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		outer.add_child(l)
	var h := HBoxContainer.new()
	h.size_flags_vertical = Control.SIZE_EXPAND_FILL
	h.add_theme_constant_override("separation", 28)
	outer.add_child(h)
	h.add_child(_reputation_panel(p))
	h.add_child(_achievement_list(p))


func _reputation_panel(p: Dictionary) -> Control:
	var v := VBoxContainer.new()
	v.custom_minimum_size = Vector2(360, 0)
	v.add_theme_constant_override("separation", 10)
	v.add_child(UiTheme.make_label(tr("REP_TITLE"), 30, UiTheme.ACCENT))
	var rep: Dictionary = p.get("reputation", {})
	for b in REP_BRANCHES:
		var pr := rep_progress(int(rep.get(b, 0)))
		v.add_child(UiTheme.make_label(tr("REP_" + b.to_upper()), 24))
		var bar := ProgressBar.new()
		bar.custom_minimum_size = Vector2(340, 18)
		bar.show_percentage = false
		bar.max_value = maxf(1.0, float(pr["need"]))
		bar.value = float(pr["now"]) if int(pr["need"]) > 0 else bar.max_value
		v.add_child(bar)
		var txt := tr("REP_LEVEL_MAX") if int(pr["need"]) == 0 else tr("REP_LEVEL") % [int(pr["level"]), int(pr["now"]),
			int(pr["need"])]
		v.add_child(UiTheme.make_label(txt, 20, UiTheme.TEXT_DIM))
	return v


func _achievement_list(p: Dictionary) -> Control:
	var defs := ProfileClient.achievement_defs()
	var have: Array = p.get("achievements", [])
	var values: Dictionary = p.get("stat_values", {})
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(UiTheme.make_label(tr("ACH_COUNT") % [have.size(), defs.size()], 26, UiTheme.ACCENT))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 8)
	scroll.add_child(rows)
	# Unlocked first, then by progress.
	var sorted := defs.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := have.has(a["id"])
		var db := have.has(b["id"])
		if da != db:
			return da
		return _ratio(a, values) > _ratio(b, values))
	for a: Dictionary in sorted:
		rows.add_child(_row(a, have.has(a["id"]), values))
	return v


static func _ratio(a: Dictionary, values: Dictionary) -> float:
	return clampf(float(values.get(String(a["stat"]), 0)) / float(a["goal"]), 0.0, 1.0)


func _row(a: Dictionary, done: bool, values: Dictionary) -> Control:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.3, 0.2, 0.9) if done else UiTheme.PANEL
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", sb)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	panel.add_child(h)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var key := "ACH_" + String(a["id"]).to_upper()
	text.add_child(UiTheme.make_label(tr(key), 24, UiTheme.ACCENT if done else UiTheme.TEXT))
	text.add_child(UiTheme.make_label(tr(key + "_DESC"), 20, UiTheme.TEXT_DIM))
	h.add_child(text)
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(200, 0)
	var goal := float(a["goal"])
	var now := minf(float(values.get(String(a["stat"]), 0)), goal)
	var status := tr("ACH_DONE") if done else tr("ACH_PROGRESS") % [_num(now), _num(goal)]
	right.add_child(UiTheme.make_label(status, 22, UiTheme.TEXT if done else UiTheme.TEXT_DIM))
	right.add_child(UiTheme.make_label(tr("ACH_REWARD") % int(a["credits"]), 20, UiTheme.ACCENT))
	h.add_child(right)
	return panel


static func _num(x: float) -> String:
	return str(int(x)) if is_equal_approx(x, roundf(x)) else "%.1f" % x


## Also called by the main menu on the Android back button.
func close() -> void:
	_close()


func _close() -> void:
	closed.emit()
	queue_free()
