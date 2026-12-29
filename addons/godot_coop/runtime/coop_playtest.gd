extends RefCounted
## Use this in your *game* to auto-connect multiplayer instances during a Godot Co-op playtest.
##
##   const CoopPlaytest = preload("res://addons/godot_coop/runtime/coop_playtest.gd")
##
##   func _ready():
##       if CoopPlaytest.is_active():
##           multiplayer.multiplayer_peer = CoopPlaytest.create_peer()
##           # In your own input code: if CoopPlaytest.is_spectator(): ignore input.
##
## Spectators still run the scene and receive multiplayer state; they simply
## must not send input. `is_spectator()` is true for them.
##
## Whoever starts the playtest becomes the game server; everyone else's game
## connects to it through the co-op tunnel. Outside of a co-op playtest
## is_active() is false and nothing changes.
##
## Control mode (chosen in the Co-op dock's Tools tab):
##   both    - every player controls their own instance
##   starter - only the starter (server) controls; others watch
##   others  - the starter watches; the other players control


## Set during a "one shared game" playtest: where the mouse was last used, by anyone.
static var last_mouse := Vector2.INF


## In a "one shared game" playtest, inside _input() and similar: the peer id of the teammate the
## event came from, or 0 when it's the starter's own.
static var input_peer := 0


## get_global_mouse_position() for games tested as "one shared game". Godot's own function always
## reports the starter's real mouse; this follows whoever moved or clicked last.
static func mouse_position(node: CanvasItem) -> Vector2:
	if not last_mouse.is_finite():
		return node.get_global_mouse_position()
	return node.get_canvas_transform().affine_inverse() * last_mouse


static func _arg(name: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return ""


static func is_active() -> bool:
	return not _arg("coop-role").is_empty()


## "server", "client", or "" when not in a co-op playtest.
static func role() -> String:
	return _arg("coop-role")


static func is_server() -> bool:
	return role() == "server"


static func player_name() -> String:
	var n := _arg("coop-name").replace("_", " ")
	return n if not n.is_empty() else "Player"


static func port() -> int:
	var p := _arg("coop-port")
	return int(p) if p.is_valid_int() else 7777


## "both", "starter" or "others".
static func control_mode() -> String:
	var m := _arg("coop-control")
	return m if m in ["both", "starter", "others"] else "both"


## True when this game instance was started by the playtest initiator.
static func is_starter() -> bool:
	return role() == "server"


## Whether this game instance should accept local input. Spectators still run
## the scene and receive multiplayer state; they just should not control it.
static func is_controller() -> bool:
	match control_mode():
		"starter":
			return is_starter()
		"others":
			return not is_starter()
		_:
			return true


static func is_spectator() -> bool:
	return is_active() and not is_controller()


## For clients: [address, port] to connect to.
static func address() -> Array:
	var a := _arg("coop-connect")
	if a.is_empty() or a.rfind(":") == -1:
		return ["127.0.0.1", port()]
	return [a.substr(0, a.rfind(":")), int(a.substr(a.rfind(":") + 1))]


## Ready-to-use ENet peer: a server on the starter, a client everywhere else.
static func create_peer(max_clients := 16) -> ENetMultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	if is_server():
		var err := peer.create_server(port(), max_clients)
		if err != OK:
			push_error("Co-op playtest: couldn't start server on port %d (%s)" % [port(), error_string(err)])
	else:
		var a := address()
		var err := peer.create_client(String(a[0]), int(a[1]))
		if err != OK:
			push_error("Co-op playtest: couldn't connect to %s:%d (%s)" % [a[0], a[1], error_string(err)])
	return peer
