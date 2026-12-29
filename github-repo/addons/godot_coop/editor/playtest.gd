@tool
extends RefCounted
## Shared playtests, in one of two modes:
##   shared - the game runs once, on the starter's PC. Everyone else sees it in a window, with
##            everyone's cursor, and can use their mouse and keyboard in it. Any game works.
##   copies - the scene runs on every machine, for testing the game's own multiplayer code.
##
## Whoever starts the playtest becomes the game server; the other editors connect
## through the Co-op tunnel (so it works even through a relay, with no port forwarding).
##
## Control mode:
##   both    - everyone controls (in "copies": each their own instance)
##   starter - only the starter controls; the other players watch
##   others  - the starter watches; the other players control
##
## Your game reads the details with addons/godot_coop/runtime/coop_playtest.gd.

const Util := preload("res://addons/godot_coop/core/util.gd")
const Net := preload("res://addons/godot_coop/core/net.gd")
const Share := preload("res://addons/godot_coop/runtime/screen_share.gd")
const ScreenView := preload("res://addons/godot_coop/editor/screen_view.gd")
const SCREEN_SCENE := "res://addons/godot_coop/runtime/screen_start.tscn"

var plugin
var auto_connect := true
var active := false
var server_pid := 0                  # the peer whose game is the ENet server (the starter)
var control_mode := "both"
var local_is_server := false
var shared := false                  # "one shared game" rather than a copy on each PC
var view: Window = null              # the shared game, when someone else is running it

var _server: TCPServer = null        # sharing: our game connects to this
var _pipe: Share.Pipe = null
var _pipe_key := ""
var _peer_seen := {}                 # sharing: teammate pid -> when their window last sent something
var _who_at := 0
var _run_args := PackedStringArray()
var _game_port := 7777
var _client_udp: PacketPeerUDP = null      # client peer: local proxy the game connects to
var _client_game_addr := ["", 0]
var _server_udps := {}                      # server peer: client pid -> UDP socket toward local game
var _stopped_since := 0
var _start_due := {}                        # {"scene", "after", "until"}: waiting for saved files to sync

const SYNC_SETTLE_MS := 300
const SYNC_TIMEOUT_MS := 8000


func _session():
	return plugin.session


func setup(p) -> void:
	plugin = p


func teardown() -> void:
	_start_due = {}
	_close_tunnels()
	if view != null:
		view.queue_free()
		view = null


## True while this editor is passing a shared game's picture and input along.
func is_sharing() -> bool:
	return active and shared and (local_is_server or (view != null and view.visible))


## Saves first and lets the files reach the others, so nobody plays an older version.
func play_for_everyone(scene := "") -> void:
	if not _session().can_edit():
		plugin.toast("Viewers can't start playtests.", 1)
		return
	if scene.is_empty() and String(ProjectSettings.get_setting("application/run/main_scene", "")).is_empty():
		plugin.toast("This project has no main scene yet. Set one in Project Settings > Application > Run, or start the open scene instead.", 1)
		return
	EditorInterface.save_all_scenes()
	var se := EditorInterface.get_script_editor()
	if se.has_method("save_all_scripts"):
		se.call("save_all_scripts")
	var now := Util.now_ms()
	_start_due = {"scene": scene, "after": now + SYNC_SETTLE_MS, "until": now + SYNC_TIMEOUT_MS}


func cancel_start() -> void:
	_start_due = {}
	if shared:
		_finish()


func _finish() -> void:
	active = false
	server_pid = 0
	local_is_server = false
	shared = false
	_close_tunnels()
	if view != null:
		view.hide()
	plugin.refresh_ui()


## Opens the shared game's window again after it was closed.
func show_view() -> void:
	if active and shared and view != null:
		view.popup_centered()


func _files_settled() -> bool:
	var f = _session().files
	return f == null or (f.is_idle() and f.pending_out_bytes() == 0 and f.pending_up.is_empty())


func _check_start_due() -> void:
	var now := Util.now_ms()
	if _start_due.is_empty() or now < int(_start_due.after):
		return
	if not _files_settled():
		if now < int(_start_due.until):
			return
		plugin.toast("Starting the playtest while files are still syncing; others may run an older version.", 1)
	var scene := String(_start_due.scene)
	_start_due = {}
	_send_start(scene)


func _send_start(scene: String) -> void:
	var control := String(plugin.get_pref("playtest_control", "both"))
	_session().send({"t": "playtest", "action": "start", "scene": scene, "net": auto_connect, "control": control,
		"mode": String(plugin.get_pref("playtest_mode", "shared"))})
	plugin.refresh_ui()


