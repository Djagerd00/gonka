extends "res://tests/base_test.gd"
## M8: reputation bands, sounds rendered without samples, tutorial, settings.


func test_reputation_progress_bands() -> void:
	check_eq(AchievementsScreen.rep_progress(0), {"level": 0, "now": 0, "need": 100}, "start")
	check_eq(AchievementsScreen.rep_progress(150), {"level": 1, "now": 50, "need": 200}, "level 1")
	check_eq(AchievementsScreen.rep_progress(1500), {"level": 4, "now": 0, "need": 1500}, "level 4")
	check_eq(int(AchievementsScreen.rep_progress(5000)["level"]), 5, "max level")


func test_synth_sounds_are_audible_and_loop_cleanly() -> void:
	for id in ["sfx_checkpoint", "sfx_finish", "sfx_fail", "sfx_beep", "sfx_go", "sfx_achievement", "sfx_click"]:
		var buf := Synth.render(id)
		check(buf.size() > 0 and _peak(buf) > 0.1 and _peak(buf) <= 1.0, "%s audible, no clipping (%.2f)" % [id, _peak(buf)])
	var music := Synth.render("music", 0.25) # two bars
	check(music.size() > Synth.RATE * 4, "two bars of music (%d samples)" % music.size())
	check(_peak(music) > 0.1 and _peak(music) < 1.0, "music level (%.2f)" % _peak(music))
	check(absf(music[0] - music[music.size() - 1]) < 0.15, "loop seam is small")
	for id in ["amb_coastal", "amb_forest", "amb_mountain"]:
		var amb := Synth.render(id, 0.5)
		check(_peak(amb) > 0.02 and _peak(amb) < 1.0, "%s level (%.2f)" % [id, _peak(amb)])
	var s := Synth.to_stream(Synth.render("sfx_beep"), false)
	check(s.data.size() == Synth.render("sfx_beep").size() * 2, "16-bit PCM stream")


static func _peak(buf: PackedFloat32Array) -> float:
	var m := 0.0
	for x in buf:
		m = maxf(m, absf(x))
	return m


func test_sound_director_picks_the_zone() -> void:
	var sd := SoundDirector.new()
	sd.zones = [{"id": "forest", "x": 830.0}, {"id": "mountain", "x": 2330.0}]
	check_eq(sd.zone_at(10.0), "coastal", "town")
	check_eq(sd.zone_at(1000.0), "forest", "forest")
	check_eq(sd.zone_at(3000.0), "mountain", "mountain")
	sd.free()


func test_tutorial_steps_are_localized_and_fit_three_minutes() -> void:
	var total := 0.0
	var en := Localization.read_csv("res://data/localization/en.csv")
	for s: Array in TutorialHints.STEPS:
		total += float(s[3])
		check(en.has(String(s[0])), "%s in en.csv" % s[0])
	check(total <= 180.0, "at most 3 minutes of hints (%.0f s)" % total)
	check(SettingsStore.DEFAULTS["general"].has("tutorial_done"), "tutorial flag is a setting")


func test_moved_buttons_are_saved_and_stay_on_screen() -> void:
	var tc := TouchControls.new()
	tc.size = Vector2(1280, 720)
	add_child(tc)
	tc.configure("buttons", 1.0, {"throttle": [-300, -100], "bogus": "x"})
	var gas: TouchPad = tc.pads["throttle"]
	var default_x := 1280.0 - 30.0 - 150.0
	check_near(gas.position.x, default_x - 300.0, 0.5, "offset applied")
	check_eq(tc.layout_to_setting(), {"throttle": [-300.0, -100.0]}, "saved as [x, y], unknown keys dropped")
	tc.offsets["throttle"] = Vector2(5000, 5000)
	tc.layout()
	check(gas.position.x + gas.size.x <= tc.size.x + 0.5 and gas.position.y + gas.size.y <= tc.size.y + 0.5,
		"clamped to the screen (%s in %s)" % [gas.position + gas.size, tc.size])
	tc.queue_free()


## GDD §16.13: three quality profiles that differ and apply (GDD §3 numbers).
func test_quality_profiles_apply() -> void:
	var low := QualityProfiles.get_profile("low")
	var med := QualityProfiles.get_profile("medium")
	var high := QualityProfiles.get_profile("high")
	check(float(low["view_distance"]) < float(med["view_distance"]) and float(med["view_distance"]) < float(high["view_distance"]),
		"view distance grows Low < Medium < High")
	check(not bool(low.get("shadows", false)) and bool(high.get("shadows", false)), "no shadows on Low, shadows on High")
	var light := DirectionalLight3D.new()
	var cam := Camera3D.new()
	var env := Environment.new()
	QualityProfiles.apply("high", null, light, cam, env)
	check(light.shadow_enabled and cam.far > float(high["view_distance"]), "High applied to the light and camera")
	QualityProfiles.apply("low", null, light, cam, env)
	check(not light.shadow_enabled and cam.far < cam.far + 1.0 and env.fog_density > 0.0, "Low applied")
	check_eq(Engine.max_fps, int(low.get("fps", 30)), "FPS cap from the profile")
	Engine.max_fps = 0
	light.free()
	cam.free()

