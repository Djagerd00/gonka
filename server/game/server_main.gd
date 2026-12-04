extends Node
## Dedicated game server entry point (GDD §0.9, §13). Headless Linux build.
## Must not reference UI scenes or client assets.
##
##   godot --headless --max-fps 60 --path . res://server/game/server_main.tscn -- --port=7777 \
##         --lobby=http://lobby:8080 --secret=... --public-host=203.0.113.5 --server-id=game-1
## Every option can also come from the environment: RB_PORT, RB_LOBBY_URL, RB_SERVER_SECRET,
## RB_PUBLIC_HOST, RB_SERVER_ID, RB_ALLOW_DIRECT (1/0). Without a lobby the server accepts
## direct connections (room code from the client, "LAN" by default); with a lobby only if
## RB_ALLOW_DIRECT=1.

var server: NetServer


func _ready() -> void:
	var opts := _options()
	server = NetServer.new()
	server.name = "NetServer"
	server.lobby_url = String(opts["lobby"])
	server.server_secret = String(opts["secret"])
	server.public_host = String(opts["public_host"])
	server.server_id = String(opts["server_id"])
	server.allow_direct = bool(opts["allow_direct"])
	add_child(server)
	var port := int(opts["port"])
	var err := server.start_server(port)
	if err != OK:
		Log.error("server", "cannot listen on UDP %d: %s" % [port, error_string(err)])
		get_tree().quit(1)
		return
	Log.info("server", "Road Buddies server %s listening on UDP %d" % [Game.VERSION, port])


static func _options() -> Dictionary:
	var o := {
		"port": OS.get_environment("RB_PORT") if OS.has_environment("RB_PORT") else str(NetProtocol.DEFAULT_PORT),
		"lobby": OS.get_environment("RB_LOBBY_URL"),
		"secret": OS.get_environment("RB_SERVER_SECRET") if OS.has_environment("RB_SERVER_SECRET") else "dev-secret-change-me",
		"public_host": OS.get_environment("RB_PUBLIC_HOST") if OS.has_environment("RB_PUBLIC_HOST") else "127.0.0.1",
		"server_id": OS.get_environment("RB_SERVER_ID") if OS.has_environment("RB_SERVER_ID") else "game-1",
		"allow_direct": OS.get_environment("RB_ALLOW_DIRECT") if OS.has_environment("RB_ALLOW_DIRECT") else "",
	}
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			continue
		var kv := arg.substr(2).split("=", true, 1)
		var key := kv[0].replace("-", "_")
		if key == "lobby_url":
			key = "lobby"
		if o.has(key):
			o[key] = kv[1] if kv.size() > 1 else "1"
	var direct := String(o["allow_direct"])
	# Direct joins (no ticket) are on by default only when there is no lobby.
	o["allow_direct"] = direct == "1" or direct == "true" or (direct == "" and String(o["lobby"]) == "")
	o["port"] = int(o["port"])
	return o
