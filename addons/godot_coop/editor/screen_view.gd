@tool
extends Window
## "One shared game" playtest, seen from everyone except the starter: shows the starter's running
## game and sends this person's mouse and keyboard to it.

const Share := preload("res://addons/godot_coop/runtime/screen_share.gd")

signal packet(data: PackedByteArray)

const SEND_MS := 10
const IDLE_SEND_MS := 200
const MAX_QUEUE := 512

var host_name := ""
var host_color := Color.WHITE
var may_control := false
var frames_shown := 0                # different pictures shown, for the tests

var _pic: Control
var _tex: ImageTexture
var _img: Image                      # the picture, put together from the tiles that arrive
var _versions := {}                  # tile -> version shown
var _generation := -1
var _picture := 0
var _shown := 0
var _got := PackedInt32Array()       # packets to confirm; repeated a few times in case one is lost
var _stale := false                  # _img changed since it was last put on screen
var _fitted := false
var _queue := []                     # events the game hasn't confirmed yet
var _seq := 0
var _cur: Variant = null
var _host_cur: Variant = null
var _held := {}
var _changed := false
var _last_send := 0
var _last_seen := 0


func _init() -> void:
	title = "Shared game"
	size = Vector2i(1000, 600)
	min_size = Vector2i(320, 200)
	transient = false
	visible = false
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.08, 0.09)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_pic = Control.new()
	_pic.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pic.draw.connect(_draw_picture)
	add_child(_pic)
	window_input.connect(_on_window_input)
	focus_exited.connect(_release_all)
	mouse_exited.connect(func(): _cur = null; _changed = true)
	close_requested.connect(func(): _release_all(); flush(); hide())


func start(starter: String, color: Color) -> void:
	host_name = starter
	host_color = color
	frames_shown = 0
	_tex = null
	_img = null
	_versions.clear()
	_generation = -1
	_picture = 0
	_shown = 0
	_got.clear()
	_fitted = false
	_queue.clear()
	_seq = 0
	_held.clear()
	_host_cur = null
	may_control = false
	_last_seen = Time.get_ticks_msec()
	_update_title()
	popup_centered()


func _update_title() -> void:
	title = "Shared game · %s's screen%s" % [host_name, "" if may_control else " (watching)"]


## Where the picture is in the window: as large as fits, not stretched.
func _picture_rect() -> Rect2:
	var area := Vector2(size)
	if _tex == null:
		return Rect2(Vector2.ZERO, area)
	var s := Vector2(_tex.get_size())
	var fit := s * minf(area.x / s.x, area.y / s.y)
	return Rect2((area - fit) * 0.5, fit)


func _draw_picture() -> void:
	var r := _picture_rect()
	if _tex != null:
		_pic.draw_texture_rect(_tex, r, false)
		if _host_cur != null:
			Share.draw_cursor(_pic, r.position + _host_cur * r.size, host_color, host_name)
	var note := ""
	if _tex == null:
		note = "Waiting for %s's game to start…" % host_name
	elif Time.get_ticks_msec() - _last_seen > 3000:
		note = "No picture from %s…" % host_name
	if not note.is_empty():
		_pic.draw_string(ThemeDB.fallback_font, Vector2(20, 36), note, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color.WHITE)


# --- from the game ------------------------------------------------------------------------------------

func on_packet(b: PackedByteArray) -> void:
	var m := Share.decode(b)
	match m.get("k"):
		"s":
			_last_seen = Time.get_ticks_msec()
			var cur: Variant = Share.point(m.get("cur"))
			if cur != _host_cur:
				_host_cur = cur
				_pic.queue_redraw()
			if m.get("ack") is int:
				while not _queue.is_empty() and _queue[0][0] <= m.ack:
					_queue.pop_front()
			if may_control != (m.get("ctl") == true):
				may_control = not may_control
				_update_title()
		"p":
			_on_tiles(m)


