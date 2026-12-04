extends "res://tests/base_test.gd"
## Localization CSVs load into Translations; Russian is the default UI language.


func test_csv_loads() -> void:
	var ru := Localization.read_csv("res://data/localization/ru.csv")
	check_eq(ru.get("MENU_QUIT", ""), "Выход", "ru MENU_QUIT")
	var en := Localization.read_csv("res://data/localization/en.csv")
	check_eq(en.get("MENU_QUIT", ""), "Quit", "en MENU_QUIT")


func test_quoted_commas_survive() -> void:
	var ru := Localization.read_csv("res://data/localization/ru.csv")
	var hint := String(ru.get("HINT_CONTROLS", ""))
	check(hint.contains(","), "quoted CSV field with commas parsed whole")


func test_translation_server_has_both_locales() -> void:
	var list := Localization.load_all()
	check_eq(list.size(), 2, "two translations")
	for t in list:
		check(String(t.get_message("APP_TITLE")) != "", "APP_TITLE in %s" % t.locale)
