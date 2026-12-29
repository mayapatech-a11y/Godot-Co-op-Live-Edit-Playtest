extends Node
## Runs inside the starter's game during a "one shared game" playtest: sends the picture to the
## editor (which passes it on to teammates), and plays their mouse and keyboard into the game.

const Share := preload("res://addons/godot_coop/runtime/screen_share.gd")
const CoopPlaytest := preload("res://addons/godot_coop/runtime/coop_playtest.gd")

const FRAME_MS := 12                 # every frame up to about 75 a second, when there is time for it
const MAX_WIDTH := 1920
const CAPTURES := 4
const MOVING_QUALITY := [0.5, 0.9]   # JPEG quality of what moves; adapts to the connection
const STILL_MS := 200                # after this long without changing, a tile is sent (nearly) perfect
const STILL_PER_PICTURE := 3
const STILL_MAX_BYTES := 40000
const PACKET_BYTES := 20000
const WINDOW_BYTES := [30000.0, 150000.0, 800000.0]      # unconfirmed data per teammate: min, start, max
const TIMEOUT_MS := 4000
const NOBODY := -1
const STARTER := 0

var _pipe: Share.Pipe
var _views := {}                     # peer id -> teammate
var _control := "both"
var _overlay: Control
var _my_cursor: Variant = null
var _mouse_owner := NOBODY           # who is holding a mouse button; others' mice wait
var _mouse_buttons := 0

var _captures := []                  # when each picture still being read back was asked for
var _next: Image                     # the newest picture waiting for the encoder
var _last_grab := 0
var _encode_ms := 0.0
var _task := -1
var _picture := 0
var _size_px := Vector2i.ZERO
var _generation := 0
var _version := 0
var _tiles := []                     # [{"ver", "img"}]: the newest encoded version of each tile
var _quality := 0.8
var _scale := 1.0
var _crowded := 0.0                  # how often someone's connection was full lately, 0..1
var _scale_at := 0
var _busy_at := 0                    # when a large part of the picture last changed
var _last_state := 0
# Only touched by the encoding task while it runs:
var _raw := []                       # each tile's pixels, to notice changes
var _changed_at := PackedInt64Array()
var _perfect := PackedByteArray()
var _result := {}


func _ready() -> void:
	name = "CoopScreenShare"
	process_mode = Node.PROCESS_MODE_ALWAYS
	_control = CoopPlaytest.control_mode()
	var tcp := StreamPeerTCP.new()
	if tcp.connect_to_host("127.0.0.1", CoopPlaytest._arg("coop-screen-port").to_int()) != OK:
		push_error("Co-op playtest: couldn't connect to the editor, so nobody else can see the game.")
	_pipe = Share.Pipe.new(tcp)
	_pipe.send(CoopPlaytest._arg("coop-screen-key"))
	var layer := CanvasLayer.new()
	layer.layer = 128
	add_child(layer)
	_overlay = Control.new()
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_cursors)
	layer.add_child(_overlay)


func _exit_tree() -> void:
	if _task != -1:
		WorkerThreadPool.wait_for_task_completion(_task)
	_pipe.peer.disconnect_from_host()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT:
		_my_cursor = null
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT and _mouse_owner == STARTER:
		_mouse_owner = NOBODY
		_mouse_buttons = 0


## The game picture's size in root coordinates (what _input() positions use). get_final_transform()
## takes those to window pixels, including any stretch and black bars.
func _size() -> Vector2:
	return get_tree().root.get_visible_rect().size


func _process(_delta: float) -> void:
	# Stay last, so _input() here runs before the game's.
	var root := get_tree().root
	if root.get_child(-1) != self:
		root.move_child.call_deferred(self, -1)
	_receive()
	var now := Time.get_ticks_msec()
	for pid in _views.keys():
		if now - int(_views[pid].seen) > TIMEOUT_MS:
			_release_all(_views[pid])
			_views.erase(pid)
	_collect()
	_grab(now)
	_send_pictures(now)
	if now - _last_state >= 12:
		_last_state = now
		for pid in _views:
			var v: Dictionary = _views[pid]
			_send(pid, {"k": "s", "cur": _my_cursor, "ack": v.seq, "ctl": _may_control(v)})
	_pipe.flush()
	_overlay.queue_redraw()


