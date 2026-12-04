extends Node
## Global signal bus (autoload "Events"). Only signals live here — no state.

## Android "back" / Escape. Screens decide what it means (pause, close panel, quit).
signal back_requested
## A setting changed: section/key/value (mirrors Settings.changed for convenience).
signal setting_changed(section: String, key: String, value: Variant)
## Quality profile applied ("low" | "medium" | "high").
signal quality_applied(profile: String)
## Locale switched; open screens should rebuild their texts.
signal locale_changed(locale: String)
## The local player's car was (re)spawned.
signal player_car_spawned(car: Node)
## Short message for the toast line in the HUD.
signal toast(text: String)
## M8: an achievement was unlocked (sound cue).
signal achievement_unlocked(id: String)
## Camera orbit input from touch/mouse drag, in screen pixels.
signal camera_drag(relative: Vector2)
