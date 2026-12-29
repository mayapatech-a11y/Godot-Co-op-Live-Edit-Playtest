@tool
extends RefCounted
## Shared by both ends of a "one shared game" playtest: runtime/screen_agent.gd (inside the
## starter's game) and editor/screen_view.gd (the window everyone else gets in their editor).
##
## Packets are var_to_bytes() dictionaries, sent over the playtest tunnel. It may lose packets, so
## each side confirms what it got and the other repeats the rest.
##   agent -> view   {"k":"p", id, f, g, size, t}   parts of the picture: t = [[tile, version, image], ...],
##                                                  f = picture number, g = changes when the size does
##                   {"k":"s", cur, ack, ctl}       starter's cursor, last event seen, may you control
##   view -> agent   {"k":"i", cur, got, ev}        cursor, packet ids received, events [[seq, ...], ...]
## Positions are fractions (0..1) of the game picture, so window sizes don't matter.
##
## The game and the starter's editor talk over a local TCP connection (Pipe): [pid, packet] for a
## teammate's packets and [0, people] from the editor itself, so nobody can pose as someone else.

const TILE := Vector2i(256, 144)     # multiples of 16, so JPEG blocks line up and seams don't show
const MAX_SIDE := 4096
const MAX_EVENTS := 64               # per packet


## Length-prefixed packets over a local TCP connection, without ever blocking the caller.
class Pipe:
	const MAX_PACKET := 1024 * 1024
	const MAX_WAITING := 8 * 1024 * 1024
	var peer: StreamPeerTCP
	var _in := PackedByteArray()
	var _out := PackedByteArray()

	func _init(p: StreamPeerTCP) -> void:
		peer = p

	func is_open() -> bool:
		return peer.get_status() == StreamPeerTCP.STATUS_CONNECTED

	func send(v: Variant) -> void:
		if _out.size() > MAX_WAITING:
			return
		var b := var_to_bytes(v)
		var head := PackedByteArray()
		head.resize(4)
		head.encode_u32(0, b.size())
		_out.append_array(head)
		_out.append_array(b)

	## Hands over what's waiting, as far as the other side has room.
	func flush() -> void:
		peer.poll()
		if is_open() and not _out.is_empty():
			peer.set_no_delay(true)
			var r := peer.put_partial_data(_out)
			if r[0] == OK and r[1] > 0:
				_out = _out.slice(r[1])

	## The packets that arrived.
	func poll() -> Array:
		peer.poll()
		var got := []
		if not is_open():
			return got
		var n := peer.get_available_bytes()
		if n > 0:
			var r := peer.get_partial_data(n)
			if r[0] == OK:
				_in.append_array(r[1])
		var at := 0
		while _in.size() - at >= 4:
			var size := _in.decode_u32(at)
			if size > MAX_PACKET:
				peer.disconnect_from_host()
				return got
			if _in.size() - at - 4 < size:
				break
			got.append(bytes_to_var(_in.slice(at + 4, at + 4 + size)))
			at += 4 + size
		if at > 0:
			_in = _in.slice(at)
		return got


static func grid(size: Vector2i) -> Vector2i:
	return Vector2i(ceili(float(size.x) / TILE.x), ceili(float(size.y) / TILE.y))


static func tile_rect(i: int, size: Vector2i) -> Rect2i:
	var g := grid(size)
	return Rect2i(Vector2i(i % g.x, i / g.x) * TILE, TILE).intersection(Rect2i(Vector2i.ZERO, size))


static func decode(b: PackedByteArray) -> Dictionary:
	if b.size() < 8:
		return {}
	var v = bytes_to_var(b)
	return v if v is Dictionary else {}


## A fraction pair from the network, or null when it isn't one.
static func point(v) -> Variant:
	if v is Vector2 and v.is_finite() and Rect2(0, 0, 1.0001, 1.0001).has_point(v):
		return v
	return null


## InputEvent -> array, or [] for events that aren't shared. `at` is the position in the picture.
## The device number has to be kept: actions only match events with the right one.
static func pack_event(e: InputEvent, at: Vector2) -> Array:
	if e is InputEventKey:
		return ["k", e.keycode, e.physical_keycode, e.key_label, e.unicode, e.pressed, e.echo, _mods(e), e.device]
	if e is InputEventMouseButton:
		return ["b", e.button_index, e.pressed, e.double_click, e.factor, e.button_mask, _mods(e), at, e.device]
	if e is InputEventMouseMotion:
		return ["m", e.button_mask, _mods(e), at, e.device]
	return []


static func unpack_event(a: Array, size: Vector2) -> InputEvent:
	if a.is_empty():
		return null
	match a[0]:
		"k":
			if a.size() != 9 or not _ints(a, [1, 2, 3, 4, 7, 8]):
				return null
			var k := InputEventKey.new()
			k.keycode = a[1]
			k.physical_keycode = a[2]
			k.key_label = a[3]
			k.unicode = a[4]
			k.pressed = a[5] == true
			k.echo = a[6] == true
			_set_mods(k, a[7])
			k.device = a[8]
			return k
		"b":
			if a.size() != 9 or not _ints(a, [1, 5, 6, 8]) or not a[4] is float or point(a[7]) == null:
				return null
			if a[1] < MOUSE_BUTTON_LEFT or a[1] > MOUSE_BUTTON_XBUTTON2:
				return null
			var b := InputEventMouseButton.new()
			b.button_index = a[1]
			b.pressed = a[2] == true
			b.double_click = a[3] == true
			b.factor = a[4]
			b.button_mask = a[5]
			_set_mods(b, a[6])
			b.device = a[8]
			b.position = a[7] * size
			b.global_position = b.position
			return b
		"m":
			if a.size() != 5 or not _ints(a, [1, 2, 4]) or point(a[3]) == null:
				return null
			var m := InputEventMouseMotion.new()
			m.button_mask = a[1]
			_set_mods(m, a[2])
			m.device = a[4]
			m.position = a[3] * size
			m.global_position = m.position
			return m
	return null


static func _ints(a: Array, at: Array) -> bool:
	for i in at:
		if not a[i] is int:
			return false
	return true


static func _mods(e: InputEventWithModifiers) -> int:
	return int(e.shift_pressed) | int(e.ctrl_pressed) << 1 | int(e.alt_pressed) << 2 | int(e.meta_pressed) << 3


static func _set_mods(e: InputEventWithModifiers, m: int) -> void:
	e.shift_pressed = m & 1
	e.ctrl_pressed = m & 2
	e.alt_pressed = m & 4
	e.meta_pressed = m & 8


static func draw_cursor(on: Control, at: Vector2, color: Color, name: String) -> void:
	var pts := PackedVector2Array([at, at + Vector2(0, 17), at + Vector2(4.5, 13), at + Vector2(12, 12)])
	on.draw_colored_polygon(pts, color)
	pts.append(at)
	on.draw_polyline(pts, Color(0, 0, 0, 0.7), 1.0, true)
	var font := ThemeDB.fallback_font
	var w := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	on.draw_rect(Rect2(at + Vector2(12, 14), Vector2(w + 8, 18)), color)
	on.draw_string(font, at + Vector2(16, 28), name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
		Color.BLACK if color.get_luminance() > 0.55 else Color.WHITE)