func _send(pid: int, m: Dictionary) -> void:
	_pipe.send([pid, var_to_bytes(m)])


# --- picture ------------------------------------------------------------------------------------------

func _grab(now: int) -> void:
	if _views.is_empty():
		return
	# Reading back takes a few frames, so several overlap; one that never arrives is given up.
	while not _captures.is_empty() and now - _captures[0] > 500:
		_captures.pop_front()
	if _captures.size() >= CAPTURES or _next != null:
		return
	# Leave the processor time for the game itself.
	if now - _last_grab < maxf(FRAME_MS, _encode_ms * 1.6):
		return
	_last_grab = now
	var root := get_tree().root
	var rd := RenderingServer.get_rendering_device()
	if rd != null:
		var tex := RenderingServer.texture_get_rd_texture(root.get_texture().get_rid())
		if tex.is_valid():
			var f := rd.texture_get_format(tex)
			if f.format == RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM:
				# Reading back in the background doesn't make the game wait for the graphics card.
				_captures.append(now)
				RenderingServer.call_on_render_thread(func():
					if rd.texture_get_data_async(tex, 0, _on_pixels.bind(f.width, f.height, now)) != OK:
						_captures.erase(now))
				return
	var img := root.get_texture().get_image()
	if img != null and not img.is_empty():
		_next = img
		_start_encoding()


func _on_pixels(data: PackedByteArray, w: int, h: int, asked: int) -> void:
	if not _captures.has(asked):
		return
	_captures.erase(asked)
	if data.size() == w * h * 4 and is_inside_tree():
		_next = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, data)
		_start_encoding()


func _start_encoding() -> void:
	if _next == null or _task != -1:
		return
	var img := _next
	_next = null
	var k := minf(1.0, float(MAX_WIDTH) / img.get_width()) * _scale
	var size := Vector2i(Vector2(img.get_size()) * k).max(Vector2i(16, 16))
	if size != _size_px:
		_size_px = size
		_generation += 1
		var g := Share.grid(size)
		_tiles.clear()
		_raw.clear()
		for i in g.x * g.y:
			_tiles.append({"ver": 0, "img": PackedByteArray()})
			_raw.append(PackedByteArray())
		_changed_at.resize(_tiles.size())
		_perfect.resize(_tiles.size())
		for pid in _views:
			_views[pid].has = {}
			_views[pid].flying = {}
			_views[pid].bytes = 0
	_task = WorkerThreadPool.add_task(_encode.bind(img, size, _quality))


## Runs on another thread: encodes the tiles that changed, and a few that stopped changing.
func _encode(img: Image, size: Vector2i, quality: float) -> void:
	var t0 := Time.get_ticks_usec()
	var now := Time.get_ticks_msec()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if img.get_size() != size:
		img.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
	var out := {}
	var still := 0
	for i in _raw.size():
		var part := img.get_region(Share.tile_rect(i, size))
		var raw := part.get_data()
		if raw != _raw[i]:
			_raw[i] = raw
			_changed_at[i] = now
			_perfect[i] = 0
			part.convert(Image.FORMAT_RGB8)
			out[i] = part.save_jpg_to_buffer(quality)
		elif _perfect[i] == 0 and still < STILL_PER_PICTURE and now - _changed_at[i] > STILL_MS:
			still += 1
			_perfect[i] = 1
			part.convert(Image.FORMAT_RGB8)
			var png := part.save_png_to_buffer()
			out[i] = png if png.size() < STILL_MAX_BYTES else part.save_jpg_to_buffer(0.95)
	_result = {"tiles": out, "ms": (Time.get_ticks_usec() - t0) / 1000.0}


func _collect() -> void:
	if _task == -1 or not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_encode_ms = lerpf(_encode_ms, _result.ms, 0.3)
	if not _result.tiles.is_empty():
		_picture += 1
	if _result.tiles.size() * 4 > _tiles.size():
		_busy_at = Time.get_ticks_msec()
	for i in _result.tiles:
		_version += 1
		_tiles[i] = {"ver": _version, "img": _result.tiles[i]}
	_start_encoding()


