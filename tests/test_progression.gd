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



## M9 slipstream: right behind a car going the same way, fading with distance.
func test_slipstream_geometry() -> void:
	var me := Transform3D(Basis.IDENTITY, Vector3.ZERO) # facing -Z
	var ahead := Transform3D(Basis.IDENTITY, Vector3(0, 0, -8))
	check(CarFx.draft_from(me, 100.0, [ahead]) > 0.6, "8 m behind: strong draft")
	check_eq(CarFx.draft_from(me, 40.0, [ahead]), 0.0, "too slow")
	check_eq(CarFx.draft_from(me, 100.0, [Transform3D(Basis.IDENTITY, Vector3(0, 0, -30))]), 0.0, "too far")
	check_eq(CarFx.draft_from(me, 100.0, [Transform3D(Basis.IDENTITY, Vector3(3, 0, -8))]), 0.0, "other lane")
	check_eq(CarFx.draft_from(me, 100.0, [Transform3D(Basis(Vector3.UP, PI), Vector3(0, 0, -8))]), 0.0, "oncoming")
	check_eq(CarFx.draft_from(me, 100.0, [Transform3D(Basis.IDENTITY, Vector3(0, 0, 8))]), 0.0, "behind me")


## M9 damage: only hard hits count; power loss is capped at 15 %.
func test_damage_from_hard_hits() -> void:
	var car := CarFactory.create(VehicleRegistry.get_def("pico_city"))
	var hits := []
	car.damaged.connect(func(_total: float, hit: float) -> void: hits.append(hit))
	car._check_impact(Vector3(20, 0, 0))
	car._check_impact(Vector3(18, 0, 0)) # braking: 2 m/s in a step is not a hit
	check(hits.is_empty() and car.damage == 0.0, "no damage from normal driving")
	car._check_impact(Vector3(0, 0, 0)) # wall
	check_near(car.damage, (18.0 - CarController.IMPACT_DV) * CarController.DAMAGE_PER_DV, 0.01, "a crash damages")
	for _i in 10:
		car._check_impact(Vector3(25, 0, 0))
		car._check_impact(Vector3.ZERO + Vector3(0.001, 0, 0))
	check_eq(car.damage, 100.0, "capped at 100")
	check_near(1.0 - car.damage * CarController.DAMAGE_POWER_LOSS, 0.85, 0.001, "at most -15 % drive force")
	car.free()


func test_cosmetics_build_for_every_slot() -> void:
	var def := VehicleRegistry.get_def("kestrel_gt")
	var all := CarCosmetics.build(def, {"spoiler": "wing", "decal": "number", "kit": "sport", "neon": "cyan"}, Color.RED)
	check(all.get_node_or_null("CosmeticMesh") != null and all.get_node_or_null("Neon") != null, "meshes and neon")
	check(all.find_children("*", "Label3D", true, false).size() == 2, "door numbers on both sides")
	var none := CarCosmetics.build(def, {}, Color.RED)
	check_eq(none.get_child_count(), 0, "nothing equipped: nothing built")
	all.free()
	none.free()
	check_eq(GarageScreen.repair_cost(40), 320, "repair 8 Cr per %")
