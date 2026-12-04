class_name ProfileClient
extends Node
## HTTP client for the lobby service (GDD §13.1, appendix B): anonymous profile
## by device_id, rooms by code. The profile token is cached in user://settings.cfg;
## the profile itself always comes from the server (GDD §10.5).

## New achievements in a fresher profile (M8); the Game autoload shows them.
signal achievements_unlocked(ids: PackedStringArray)

var base_url := ""
var token := ""
var profile := {}


func set_base_url(url: String) -> void:
	base_url = url.strip_edges().trim_suffix("/")
	if base_url != "" and not base_url.begins_with("http"):
		base_url = "http://" + base_url


## {"ok": bool, "status": int, "data": Variant, "error": String}
func request_json(method: int, path: String, body: Variant = null, auth: bool = true) -> Dictionary:
	if base_url == "":
		return {"ok": false, "status": 0, "error": "no_lobby_url"}
	var req := HTTPRequest.new()
	req.timeout = 8.0
	add_child(req)
	var headers := PackedStringArray(["Content-Type: application/json", "Accept: application/json"])
	if auth and token != "":
		headers.append("Authorization: Bearer " + token)
	var payload := "" if body == null else JSON.stringify(body)
	var err := req.request(base_url + path, headers, method, payload)
	if err != OK:
		req.queue_free()
		return {"ok": false, "status": 0, "error": "request_failed"}
	var res: Array = await req.request_completed
	req.queue_free()
	var result: int = res[0]
	var code: int = res[1]
	var raw: PackedByteArray = res[3]
	if result != HTTPRequest.RESULT_SUCCESS:
		Log.warn("lobby", "%s %s: network error %d" % [_method_name(method), path, result])
		return {"ok": false, "status": 0, "error": "network"}
	var data: Variant = null
	if raw.size() > 0:
		var json := JSON.new()
		if json.parse(raw.get_string_from_utf8()) == OK:
			data = json.data
	if code < 200 or code >= 300:
		var e := "http_%d" % code
		if data is Dictionary:
			e = String((data as Dictionary).get("error", e))
		Log.warn("lobby", "%s %s: %s" % [_method_name(method), path, e])
		return {"ok": false, "status": code, "error": e, "data": data}
	return {"ok": true, "status": code, "data": data}


func ensure_profile(device_id: String, nickname: String) -> Dictionary:
	var r: Dictionary = await request_json(HTTPClient.METHOD_POST, "/v1/profile", {"device_id": device_id, "nickname": nickname}, false)
	if bool(r["ok"]):
		var d: Dictionary = r["data"]
		token = String(d.get("profile_token", ""))
		set_profile(d.get("profile", {}))
	return r


## Garage (M4): the lobby checks credits, level and ownership and returns the profile.
func garage(action: String, car_id: String) -> Dictionary:
	var r: Dictionary = await request_json(HTTPClient.METHOD_POST, "/v1/garage/" + action, {"car_id": car_id})
	if bool(r["ok"]) and r["data"] is Dictionary:
		set_profile(r["data"])
	return r


## Fresh profile from the lobby (after a mission: credits, achievements, reputation).
func refresh() -> Dictionary:
	if token == "":
		return {"ok": false, "status": 0, "error": "no_token", "data": null}
	var r: Dictionary = await request_json(HTTPClient.METHOD_GET, "/v1/profile")
	if bool(r["ok"]) and r["data"] is Dictionary:
		set_profile(r["data"])
	return r


## Replaces the cached profile; reports achievements that were not there before
## (not on the first load, when everything is "new").
func set_profile(p: Dictionary) -> void:
	var had_profile := not profile.is_empty()
	var before: Array = profile.get("achievements", [])
	profile = p
	if not had_profile:
		return
	var fresh := PackedStringArray()
	for id: String in p.get("achievements", []):
		if not before.has(id):
			fresh.append(id)
	if not fresh.is_empty():
		achievements_unlocked.emit(fresh)


## Achievement definitions (data/achievements.json).
static func achievement_defs() -> Array:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/achievements.json"))
	return (parsed as Dictionary).get("achievements", []) if parsed is Dictionary else []


func owned_cars() -> PackedStringArray:
	var out := PackedStringArray()
	for c: Dictionary in profile.get("cars", []):
		out.append(String(c.get("id", "")))
	if out.is_empty():
		out.append("pico_city")
	return out


func create_room(car_id: String) -> Dictionary:
	return await request_json(HTTPClient.METHOD_POST, "/v1/rooms", {"car_id": car_id})


func join_room(code: String, car_id: String) -> Dictionary:
	return await request_json(HTTPClient.METHOD_POST, "/v1/rooms/join", {"code": code, "car_id": car_id})


func leave_room(code: String) -> Dictionary:
	return await request_json(HTTPClient.METHOD_POST, "/v1/rooms/%s/leave" % code.uri_encode(), {})


static func _method_name(method: int) -> String:
	return "POST" if method == HTTPClient.METHOD_POST else "GET"