## Everyone gets the tiles they don't have yet, as fast as their own connection takes them. Someone
## slow skips pictures (always getting the newest) instead of falling further and further behind.
func _send_pictures(now: int) -> void:
	var full := false
	for pid in _views:
		var v: Dictionary = _views[pid]
		_forget_lost(v, now)
		var need := []
		for i in _tiles.size():
			if _tiles[i].ver > 0 and v.has.get(i, 0) != _tiles[i].ver:
				need.append(i)
		if need.is_empty():
			continue
		if v.bytes >= v.window:
			full = true
			continue
		var list := []
		var bytes := 0
		for i in need:
			var size: int = _tiles[i].img.size()
			if bytes > 0 and bytes + size > PACKET_BYTES:
				_send_tiles(pid, v, list, bytes, now)
				list = []
				bytes = 0
			list.append(i)
			bytes += size
		_send_tiles(pid, v, list, bytes, now)
	_adapt(full, now)


func _send_tiles(pid: int, v: Dictionary, list: Array, bytes: int, now: int) -> void:
	v.packet += 1
	var out := []
	var vers := {}
	for i in list:
		out.append([i, _tiles[i].ver, _tiles[i].img])
		vers[i] = _tiles[i].ver
		v.has[i] = _tiles[i].ver
	v.flying[v.packet] = {"at": now, "bytes": bytes, "tiles": vers}
	v.bytes += bytes
	_send(pid, {"k": "p", "id": v.packet, "f": _picture, "g": _generation, "size": _size_px, "t": out})


func _confirmed(v: Dictionary, id: int, now: int) -> void:
	var p = v.flying.get(id)
	if p == null:
		return
	v.flying.erase(id)
	v.bytes -= p.bytes
	var trip: float = now - p.at
	v.trip = lerpf(v.trip, trip, 0.15)
	v.best_trip = minf(v.best_trip + 0.02, trip)
	if trip > v.best_trip + 90.0:
		_shrink_window(v, 0.85, now)          # data is piling up somewhere: that would be delay
	else:
		v.window = minf(v.window + p.bytes * 0.15, WINDOW_BYTES[2])


func _forget_lost(v: Dictionary, now: int) -> void:
	var patience := clampf(v.trip * 3.0, 150.0, 1000.0)
	for id in v.flying.keys():
		var p: Dictionary = v.flying[id]
		if now - p.at < patience:
			break                                 # they're in order: the rest is newer
		v.flying.erase(id)
		v.bytes -= p.bytes
		for i in p.tiles:
			if v.has.get(i) == p.tiles[i]:
				v.has.erase(i)                    # send that tile again
		_shrink_window(v, 0.7, now)


func _shrink_window(v: Dictionary, k: float, now: int) -> void:
	if now - v.shrunk_at < maxf(v.trip, 50.0):
		return
	v.shrunk_at = now
	v.window = maxf(v.window * k, WINDOW_BYTES[0])


## Gives up some sharpness of moving things, then size, when a connection can't keep up.
func _adapt(full: bool, now: int) -> void:
	_crowded = lerpf(_crowded, 1.0 if full else 0.0, 0.05)
	if _scale < 1.0 and now - _busy_at > 700:
		_scale = 1.0                          # calm again: there's time for the full size
		_scale_at = now
		return
	if _crowded > 0.5:
		_quality = maxf(_quality - 0.01, MOVING_QUALITY[0])
		if _quality <= MOVING_QUALITY[0] and _crowded > 0.8 and _scale > 0.5 and now - _scale_at > 3000:
			_scale -= 0.25
			_scale_at = now
	elif _crowded < 0.2:
		_quality = minf(_quality + 0.004, MOVING_QUALITY[1])
		if _quality >= MOVING_QUALITY[1] and _scale < 1.0 and now - _scale_at > 8000:
			_scale += 0.25
			_scale_at = now


# --- teammates' input ---------------------------------------------------------------------------------

func _may_control(v: Dictionary) -> bool:
	return bool(v.ctl) and _control != "starter"


func _receive() -> void:
	for m in _pipe.poll():
		if not m is Array or m.size() != 2 or not m[0] is int:
			continue
		if m[0] == 0:
			_on_people(m[1])
		elif _views.has(m[0]) and m[1] is PackedByteArray:
			var d := Share.decode(m[1])
			if d.get("k") == "i":
				_on_input(_views[m[0]], d)


