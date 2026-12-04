extends Node
## Dedicated game server entry point (GDD §0.9, §13). Headless Linux build.
## M0: opens the ENet port and logs peers so CI can check the server boots.
## Rooms, validation and snapshots arrive in M2 (server/game/rooms, validators).
## Must not reference UI scenes or client assets.
##
##   godot --headless --path . res://server/game/server_main.tscn -- --port=7777

const DEFAULT_PORT := 7777
const MAX_PEERS := 32

var _peer: ENetMultiplayerPeer


func _ready() -> void:
	var port := DEFAULT_PORT
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			port = int(arg.get_slice("=", 1))
	_peer = ENetMultiplayerPeer.new()
	var err := _peer.create_server(port, MAX_PEERS)
	if err != OK:
		Log.error("server", "cannot listen on UDP %d: %s" % [port, error_string(err)])
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = _peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	Log.info("server", "Road Buddies server %s listening on UDP %d" % [Game.VERSION, port])


func _on_peer_connected(id: int) -> void:
	Log.info("server", "peer %d connected" % id)


func _on_peer_disconnected(id: int) -> void:
	Log.info("server", "peer %d disconnected" % id)


func _exit_tree() -> void:
	if _peer != null:
		_peer.close()
