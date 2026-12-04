extends Node
## Autoload "I18n": registers ru/en translations and applies the language setting.
## All UI text goes through tr("KEY") (GDD §12).

var _translations: Array[Translation] = []


func _ready() -> void:
	_translations = Localization.load_all()
	for t in _translations:
		TranslationServer.add_translation(t)
	set_locale(Settings.get_string("general", "language"))


func set_locale(locale: String) -> void:
	if not Localization.LOCALES.has(locale):
		locale = "ru"
	TranslationServer.set_locale(locale)
	if Settings.get_string("general", "language") != locale:
		Settings.set_value("general", "language", locale)
	Events.locale_changed.emit(locale)


func get_locale() -> String:
	return TranslationServer.get_locale()