## From the editor: who is watching right now, and whether they may control.
func _on_people(people: Dictionary) -> void:
	for pid in people:
		if not _views.has(pid):
			_views[pid] = {"pid": pid, "seq": 0, "cur": null, "held": {}, "seen": Time.get_ticks_msec(),
				"has": {}, "flying": {}, "bytes": 0, "packet": 0, "window": WINDOW_BYTES[1],
				"trip": 60.0, "best_trip": 1000.0, "shrunk_at": 0}
		var v: Dictionary = _views[pid]
		v.merge(people[pid], true)             # name, color, ctl
		if not _may_control(v):
			_release_all(v)


func _on_input(v: Dictionary, m: Dictionary) -> void:
	v.seen = Time.get_ticks_msec()
	v.cur = Share.point(m.get("cur"))
	if m.get("got") is PackedInt32Array:
		for id in m.got:
			_confirmed(v, id, v.seen)
	var evs = m.get("ev")
	if not evs is Array:
		return
	for a in evs:
		if not a is Array or a.size() < 2 or not a[0] is int or a[0] <= int(v.seq):
			continue
		v.seq = a[0]
		if _may_control(v):
			var e := Share.unpack_event(a.slice(1), _size())
			if e != null:
				_play(v, e)


func _play(v: Dictionary, e: InputEvent) -> void:
	if e is InputEventMouse:
		if not _take_mouse(int(v.pid), e):
			return
		CoopPlaytest.last_mouse = e.position
		e.position = get_tree().root.get_final_transform() * e.position
		e.global_position = e.position
		if e is InputEventMouseMotion:
			e.relative = e.position - v.get("at", e.position)
			e.screen_relative = e.relative
		v["at"] = e.position
	elif e is InputEventKey:
		var id: int = e.physical_keycode if e.physical_keycode != 0 else e.keycode
		if e.pressed:
			v.held[id] = e
		else:
			v.held.erase(id)
	if e is InputEventMouseButton:
		if e.pressed:
			v.held["b%d" % e.button_index] = e
		else:
			v.held.erase("b%d" % e.button_index)
	_inject(e, int(v.pid))


## Delivers the event right away, so _input() can tell it from the starter's own.
func _inject(e: InputEvent, pid: int) -> void:
	Input.flush_buffered_events()
	CoopPlaytest.input_peer = pid
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	CoopPlaytest.input_peer = 0


## The game has one mouse. Without taking turns, one person moving theirs would cancel another's
## click or drag, so it belongs to whoever presses first until they let go.
func _take_mouse(who: int, e: InputEventMouse) -> bool:
	if _mouse_owner != NOBODY and _mouse_owner != who:
		return false
	if e is InputEventMouseButton and e.button_index <= MOUSE_BUTTON_MIDDLE:
		var bit := 1 << int(e.button_index)
		_mouse_buttons = _mouse_buttons | bit if e.pressed else _mouse_buttons & ~bit
		_mouse_owner = who if _mouse_buttons != 0 else NOBODY
	return true


## So a teammate who disconnects or loses control doesn't leave a key stuck down.
func _release_all(v: Dictionary) -> void:
	for id in v.held:
		var e: InputEvent = v.held[id].duplicate()
		e.pressed = false
		if e is InputEventKey:
			e.echo = false
		else:
			e.button_mask = 0
		_inject(e, int(v.pid))
	v.held.clear()
	if _mouse_owner == int(v.pid):
		_mouse_owner = NOBODY
		_mouse_buttons = 0


# --- the starter's own input --------------------------------------------------------------------------

func _input(e: InputEvent) -> void:
	if CoopPlaytest.input_peer != 0:
		return
	if e is InputEventMouse:
		_my_cursor = Share.point(e.position / _size())
		if _control != "others":
			if not _take_mouse(STARTER, e):
				get_tree().root.set_input_as_handled()
				return
			CoopPlaytest.last_mouse = e.position
	if _control == "others":
		get_tree().root.set_input_as_handled()
		# Also for code that polls Input.is_action_pressed() and the like.
		if (e is InputEventKey or e is InputEventMouseButton) and e.pressed:
			var up: InputEvent = e.duplicate()
			up.pressed = false
			Input.parse_input_event.call_deferred(up)


func _draw_cursors() -> void:
	for pid in _views:
		var v: Dictionary = _views[pid]
		if v.cur != null:
			Share.draw_cursor(_overlay, v.cur * _size(), v.color, v.name)
