class_name WeatherCycle
extends RefCounted
## Weather over time (GDD §5.3), deterministic: the same seed and time give the same
## weather on the server (sent in WORLD) and offline on the client. States change every
## 3-6 minutes by the table in data/weather.json.

const PATH := "res://data/weather.json"
const STATES: Array[String] = ["clear", "cloudy", "rain", "fog", "snow"]

static var _cfg: Dictionary = {}


static func config() -> Dictionary:
	if _cfg.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		_cfg = parsed if parsed is Dictionary else {}
	return _cfg


## Weather index (STATES) at `t_s` seconds for a given seed.
static func at(t_s: float, seed: int) -> int:
	var cfg := config()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var state := "clear"
	var t := 0.0
	var trans: Dictionary = cfg.get("transitions", {})
	var lo := float(cfg.get("min_s", 180))
	var hi := float(cfg.get("max_s", 360))
	while true:
		t += rng.randf_range(lo, hi)
		if t > t_s:
			break
		var row: Dictionary = trans.get(state, {"clear": 1.0})
		var r := rng.randf()
		var acc := 0.0
		for k: String in row:
			acc += float(row[k])
			if r <= acc:
				state = k
				break
	return STATES.find(state)


## Effective weather where the car is: snow only in the mountains (zone C), rain there
## turns to snow, snow elsewhere falls as rain.
static func effective(weather: String, in_mountains: bool) -> String:
	if in_mountains and weather == "rain":
		return "snow"
	if not in_mountains and weather == "snow":
		return "rain"
	return weather


## Game hours (0..24) at `t_s` seconds; a day lasts day_length_s (GDD: 20 minutes).
static func hours(t_s: float, start_h: float = 10.0) -> float:
	var day := float(config().get("day_length_s", 1200))
	return fmod(t_s / day * 24.0 + start_h, 24.0)