func stop_for_everyone() -> void:
	_start_due = {}
	_session().send({"t": "playtest", "action": "stop"})
	plugin.refresh_ui()


func on_message(m: Dictionary) -> void:
	match String(m.get("t", "")):
		"playtest":
			if String(m.get("action", "")) == "stop":
				if EditorInterface.is_playing_scene():
					EditorInterface.stop_playing_scene()
				_finish()
				return
			_start(m)
		"tun":
			_on_tunnel(m)


func _start(m: Dictionary) -> void:
	prepare(m)
	if EditorInterface.is_playing_scene():
		EditorInterface.stop_playing_scene()
	var scene := String(m.get("scene", ""))
	if view != null and (local_is_server or not shared):
		view.hide()
	if shared:
		if local_is_server:
			_play_in_own_window(SCREEN_SCENE)
		else:
			_open_view()
	elif scene.is_empty():
		EditorInterface.play_main_scene()
	elif ResourceLoader.exists(scene):
		EditorInterface.play_custom_scene(scene)
	var by := int(m.get("by", 0))
	if by != _session().my_pid:
		plugin.toast("%s started a playtest for everyone." % _session().peer_name(by), 0)
	plugin.refresh_ui()


## Godot can squeeze the running game into the editor's Game tab. The others would get that small
## picture enlarged, so this one run gets a normal window. Godot has no setting that works right away,
## so press the Game tab's own buttons, and put the person's choice back.
func _play_in_own_window(scene: String) -> void:
	var before: Button = null
	var window: Button = null
	if bool(plugin.get_pref("playtest_own_window", true)):
		for view_node in EditorInterface.get_base_control().find_children("*", "GameView", true, false):
			for b: Button in view_node.find_children("*", "Button", true, false):
				for c in b.pressed.get_connections():
					if not String(c.callable.get_method()).ends_with("_game_embed_mode_pressed"):
						continue
					if b.button_pressed:
						before = b
					if c.callable.get_bound_arguments() == [0]:      # a window without the toolbar
						window = b
	var switch := before != null and window != null and before != window
	if switch:
		window.pressed.emit()
	EditorInterface.play_custom_scene(scene)
	if switch:
		before.pressed.emit()


func _open_view() -> void:
	if view == null:
		view = ScreenView.new()
		view.packet.connect(_send_from_view)
		EditorInterface.get_base_control().add_child(view)
	view.start(_session().peer_name(server_pid), _session().peer_color(server_pid))


func _send_from_view(d: PackedByteArray) -> void:
	if active and shared and not local_is_server:
		_session().send({"t": "tun", "to": server_pid, "d": d}, Net.CH_TUNNEL, false)


## Sets up the game's command line and the tunnel for a playtest.
func prepare(m: Dictionary) -> void:
	var s = _session()
	_game_port = int(m.get("game_port", 7777))
	server_pid = int(m.get("by", s.my_pid))
	local_is_server = s.my_pid == server_pid
	control_mode = String(m.get("control", "both"))
	if not control_mode in ["both", "starter", "others"]:
		control_mode = "both"
	_close_tunnels()
	shared = String(m.get("mode", "copies")) == "shared"
	_run_args = PackedStringArray()
	var net_on := bool(m.get("net", true)) and not shared
	_run_args.append("--coop-name=" + String(s.profile.get("name", "Player")).replace(" ", "_"))
	_run_args.append("--coop-peer=%d" % s.my_pid)
	_run_args.append("--coop-control=" + control_mode)
	_run_args.append("--coop-starter=%d" % (1 if local_is_server else 0))
	if shared and local_is_server:
		var scene := String(m.get("scene", ""))
		_server = TCPServer.new()
		_server.listen(0, "127.0.0.1")
		_pipe_key = Util.random_hex(16)
		_run_args.append("--coop-scene=" + (scene if not scene.is_empty() else String(ProjectSettings.get_setting("application/run/main_scene", ""))))
		_run_args.append("--coop-screen-port=%d" % _server.get_local_port())
		_run_args.append("--coop-screen-key=" + _pipe_key)
	if net_on:
		if local_is_server:
			_run_args.append("--coop-role=server")
			_run_args.append("--coop-port=%d" % _game_port)
		else:
			_client_udp = PacketPeerUDP.new()
			if _client_udp.bind(0, "127.0.0.1") == OK:
				_run_args.append("--coop-role=client")
				_run_args.append("--coop-connect=127.0.0.1:%d" % _client_udp.get_local_port())
			else:
				_client_udp = null
	active = true
	_stopped_since = Util.now_ms() + 60000


