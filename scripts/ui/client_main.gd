extends Node
## Client entry point (GDD §0.9): scenes/main/client_main.tscn.
## Keeps boot logic in one place; today it simply opens the main menu.


func _ready() -> void:
	Log.info("client", "boot, locale=%s" % TranslationServer.get_locale())
	Game.goto_menu.call_deferred()
