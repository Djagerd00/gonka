class_name ResultsScreen
extends CanvasLayer
## Mission results (GDD §12 "Результаты"): outcome, time, every player's row, the four
## quality criteria of this player, the rewards counting up, profile totals, and
## "Ещё раз" / "В мир". Numbers come from the server (RESULTS message).

## Shown / hidden (the world hides the touch controls meanwhile).
signal visibility_toggled(open: bool)

const COUNT_UP_S := 1.2

var net: NetClient
var results := {}

var _panel: Control
var _rewards: Label
var _status: Label
var _retry_btn: Button
var _count_t := 0.0
var _target := {"credits": 0, "xp": 0, "rep": 0}


func _ready() -> void:
	layer = 15
	visible = false


func setup(p_net: NetClient) -> void:
	net = p_net
	net.results_received.connect(show_results)
	net.mission_changed.connect(_on_mission_changed)


func show_results(r: Dictionary) -> void:
	results = r
	_build()
	visible = true
	_count_t = 0.0
	visibility_toggled.emit(true)


func close() -> void:
	if visible:
		visibility_toggled.emit(false)
	visible = false
	if _panel != null:
		_panel.queue_free()
		_panel = null


func _on_mission_changed() -> void:
	var phase := net.mission_phase()
	# Retry started a new countdown or the run was cleaned up: the screen goes away.
	if visible and phase != Mission.Phase.RESULTS and phase != Mission.Phase.FINISHING:
		close()


func _process(delta: float) -> void:
	if not visible or _rewards == null:
		return
	_count_t = minf(_count_t + delta, COUNT_UP_S)
	var k := _count_t / COUNT_UP_S
	_rewards.text = tr("RESULTS_REWARD") % [roundi(float(_target["credits"]) * k), roundi(float(_target["xp"]) * k),
		roundi(float(_target["rep"]) * k)]


func _build() -> void:
	if _panel != null:
		_panel.queue_free()
	_panel = Control.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.theme = UiTheme.get_theme()
	add_child(_panel)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(center)
	var box := PanelContainer.new()
	box.custom_minimum_size = Vector2(900, 0)
	center.add_child(box)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	box.add_child(v)

	var outcome := int(results.get("outcome", 0))
	var def := MissionRegistry.get_def(String(results.get("mission_id", "")))
	var title := UiTheme.make_label(tr("RESULTS_OUTCOME_%d" % outcome), 44,
		UiTheme.ACCENT if outcome == Mission.Outcome.SUCCESS else Color(1.0, 0.6, 0.5))
	v.add_child(title)
	var name_text := tr(def.name_key) if def != null else String(results.get("mission_id", ""))
	v.add_child(UiTheme.make_label(tr("RESULTS_SUBTITLE") % [name_text, MissionHud._fmt(int(results.get("time_ms", 0)))],
		24, UiTheme.TEXT_DIM))

	var mine := {}
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 28)
	v.add_child(grid)
	for key in ["RESULTS_COL_PLAYER", "RESULTS_COL_TIME", "RESULTS_COL_QUALITY", "RESULTS_COL_CREDITS", "RESULTS_COL_XP"]:
		grid.add_child(UiTheme.make_label(tr(key), 20, UiTheme.TEXT_DIM))
	for row: Dictionary in results.get("rows", []):
		var me := int(row["slot"]) == net.slot
		if me:
			mine = row
		var nick := String(row["nickname"])
		if int(row["slot"]) == 255:
			nick = tr(nick)
		var status := int(row["status"])
		if status != Mission.Status.OK:
			nick += " · " + tr("RESULTS_STATUS_%d" % status)
		if int(row["slot"]) == 255:
			nick += " · " + tr("RESULTS_NPC")
		if int(row.get("place", 0)) > 0:
			nick += " · " + tr("RESULTS_PLACE") % int(row["place"])
		var color := UiTheme.ACCENT if me else UiTheme.TEXT
		grid.add_child(UiTheme.make_label(nick, 24, color))
		grid.add_child(UiTheme.make_label(MissionHud._fmt(int(row["time_ms"])), 24, color))
		grid.add_child(UiTheme.make_label("%d%%" % roundi(float(row["quality"]) * 100.0), 24, color))
		grid.add_child(UiTheme.make_label("+%d" % int(row["credits"]), 24, color))
		grid.add_child(UiTheme.make_label("+%d" % int(row["xp"]), 24, color))

	if not mine.is_empty():
		var crit := HBoxContainer.new()
		crit.add_theme_constant_override("separation", 18)
		v.add_child(crit)
		var scores: Array = mine.get("scores", [0, 0, 0, 0])
		var names := ["RESULTS_TIME", "RESULTS_CARE", "RESULTS_TEAMWORK", "RESULTS_ROUTE"]
		for i in 4:
			var col := VBoxContainer.new()
			col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			col.add_child(UiTheme.make_label(tr(names[i]), 20, UiTheme.TEXT_DIM))
			var bar := ProgressBar.new()
			bar.max_value = 1.2
			bar.value = float(scores[i])
			bar.show_percentage = false
			bar.custom_minimum_size = Vector2(0, 14)
			col.add_child(bar)
			crit.add_child(col)
		_target = {"credits": int(mine["credits"]), "xp": int(mine["xp"]), "rep": int(mine["rep"])}
		_rewards = UiTheme.make_label("", 34, UiTheme.ACCENT)
		v.add_child(_rewards)
		var notes := PackedStringArray()
		if float(mine["farm"]) < 0.99:
			notes.append(tr("RESULTS_FARM") % float(mine["farm"]))
		if bool(mine["saved"]):
			notes.append(tr("RESULTS_SAVED") % [int(mine["level"]), int(mine["xp_now"]), int(mine["xp_next"]),
				int(mine["credits_total"])])
			_update_cached_profile(mine)
		else:
			notes.append(tr("RESULTS_NOT_SAVED"))
		if bool(mine.get("record", false)):
			notes.append(tr("RESULTS_RECORD"))
		if bool(mine["level_up"]):
			notes.append(tr("RESULTS_LEVEL_UP") % int(mine["level"]))
		var note := UiTheme.make_label("\n".join(notes), 22, UiTheme.TEXT_DIM)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(note)
	else:
		_rewards = null

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 16)
	v.add_child(bottom)
	_status = UiTheme.make_label("", 22, UiTheme.TEXT_DIM)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(_status)
	_retry_btn = UiTheme.make_button(tr("RESULTS_RETRY"), 260)
	_retry_btn.visible = not mine.is_empty() and int(mine.get("status", 1)) != Mission.Status.REJECTED
	_retry_btn.pressed.connect(_on_retry)
	bottom.add_child(_retry_btn)
	var back := UiTheme.make_button(tr("RESULTS_TO_WORLD"), 260)
	back.pressed.connect(_on_back)
	bottom.add_child(back)


func _on_retry() -> void:
	net.send_mission_cmd(NetProtocol.MissionCmd.RETRY)
	_retry_btn.disabled = true
	_status.text = tr("RESULTS_WAIT_RETRY")


func _on_back() -> void:
	net.send_mission_cmd(NetProtocol.MissionCmd.DISMISS)
	close()


## The lobby saved the reward: keep the cached profile (main menu line) in step.
static func _update_cached_profile(row: Dictionary) -> void:
	if Game.profile == null or Game.profile.profile.is_empty():
		return
	Game.profile.profile["credits"] = int(row["credits_total"])
	Game.profile.profile["level"] = int(row["level"])
	Game.profile.profile["xp"] = int(row["xp_now"])
	Game.profile.profile["xp_next"] = int(row["xp_next"])