## EditorPlugin._run_scene hook: add our arguments to the game's command line.
func run_args(args: PackedStringArray) -> PackedStringArray:
	if not active or _run_args.is_empty():
		return args
	var out := args.duplicate()
	if not out.has("--") and not out.has("++"):
		out.append("--")
	out.append_array(_run_args)
	return out


func _on_tunnel(m: Dictionary) -> void:
	var d = m.get("d")
	if not (d is PackedByteArray) or d.size() > 65000:
		return
	var s = _session()
	if shared and not local_is_server:
		# Only the starter's game may show something here.
		if view != null and view.visible and int(m.get("from", 0)) == server_pid:
			view.on_packet(d)
		return
	if local_is_server:
		var from := int(m.get("from", 0))
		if from <= 0:
			return
		if shared:
			if not _peer_seen.has(from):
				_who_at = 0
			_peer_seen[from] = Util.now_ms()
			if _pipe != null:
				_pipe.send([from, d])
			return
		var udp: PacketPeerUDP = _server_udps.get(from)
		if udp == null:
			udp = PacketPeerUDP.new()
			udp.connect_to_host("127.0.0.1", _game_port)
			_server_udps[from] = udp
		udp.put_packet(d)
	elif _client_udp != null and _client_game_addr[1] != 0:
		_client_udp.set_dest_address(_client_game_addr[0], _client_game_addr[1])
		_client_udp.put_packet(d)


func process() -> void:
	var s = _session()
	_check_start_due()
	if _client_udp != null:
		var n := 0
		while _client_udp.get_available_packet_count() > 0 and n < 256:
			n += 1
			var pkt := _client_udp.get_packet()
			_client_game_addr = [_client_udp.get_packet_ip(), _client_udp.get_packet_port()]
			s.send({"t": "tun", "to": server_pid, "d": pkt}, Net.CH_TUNNEL, false)
	for pid in _server_udps:
		var udp: PacketPeerUDP = _server_udps[pid]
		var n := 0
		while udp.get_available_packet_count() > 0 and n < 256:
			n += 1
			var reply := udp.get_packet()
			s.send({"t": "tun", "to": pid, "d": reply}, Net.CH_TUNNEL, false)
	if shared and active:
		_process_shared()
	# The game takes a moment to start; once it has stopped for a few seconds, close the tunnel.
	if active and not EditorInterface.is_playing_scene() and (local_is_server or not shared):
		if _stopped_since == 0:
			_stopped_since = Util.now_ms()
		elif Util.now_ms() - _stopped_since > 3000:
			if shared and local_is_server:
				s.send({"t": "playtest", "action": "stop"})      # closes everyone's window too
			_finish()
	elif active:
		_stopped_since = 0


func _process_shared() -> void:
	var s = _session()
	if not local_is_server:
		if not s.roster.has(server_pid) or not s.roster[server_pid].online:
			plugin.toast("The shared game ended because its starter left.", 0)
			_finish()
		elif view != null and view.visible:
			view.process()
		return
	if _server != null and _server.is_connection_available():
		var p := Share.Pipe.new(_server.take_connection())
		if _pipe == null:
			_pipe = p
	if _pipe == null:
		return
	for m in _pipe.poll():
		if not _pipe_key.is_empty():
			# The first thing it says must be the key we started the game with.
			if m is String and m == _pipe_key:
				_pipe_key = ""
				_who_at = 0
			else:
				_pipe.peer.disconnect_from_host()
				_pipe = null
				return
		elif m is Array and m.size() == 2 and m[0] is int and m[1] is PackedByteArray:
			s.send({"t": "tun", "to": m[0], "d": m[1]}, Net.CH_TUNNEL, false)
	_pipe.flush()
	var now := Util.now_ms()
	if now - _who_at < 1000 or not _pipe_key.is_empty():
		return
	_who_at = now
	var people := {}
	for pid in _peer_seen.keys():
		if now - int(_peer_seen[pid]) > 3000 or not s.roster.has(pid):
			_peer_seen.erase(pid)
			continue
		people[pid] = {"name": s.peer_name(pid), "color": s.peer_color(pid), "ctl": s.roster[pid].role != "viewer"}
	_pipe.send([0, people])


func _close_tunnels() -> void:
	_peer_seen.clear()
	if _pipe != null:
		_pipe.peer.disconnect_from_host()
		_pipe = null
	if _server != null:
		_server.stop()
		_server = null
	if _client_udp != null:
		_client_udp.close()
		_client_udp = null
	for pid in _server_udps:
		_server_udps[pid].close()
	_server_udps.clear()
