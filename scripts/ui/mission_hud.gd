class_name MissionHud
extends Control
## Mission part of the HUD (GDD §12: "цель задания, таймер"): a panel at the top with
## the mission name, timer and objective; the 3-2-1 countdown; an arrow with the
## distance to the next checkpoint; a hint when the car is near a start zone.
## Shows the server's state only.

const PANEL_WIDTH := 560.0
const NEAR_START := 30.0 # metres around a start zone where the hint appears

var net: NetClient
var view: MissionView
var car: CarController

var _panel: PanelContainer
var _title: Label
var _timer: Label
var _goal: Label
var _hold: ProgressBar
var _countdown: Label
var _arrow: MissionArrow
var _go_left := 0.0


func setup(p_net: NetClient, p_view: MissionView, p_car: CarController) -> void:
	net = p_net
	view = p_view
	car = p_car
	net.mission_event.connect(_on_event)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	_panel.add_child(v)
	var top := HBoxContainer.new()
	v.add_child(top)
	_title = UiTheme.make_label("", 24, UiTheme.ACCENT)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	top.add_child(_title)
	_timer = UiTheme.make_label("", 30)
	top.add_child(_timer)
	_goal = UiTheme.make_label("", 22)
	_goal.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_goal)
	_hold = ProgressBar.new()
	_hold.show_percentage = false
	_hold.custom_minimum_size = Vector2(0, 10)
	_hold.max_value = 1.0
	v.add_child(_hold)
	_countdown = UiTheme.make_label("", 160, UiTheme.ACCENT)
	_countdown.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_countdown.add_theme_constant_override("outline_size", 16)
	add_child(_countdown)
	_arrow = MissionArrow.new()
	add_child(_arrow)
	_panel.visible = false
	_countdown.visible = false
	_arrow.visible = false
	_ignore_mouse(self)


