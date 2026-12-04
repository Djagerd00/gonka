extends Control
## Room lobby (GDD §12 "Лобби комнаты"): room code (copy), players 1-4 with car,
## colour and readiness, "Ready" toggle, "Start" for the host, "Leave".
## Share via Android intent is deferred (docs/CUTS.md); the code is copied to the clipboard.

var _list: VBoxContainer
var _ready_btn: Button
var _start_btn: Button
var _status: Label
var _is_ready := false


func _ready() -> void:
	theme = UiTheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Events.back_requested.connect(_leave)
	Game.net.roster_changed.connect(_refresh)
	Game.net.join_failed.connect(_on_failed)
	Game.net.gave_up.connect(_on_gave_up)
	Game.net.connection_lost.connect(func() -> void: _status.text = tr("NET_LOST"))
	Game.net.reconnected.connect(func() -> void: _status.text = "")
	_build()
	_refresh()


func _build() -> void:
	add_child(UiTheme.make_background())
	var m := UiTheme.safe_margins(get_viewport())
	var root := MarginContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("margin_left", int(40.0 + float(m["left"])))
	root.add_theme_constant_override("margin_right", int(40.0 + float(m["right"])))
	root.add_theme_constant_override("margin_top", int(24.0 + float(m["top"])))
	root.add_theme_constant_override("margin_bottom", int(20.0 + float(m["bottom"])))
	add_child(root)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	root.add_child(v)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 18)
	v.add_child(top)
	var code := Game.net.room_code
	var title := UiTheme.make_label(tr("ROOM_TITLE") % code, 44)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	if code != NetProtocol.DIRECT_ROOM:
		var copy := UiTheme.make_button(tr("ROOM_COPY"), 300)
		copy.pressed.connect(func() -> void:
			DisplayServer.clipboard_set(code)
			_status.text = tr("ROOM_COPIED")
		)
		top.add_child(copy)

	if Game.lan_server != null:
		var ips := Game.local_ipv4()
		var addr := ", ".join(ips) if not ips.is_empty() else "?"
		var lan := UiTheme.make_label(tr("ROOM_LAN_ADDR") % [addr, NetProtocol.DEFAULT_PORT], 26, UiTheme.ACCENT)
		lan.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(lan)

	var panel := PanelContainer.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(panel)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 10)
	panel.add_child(_list)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 16)
	v.add_child(bottom)
	_status = UiTheme.make_label("", 22, UiTheme.TEXT_DIM)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bottom.add_child(_status)
	var leave := UiTheme.make_button(tr("ROOM_LEAVE"), 220)
	leave.pressed.connect(_leave)
	bottom.add_child(leave)
	_ready_btn = UiTheme.make_button(tr("ROOM_READY"), 240)
	_ready_btn.toggle_mode = true
	_ready_btn.toggled.connect(_on_ready_toggled)
	bottom.add_child(_ready_btn)
	_start_btn = UiTheme.make_button(tr("ROOM_START"), 260)
	_start_btn.pressed.connect(_on_start)
	bottom.add_child(_start_btn)


func _refresh() -> void:
	if _list == null:
		return
	for c in _list.get_children():
		c.queue_free()
	var everyone_ready := true
	for p in Game.net.players:
		var slot := int(p["slot"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 16)
		var swatch := ColorRect.new()
		swatch.color = p.get("color", Color.WHITE)
		swatch.custom_minimum_size = Vector2(36, 36)
		row.add_child(swatch)
		var nick := String(p["nickname"])
		if slot == Game.net.slot:
			nick = tr("ROOM_YOU") % nick
		var name_label := UiTheme.make_label(nick, 30)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		var def := VehicleRegistry.get_def(String(p["car_id"]))
		row.add_child(UiTheme.make_label(tr(def.display_name_key) if def != null else String(p["car_id"]), 24, UiTheme.TEXT_DIM))
		var state_key := "ROOM_NOT_READY"
		if not bool(p["connected"]):
			state_key = "ROOM_NO_LINK"
		elif bool(p["ready"]):
			state_key = "ROOM_IS_READY"
		if slot == Game.net.host_slot:
			row.add_child(UiTheme.make_label(tr("ROOM_HOST"), 24, UiTheme.ACCENT))
		row.add_child(UiTheme.make_label(tr(state_key), 24))
		_list.add_child(row)
		if slot != Game.net.slot and bool(p["connected"]) and not bool(p["ready"]):
			everyone_ready = false
	var host := Game.net.is_host()
	_start_btn.visible = host
	_start_btn.disabled = not everyone_ready
	_ready_btn.visible = not host
	if host:
		_status.text = tr("ROOM_HINT_HOST") if everyone_ready else tr("ROOM_WAIT_READY")
	else:
		_status.text = tr("ROOM_HINT_GUEST")


func _on_ready_toggled(on: bool) -> void:
	_is_ready = on
	Game.net.send_ready(on)


func _on_start() -> void:
	_start_btn.disabled = true
	Game.net.send_start(Game.DEFAULT_MAP)


func _on_failed(reason: int) -> void:
	Game.goto_online_menu(tr("NET_FAIL_%d" % reason))


func _on_gave_up() -> void:
	Game.goto_online_menu(tr("NET_GAVE_UP"))


func _leave() -> void:
	Game.leave_online()
	Game.goto_online_menu()
