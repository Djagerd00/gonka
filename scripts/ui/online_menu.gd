extends Control
## "Online" screen (GDD §12 main menu → Онлайн): via the internet lobby (create a room
## or join by code) or inside one Wi-Fi network (host on this phone / direct IP).

var _status: Label
var _nick: LineEdit
var _code: LineEdit
var _addr: LineEdit
var _buttons: Array[Button] = []
var _busy := false


func _ready() -> void:
	theme = UiTheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Events.back_requested.connect(_on_back)
	Game.net.joined.connect(_on_joined)
	Game.net.join_failed.connect(_on_join_failed)
	_build()
	if Game.online_notice != "":
		_set_status(Game.online_notice, true)
		Game.online_notice = ""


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
	top.add_theme_constant_override("separation", 16)
	v.add_child(top)
	var title := UiTheme.make_label(tr("ONLINE_TITLE"), 44)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	top.add_child(UiTheme.make_label(tr("ONLINE_NICK"), 24, UiTheme.TEXT_DIM))
	_nick = _line_edit(Game.nickname(), 260)
	_nick.max_length = 16
	_nick.text_changed.connect(func(t: String) -> void: Settings.set_value("network", "nickname", t.strip_edges()))
	top.add_child(_nick)

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 24)
	v.add_child(cols)

	# Via the internet lobby.
	var lobby_url := Settings.get_string("network", "lobby_url")
	var left := _column(cols, tr("ONLINE_INTERNET"))
	var create := UiTheme.make_button(tr("ONLINE_CREATE"), 420)
	create.pressed.connect(_create_online)
	left.add_child(create)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	left.add_child(row)
	_code = _line_edit(Settings.get_string("network", "last_code"), 180)
	_code.placeholder_text = tr("ONLINE_CODE_HINT")
	_code.max_length = 6
	row.add_child(_code)
	var join := UiTheme.make_button(tr("ONLINE_JOIN"), 220)
	join.pressed.connect(_join_online)
	row.add_child(join)
	if lobby_url == "":
		create.disabled = true
		join.disabled = true
		var hint := UiTheme.make_label(tr("ONLINE_NO_LOBBY"), 20, UiTheme.TEXT_DIM)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.custom_minimum_size = Vector2(420, 0)
		left.add_child(hint)
	else:
		_buttons.append(create)
		_buttons.append(join)

	# Same Wi-Fi network, no lobby.
	var right := _column(cols, tr("ONLINE_LAN"))
	var host := UiTheme.make_button(tr("ONLINE_LAN_HOST"), 420)
	host.pressed.connect(_lan_host)
	right.add_child(host)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 10)
	right.add_child(row2)
	_addr = _line_edit(Settings.get_string("network", "last_direct"), 220)
	_addr.placeholder_text = tr("ONLINE_ADDR_HINT")
	row2.add_child(_addr)
	var direct := UiTheme.make_button(tr("ONLINE_CONNECT"), 200)
	direct.pressed.connect(_join_direct)
	row2.add_child(direct)
	_buttons.append(host)
	_buttons.append(direct)

	var bottom := HBoxContainer.new()
	v.add_child(bottom)
	_status = UiTheme.make_label("", 24, UiTheme.TEXT_DIM)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bottom.add_child(_status)
	var back := UiTheme.make_button(tr("ONLINE_BACK"), 220)
	back.pressed.connect(_on_back)
	bottom.add_child(back)


func _column(parent: Container, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel.add_child(col)
	col.add_child(UiTheme.make_label(title, 30, UiTheme.ACCENT))
	return col


static func _line_edit(text: String, width: float) -> LineEdit:
	var e := LineEdit.new()
	e.text = text
	e.custom_minimum_size = Vector2(width, 64)
	e.add_theme_font_size_override("font_size", 28)
	return e


# --- actions --------------------------------------------------------------------

func _create_online() -> void:
	var ok: bool = await _ensure_profile()
	if not ok:
		return
	_set_status(tr("ONLINE_CREATING"))
	var r: Dictionary = await Game.profile.create_room(Game.selected_car_id)
	_connect_from_lobby(r)


func _join_online() -> void:
	var code := _code.text.strip_edges().to_upper()
	if code.length() != 6:
		_set_status(tr("ONLINE_BAD_CODE"), true)
		return
	Settings.set_value("network", "last_code", code)
	var ok: bool = await _ensure_profile()
	if not ok:
		return
	_set_status(tr("ONLINE_JOINING") % code)
	var r: Dictionary = await Game.profile.join_room(code, Game.selected_car_id)
	_connect_from_lobby(r)


func _ensure_profile() -> bool:
	_set_busy(true)
	_set_status(tr("ONLINE_CONTACTING"))
	Game.profile.set_base_url(Settings.get_string("network", "lobby_url"))
	var r: Dictionary = await Game.profile.ensure_profile(Game.device_id(), Game.nickname())
	if not bool(r["ok"]):
		_fail_lobby(r)
		return false
	Settings.set_value("network", "profile_token", Game.profile.token)
	return true


func _connect_from_lobby(r: Dictionary) -> void:
	if not bool(r["ok"]):
		_fail_lobby(r)
		return
	var d: Dictionary = r["data"]
	var err := Game.join_server(String(d["host"]), int(d["port"]), String(d["join_ticket"]), String(d["code"]))
	if err != OK:
		_set_status(tr("ONLINE_CONNECT_ERROR"), true)
		_set_busy(false)
		return
	_set_status(tr("ONLINE_CONNECTING") % [String(d["host"]), int(d["port"])])


func _lan_host() -> void:
	_set_busy(true)
	var err := Game.start_lan_host()
	if err != OK:
		_set_status(tr("ONLINE_HOST_ERROR") % error_string(err), true)
		_set_busy(false)
		return
	_set_status(tr("ONLINE_HOSTING"))


func _join_direct() -> void:
	var text := _addr.text.strip_edges()
	if text == "":
		_set_status(tr("ONLINE_BAD_ADDR"), true)
		return
	var host := text
	var port := NetProtocol.DEFAULT_PORT
	var colon := text.rfind(":")
	if colon > 0:
		host = text.substr(0, colon)
		port = int(text.substr(colon + 1))
	if host == "" or port <= 0 or port > 65535:
		_set_status(tr("ONLINE_BAD_ADDR"), true)
		return
	Settings.set_value("network", "last_direct", text)
	_set_busy(true)
	if Game.join_server(host, port, "", NetProtocol.DIRECT_ROOM) != OK:
		_set_status(tr("ONLINE_CONNECT_ERROR"), true)
		_set_busy(false)
		return
	_set_status(tr("ONLINE_CONNECTING") % [host, port])


func _on_joined(_slot: int, _resume: bool) -> void:
	Game.goto_room()


func _on_join_failed(reason: int) -> void:
	Game.stop_lan_host()
	_set_status(tr("NET_FAIL_%d" % reason) if reason > 0 else tr("ONLINE_CONNECT_ERROR"), true)
	_set_busy(false)


func _fail_lobby(r: Dictionary) -> void:
	var e := String(r.get("error", ""))
	var key := "LOBBY_ERR_" + e.to_upper()
	var text := tr(key)
	if text == key:
		text = tr("LOBBY_ERR_GENERIC") % e
	_set_status(text, true)
	_set_busy(false)


func _set_status(text: String, is_error: bool = false) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", Color(1.0, 0.6, 0.5) if is_error else UiTheme.TEXT_DIM)


func _set_busy(value: bool) -> void:
	_busy = value
	for b in _buttons:
		b.disabled = value


func _on_back() -> void:
	Game.leave_online()
	Game.goto_menu()
