extends Control
## Main menu (GDD §12): free drive, online, garage, achievements, settings. With a lobby
## configured it shows the server profile: level and credits. The Android back button
## closes an open overlay (settings, garage, achievements) before it quits.

static var _fetched := false

var _settings: SettingsPanel
var _overlay: CanvasLayer # garage or achievements
var _profile_label: Label


func _ready() -> void:
	theme = UiTheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Events.back_requested.connect(_on_back)
	Events.locale_changed.connect(func(_l: String) -> void: _build.call_deferred())
	_build()


func _build() -> void:
	for c in get_children():
		if c != _settings:
			c.queue_free()
	add_child(UiTheme.make_background())
	move_child(get_child(get_child_count() - 1), 0)

	var margins := UiTheme.safe_margins(get_viewport())
	var m_left: float = margins["left"]
	var m_right: float = margins["right"]
	var m_top: float = margins["top"]
	var m_bottom: float = margins["bottom"]
	var root := MarginContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("margin_left", int(48.0 + m_left))
	root.add_theme_constant_override("margin_right", int(48.0 + m_right))
	root.add_theme_constant_override("margin_top", int(36.0 + m_top))
	root.add_theme_constant_override("margin_bottom", int(20.0 + m_bottom))
	add_child(root)

	var outer := VBoxContainer.new()
	root.add_child(outer)

	var h := HBoxContainer.new()
	h.size_flags_vertical = Control.SIZE_EXPAND_FILL
	h.add_theme_constant_override("separation", 40)
	outer.add_child(h)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(left)
	left.add_child(UiTheme.make_label(tr("APP_TITLE"), UiTheme.FONT_SIZE_TITLE))
	left.add_child(UiTheme.make_label(tr("APP_SUBTITLE"), 30, UiTheme.TEXT_DIM))
	var note := UiTheme.make_label(tr("MENU_MILESTONE_NOTE"), 22, UiTheme.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(420, 0)
	left.add_child(note)
	_profile_label = UiTheme.make_label("", 26, UiTheme.ACCENT)
	left.add_child(_profile_label)
	_show_profile()
	_refresh_profile()

	var buttons := VBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 18)
	h.add_child(buttons)

	var drive := UiTheme.make_button(tr("MENU_FREE_DRIVE"), 460)
	drive.pressed.connect(Game.goto_world.bind(Game.DEFAULT_MAP))
	buttons.add_child(drive)
	var online := UiTheme.make_button(tr("MENU_ONLINE"), 460)
	online.pressed.connect(Game.goto_online_menu.bind(""))
	buttons.add_child(online)
	var garage_btn := UiTheme.make_button(tr("MENU_GARAGE"), 460)
	garage_btn.pressed.connect(_open_garage)
	buttons.add_child(garage_btn)
	var ach_btn := UiTheme.make_button(tr("MENU_ACHIEVEMENTS"), 460)
	ach_btn.pressed.connect(_open_achievements)
	buttons.add_child(ach_btn)
	var settings_btn := UiTheme.make_button(tr("MENU_SETTINGS"), 460)
	settings_btn.pressed.connect(_open_settings)
	buttons.add_child(settings_btn)
	var quit := UiTheme.make_button(tr("MENU_QUIT"), 460)
	quit.pressed.connect(Game.quit_game)
	buttons.add_child(quit)

	var version := UiTheme.make_label(tr("MENU_VERSION") % Game.VERSION, 18, UiTheme.TEXT_DIM)
	version.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	outer.add_child(version)
	if is_instance_valid(_settings):
		move_child(_settings, get_child_count() - 1)


func _show_profile() -> void:
	var p: Dictionary = Game.profile.profile if Game.profile != null else {}
	_profile_label.visible = not p.is_empty()
	if not p.is_empty():
		_profile_label.text = tr("MENU_PROFILE") % [int(p.get("level", 1)), int(p.get("xp", 0)),
			int(p.get("xp_next", Xp.to_next(int(p.get("level", 1))))), int(p.get("credits", 0))]


## Loads the server profile once per launch (the results screen keeps it current).
func _refresh_profile() -> void:
	var url := Settings.get_string("network", "lobby_url")
	if _fetched or url == "" or Game.profile == null:
		return
	_fetched = true
	Game.profile.set_base_url(url)
	var r: Dictionary = await Game.profile.ensure_profile(Game.device_id(), Game.nickname())
	if bool(r.get("ok", false)):
		Settings.set_value("network", "profile_token", Game.profile.token)
		var chosen := String(Game.profile.profile.get("selected_car", ""))
		if Game.profile.owned_cars().has(chosen):
			Game.set_selected_car(chosen)
	if is_instance_valid(_profile_label):
		_show_profile()


func _open_garage() -> void:
	var g := GarageScreen.new()
	_overlay = g
	add_child(g)
	g.closed.connect(func(_changed: bool) -> void: _show_profile())


func _open_achievements() -> void:
	if Game.profile != null and Game.profile.token != "":
		await Game.profile.refresh()
	var a := AchievementsScreen.new()
	_overlay = a
	add_child(a)
	a.closed.connect(_show_profile)


func _open_settings() -> void:
	if is_instance_valid(_settings):
		return
	_settings = SettingsPanel.new()
	add_child(_settings)


func _on_back() -> void:
	if is_instance_valid(_settings):
		_settings.close()
		return
	if is_instance_valid(_overlay) and not _overlay.is_queued_for_deletion():
		_overlay.call("_close") # garage / achievements: back closes them, not the game
		return
	Game.quit_game()