## The HUD must never swallow touches meant for the driving controls.
static func _ignore_mouse(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in c.get_children():
		if child is Control:
			_ignore_mouse(child)


func panel_visible() -> bool:
	return _panel.visible


func _process(delta: float) -> void:
	if net == null or car == null or not is_instance_valid(car):
		return
	_layout()
	var phase := net.mission_phase()
	var d := view.def_by_id(String(net.mission.get("mission_id", ""))) if view != null else null
	_go_left = maxf(0.0, _go_left - delta)
	_countdown.visible = false
	_arrow.visible = false
	_hold.visible = false
	match phase:
		Mission.Phase.LOBBY:
			_show_lobby(d)
		Mission.Phase.COUNTDOWN:
			_show_panel(d, "", tr("MISSION_GET_READY"))
			if net.in_mission_team():
				_countdown.visible = true
				_countdown.text = "%d" % ceili(float(net.mission_countdown_ms()) / 1000.0)
		Mission.Phase.RUNNING:
			_show_running(d)
		Mission.Phase.FINISHING:
			_show_panel(d, _fmt(net.mission_elapsed_ms()), tr("MISSION_FINISHING"))
		Mission.Phase.RESULTS:
			_panel.visible = false
		_:
			_show_idle_hint()
	if _go_left > 0.0:
		_countdown.visible = true
		_countdown.text = tr("MISSION_GO")


func _show_lobby(d: MissionDef) -> void:
	if d == null:
		_panel.visible = false
		return
	var in_zone := 0
	for p: Dictionary in net.mission.get("players", []):
		if int(p["bits"]) & Mission.Bit.IN_ZONE:
			in_zone += 1
	var online := 0
	for p in net.players:
		if bool(p.get("connected", false)):
			online += 1
	var goal := ""
	if online < d.min_players:
		goal = tr("MISSION_NEED_PLAYERS") % d.min_players
	elif online > d.max_players:
		goal = tr("MISSION_TOO_MANY") % d.max_players
	elif in_zone < online:
		goal = tr("MISSION_WAIT_ZONE") % [in_zone, online]
	elif car.speed_kmh > Mission.LOBBY_SLOW_KMH:
		goal = tr("MISSION_STOP_IN_ZONE")
	else:
		goal = tr("MISSION_STARTING")
	_show_panel(d, "", goal)


func _show_running(d: MissionDef) -> void:
	if d == null:
		_panel.visible = false
		return
	var elapsed := net.mission_elapsed_ms()
	var timer := "%s / %s" % [_fmt(elapsed), _fmt(d.time_limit_ms())]
	if not net.in_mission_team():
		_show_panel(d, timer, tr("MISSION_SPECTATING"))
		return
	if bool(net.mission.get("paused", false)):
		_show_panel(d, timer, tr("MISSION_PAUSED") % ceili(float(net.mission.get("pause_left_ms", 0)) / 1000.0))
		return
	var me := net.mission_me()
	var total := d.checkpoints.size()
	var idx := int(net.mission.get("team_next", 0)) if d.is_rally() else int(me.get("next", 0))
	var goal := ""
	if idx >= total:
		goal = tr("MISSION_WAIT_TEAM")
	else:
		var cp := d.checkpoints[idx]
		if cp.paired:
			var inside := 0
			var team := 0
			for p: Dictionary in net.mission.get("players", []):
				var bits := int(p["bits"])
				if bits & Mission.Bit.IN_TEAM and not bits & Mission.Bit.DROPPED:
					team += 1
					if bits & Mission.Bit.IN_PAIR:
						inside += 1
			goal = tr("MISSION_GOAL_PAIRED") % [idx + 1, total, inside, team]
			var hold := float(net.mission.get("paired_hold_ms", 0))
			if hold > 0.0:
				_hold.visible = true
				_hold.value = clampf((hold + float(net.now_ms() - net.mission_rx_ms)) / (d.paired_hold_s * 1000.0), 0.0, 1.0)
		elif d.type == MissionDef.TYPE_CONVOY:
			goal = tr("MISSION_GOAL_CONVOY") % [idx + 1, total, int(me.get("cargo", 0))]
		elif d.type == MissionDef.TYPE_RESCUE:
			var towing := int(net.mission.get("obj_slot", 255))
			if towing == 255:
				goal = tr("MISSION_GOAL_RESCUE_FIND")
			elif towing == net.slot:
				goal = tr("MISSION_GOAL_RESCUE_TOW")
			else:
				goal = tr("MISSION_GOAL_RESCUE_ESCORT")
		elif d.type == MissionDef.TYPE_DELIVERY:
			goal = tr("MISSION_GOAL_DELIVER") % [idx + 1, total, int(me.get("cargo", 100))]
		elif d.type == MissionDef.TYPE_CIRCUIT and d.lap_size > 0:
			goal = tr("MISSION_GOAL_LAP") % [floori(float(idx) / float(d.lap_size)) + 1, d.laps, idx % d.lap_size + 1, d.lap_size]
		elif idx == total - 1:
			goal = tr("MISSION_GOAL_FINISH")
		else:
			goal = tr("MISSION_GOAL_CP") % [idx + 1, total]
		var target := view.current_target()
		var obj: Vector3 = net.mission.get("obj", Vector3.INF)
		if d.type == MissionDef.TYPE_RESCUE and int(net.mission.get("obj_slot", 255)) != net.slot and obj != Vector3.INF:
			_arrow.visible = true
			_arrow.update_target(obj, car.global_position, get_viewport().get_camera_3d())
		elif target != null:
			_arrow.visible = true
			_arrow.update_target(target.pos, car.global_position, get_viewport().get_camera_3d())
	_show_panel(d, timer, goal)
	var left := d.time_limit_ms() - elapsed
	_timer.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4) if left < 15000 else UiTheme.TEXT)


## Free drive: near a start zone, tell what it is and how to start.
func _show_idle_hint() -> void:
	_panel.visible = false
	if view == null:
		return
	var p := car.global_position
	for d in view.defs:
		var dist := Vector2(p.x - d.start_pos.x, p.z - d.start_pos.z).length()
		if dist < d.start_radius + NEAR_START:
			var players := "%d" % d.min_players if d.min_players == d.max_players else "%d–%d" % [d.min_players, d.max_players]
			_show_panel(d, "", tr("MISSION_HINT_START") % players)
			return


func _show_panel(d: MissionDef, timer: String, goal: String) -> void:
	_panel.visible = true
	_title.text = tr(d.name_key) if d != null else ""
	_timer.text = timer
	_goal.text = goal


func _on_event(kind: int, _slot: int, _cp: int, _ms: int) -> void:
	if kind == Mission.Ev.GO:
		_go_left = 1.0


func _layout() -> void:
	var vp := get_viewport_rect().size
	var m := UiTheme.safe_margins(get_viewport())
	_panel.size = Vector2(PANEL_WIDTH, 0)
	_panel.position = Vector2((vp.x - PANEL_WIDTH) * 0.5, 12.0 + float(m["top"]))
	_countdown.size = Vector2(vp.x, 220)
	_countdown.position = Vector2(0, vp.y * 0.22)
	_arrow.position = Vector2(vp.x * 0.5 - 40.0, _panel.position.y + _panel.size.y + 8.0)


static func _fmt(ms: int) -> String:
	var t := maxi(ms, 0)
	@warning_ignore("integer_division")
	return "%d:%02d.%d" % [t / 60000, (t / 1000) % 60, (t / 100) % 10]