func _on_tiles(m: Dictionary) -> void:
	var size = m.get("size")
	var tiles = m.get("t")
	if not (size is Vector2i and tiles is Array and m.get("id") is int and m.get("g") is int and m.get("f") is int):
		return
	if size.x < 1 or size.y < 1 or size.x > Share.MAX_SIDE or size.y > Share.MAX_SIDE:
		return
	_got.append(m.id)
	_changed = true
	if m.g < _generation:
		return
	if m.g > _generation or _img == null:
		_generation = m.g
		_versions.clear()
		if _img == null:
			_img = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		elif _img.get_size() != size:
			_img.resize(size.x, size.y)        # keep showing the old picture until the new one is in
	var g := Share.grid(_img.get_size())
	for t in tiles:
		if not (t is Array and t.size() == 3 and t[0] is int and t[1] is int and t[2] is PackedByteArray):
			continue
		if t[0] < 0 or t[0] >= g.x * g.y or t[1] <= int(_versions.get(t[0], 0)) or t[2].size() < 8:
			continue
		var part := Image.new()
		var err := part.load_png_from_buffer(t[2]) if t[2][0] == 0x89 else part.load_jpg_from_buffer(t[2])
		var r := Share.tile_rect(t[0], _img.get_size())
		if err != OK or part.get_size() != r.size:
			continue
		part.convert(Image.FORMAT_RGBA8)
		_img.blit_rect(part, Rect2i(Vector2i.ZERO, r.size), r.position)
		_versions[t[0]] = t[1]
		_stale = true
	_picture = maxi(_picture, m.f)


func _show_picture() -> void:
	_stale = false
	if _picture != _shown:
		_shown = _picture
		frames_shown += 1
	if _tex == null or Vector2i(_tex.get_size()) != _img.get_size():
		_tex = ImageTexture.create_from_image(_img)
	else:
		_tex.update(_img)
	if not _fitted:
		_fit_window()
	_pic.queue_redraw()


## Opens at the game's own size when the screen has room for it: one to one is sharpest.
func _fit_window() -> void:
	_fitted = true
	var room := Vector2(DisplayServer.screen_get_usable_rect(current_screen).size) * 0.9
	var s := Vector2(_img.get_size())
	size = Vector2i(s * minf(1.0, minf(room.x / s.x, room.y / s.y)))
	move_to_center()


# --- to the game --------------------------------------------------------------------------------------

func _on_window_input(e: InputEvent) -> void:
	var at := Vector2.ZERO
	if e is InputEventMouse:
		var r := _picture_rect()
		at = (e.position - r.position) / r.size
		var inside := Share.point(at) != null
		_cur = at if inside else null
		_changed = true
		if not inside:
			if not (e is InputEventMouseButton and not e.pressed):
				return
			at = at.clamp(Vector2.ZERO, Vector2.ONE)       # let go outside: still a release
	if not may_control:
		return
	var a := Share.pack_event(e, at)
	if a.is_empty():
		return
	if e is InputEventKey or e is InputEventMouseButton:
		var id := "%s%d" % [a[0], a[2] if a[0] == "k" and a[2] != 0 else a[1]]
		if e.pressed:
			_held[id] = a
		elif not _held.erase(id):
			return
	_push(a)


func _push(a: Array) -> void:
	# Only the newest position matters while the mouse is moving.
	if a[0] == "m" and not _queue.is_empty() and _queue[-1][1] == "m":
		_queue.pop_back()
	if _queue.size() >= MAX_QUEUE:
		return
	_seq += 1
	_queue.append([_seq] + a)
	_changed = true


func _release_all() -> void:
	for id in _held:
		var a: Array = _held[id].duplicate()
		if a[0] == "k":
			a[5] = false
			a[6] = false
		else:
			a[2] = false
			a[5] = 0
		_push(a)
	_held.clear()


func process() -> void:
	var now := Time.get_ticks_msec()
	var g := Share.grid(_img.get_size()) if _img != null else Vector2i.ZERO
	if _stale and (_tex != null or _versions.size() == g.x * g.y):      # no holes in the first one
		_show_picture()
	var wait := SEND_MS if _changed or not _queue.is_empty() else IDLE_SEND_MS
	if now - _last_send >= wait:
		flush()
	if now - _last_seen > 3000:
		_pic.queue_redraw()


func flush() -> void:
	_last_send = Time.get_ticks_msec()
	_changed = false
	if _got.size() > 200:
		_got = _got.slice(-24)
	packet.emit(var_to_bytes({"k": "i", "cur": _cur, "got": _got.slice(-24), "ev": _queue.slice(0, Share.MAX_EVENTS)}))
