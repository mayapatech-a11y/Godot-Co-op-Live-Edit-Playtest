@tool
extends RefCounted
## Shared on-screen annotations: markers, arrows and freehand drawings.
##
## Annotations are ephemeral session data (they are not saved in the project).
## 2D annotations store canvas/world coordinates, so they stay attached to the
## scene when zoom or window size changes. 3D markers/arrows store world points
## and are projected through each editor's own camera.

const Util := preload("res://addons/godot_coop/core/util.gd")
const Net := preload("res://addons/godot_coop/core/net.gd")
const Presence := preload("res://addons/godot_coop/editor/presence.gd")

const MAX_ITEMS := 240
const MAX_POINTS := Util.MAX_ANNOTATION_POINTS
const FADE_S := 0.8
const TOOLS := ["marker", "arrow", "freehand"]

var plugin
var items: Array = []
var active := false
var tool := "marker"
var color := Color("#ffcc00")
var ttl := 8.0
var width := 2.5

var _drawing := false
var _space := "2d"
var _start2 := Vector2.ZERO
var _start3 := Vector3.ZERO
var _points2: Array = []
var _points3: Array = []
var _scene := ""


func setup(p) -> void:
	plugin = p
	_load_prefs()


func _session():
	return plugin.session


func _online() -> bool:
	return _session() != null and _session().is_online()


func _load_prefs() -> void:
	var d: Dictionary = plugin.prefs.get("annotations", {})
	tool = String(d.get("tool", "marker"))
	if not TOOLS.has(tool):
		tool = "marker"
	color = Color.from_string(String(d.get("color", "ffcc00")), Color.GOLD)
	ttl = clampf(float(d.get("ttl", 8.0)), 0.0, 120.0)
	width = clampf(float(d.get("width", 2.5)), 1.0, 8.0)
	active = false


func _save_prefs() -> void:
	plugin.prefs["annotations"] = {
		"tool": tool,
		"color": color.to_html(false),
		"ttl": ttl,
		"width": width,
	}
	plugin.save_prefs()


func set_active(on: bool) -> void:
	active = on and plugin.feature("annotations", true)
	_drawing = false
	_points2.clear()
	_points3.clear()
	plugin.update_overlays()
	if active:
		plugin.toast("Annotate: left-click to place or draw, right-click to cancel.", 0)
	else:
		plugin.toast("Annotation mode off.", 0)


func set_tool(t: String) -> void:
	if TOOLS.has(t):
		tool = t
		_save_prefs()


func set_color(c: Color) -> void:
	color = c
	_save_prefs()


func set_ttl(v: float) -> void:
	ttl = clampf(v, 0.0, 120.0)
	_save_prefs()


func set_width(v: float) -> void:
	width = clampf(v, 1.0, 8.0)
	_save_prefs()


func clear_all(send := true) -> void:
	items.clear()
	_drawing = false
	_points2.clear()
	_points3.clear()
	if send and _online():
		_session().send({"t": "annot", "action": "clear"}, Net.CH_CTRL)
	plugin.update_overlays()


func process() -> void:
	if items.is_empty():
		return
	var now := Time.get_unix_time_from_system()
	var keep: Array = []
	var changed := false
	var fading := false
	for it in items:
		var life := float(it.get("ttl", 0.0))
		if life > 0.0 and now - float(it.get("created", now)) >= life:
			changed = true
		else:
			keep.append(it)
			fading = fading or (life > 0.0 and now - float(it.get("created", now)) > life - FADE_S)
	if changed:
		items = keep
	if changed or fading:
		plugin.update_overlays()


func _current_scene() -> String:
	var root := EditorInterface.get_edited_scene_root()
	return root.scene_file_path if root != null else ""


func _ray_point_3d(camera: Camera3D):
	if camera == null:
		return null
	var vp := camera.get_viewport()       # whichever 3D view the click was in
	if vp == null:
		return null
	var mp := vp.get_mouse_position()
	if not vp.get_visible_rect().has_point(mp):
		return null
	var from := camera.project_ray_origin(mp)
	var dir := camera.project_ray_normal(mp)
	var hit = Plane(Vector3.UP, 0.0).intersects_ray(from, dir)
	if hit == null:
		return from + dir * 10.0
	return hit


func on_2d_input(event: InputEvent) -> bool:
	if not active or not plugin.feature("annotations", true):
		return false
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			_cancel()
			return true
		if event.button_index != MOUSE_BUTTON_LEFT:
			return false
		var w = Presence.mouse_world_2d()
		if w == null:
			return false
		if event.pressed:
			_space = "2d"
			_scene = _current_scene()
			if tool == "marker":
				_add_item("marker", "2d", [[w.x, w.y]])
				return true
			_drawing = true
			_start2 = w
			_points2 = [[w.x, w.y]]
			return true
		if _drawing:
			_finish_2d(w)
			return true
	elif event is InputEventMouseMotion and _drawing and _space == "2d":
		var w = Presence.mouse_world_2d()
		if w == null:
			return true
		if tool == "freehand":
			var last: Array = _points2[_points2.size() - 1]
			if Vector2(last[0], last[1]).distance_to(w) >= 0.5 and _points2.size() < MAX_POINTS:
				_points2.append([w.x, w.y])
		elif tool == "arrow":
			_points2 = [[_start2.x, _start2.y], [w.x, w.y]]
		plugin.update_overlays()
		return true
	return false


func _finish_2d(w: Vector2) -> void:
	_drawing = false
	if _points2.is_empty():
		return
	if tool == "arrow":
		if _start2.distance_to(w) >= 0.5:
			_add_item("arrow", "2d", [[_start2.x, _start2.y], [w.x, w.y]])
	elif tool == "freehand":
		if _points2.size() >= 2:
			_add_item("freehand", "2d", _points2)
	else:
		_add_item("marker", "2d", [[w.x, w.y]])
	_points2.clear()


func on_3d_input(camera: Camera3D, event: InputEvent) -> bool:
	if not active or not plugin.feature("annotations", true):
		return false
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			_cancel()
			return true
		if event.button_index != MOUSE_BUTTON_LEFT:
			return false
		var p = _ray_point_3d(camera)
		if p == null:
			return false
		if event.pressed:
			_space = "3d"
			_scene = _current_scene()
			if tool == "marker" or tool == "freehand":
				_add_item("marker", "3d", [[p.x, p.y, p.z]])
				return true
			_drawing = true
			_start3 = p
			_points3 = [[p.x, p.y, p.z]]
			return true
		if _drawing:
			if tool == "arrow" and _start3.distance_to(p) >= 0.05:
				_add_item("arrow", "3d", [[_start3.x, _start3.y, _start3.z], [p.x, p.y, p.z]])
			_drawing = false
			_points3.clear()
			return true
	elif event is InputEventMouseMotion and _drawing and _space == "3d" and tool == "arrow":
		var p = _ray_point_3d(camera)
		if p != null:
			_points3 = [[_start3.x, _start3.y, _start3.z], [p.x, p.y, p.z]]
			plugin.update_overlays()
		return true
	return false


func _cancel() -> void:
	_drawing = false
	_points2.clear()
	_points3.clear()
	plugin.update_overlays()


func _trim() -> void:
	while items.size() > MAX_ITEMS:
		items.pop_front()


func _add_item(kind: String, space: String, pts: Array) -> void:
	if pts.is_empty() or pts.size() > MAX_POINTS:
		return
	var scene := _scene if not _scene.is_empty() else _current_scene()
	if scene.is_empty() or _session() == null:
		return
	var it := {
		"t": "annot",
		"action": "add",
		"id": Util.random_hex(6),
		"by": _session().my_pid,
		"name": _session().peer_name(_session().my_pid),
		"color": color.to_html(false),
		"scene": scene,
		"space": space,
		"kind": kind,
		"pts": pts.duplicate(true),
		"width": width,
		"created": Time.get_unix_time_from_system(),
		"ttl": ttl,
	}
	items.append(it)
	_trim()
	if _online():
		_session().send({
			"t": "annot",
			"action": "add",
			"id": it.id,
			"color": it.color,
			"scene": scene,
			"space": space,
			"kind": kind,
			"pts": it.pts,
			"width": width,
			"ttl": ttl,
		}, Net.CH_CTRL)
	plugin.update_overlays()


func on_message(m: Dictionary) -> void:
	if String(m.get("action", "")) == "clear":
		items.clear()
		plugin.update_overlays()
		return
	if String(m.get("action", "")) != "add":
		return
	var scene := String(m.get("scene", ""))
	if not scene.begins_with("res://"):
		return
	var kind := String(m.get("kind", ""))
	if not ["marker", "arrow", "freehand"].has(kind):
		return
	var space := String(m.get("space", "2d"))
	if not ["2d", "3d"].has(space):
		return
	var pts: Array = m.get("pts", [])
	if not _valid_points(pts, space):
		return
	var by := int(m.get("by", 0))
	var it := {
		"t": "annot",
		"action": "add",
		"id": String(m.get("id", Util.random_hex(6))),
		"by": by,
		"name": _session().peer_name(by) if _session() != null else "?",
		"color": String(m.get("color", "ffcc00")),
		"scene": scene,
		"space": space,
		"kind": kind,
		"pts": pts.duplicate(true),
		"width": clampf(float(m.get("width", 2.5)), 1.0, 8.0),
		"created": Time.get_unix_time_from_system(),
		"ttl": clampf(float(m.get("ttl", 8.0)), 0.0, 120.0),
	}
	items.append(it)
	_trim()
	plugin.update_overlays()


func _valid_points(pts: Array, space: String) -> bool:
	if pts.is_empty() or pts.size() > MAX_POINTS:
		return false
	for p in pts:
		if not (p is Array) or p.size() != (2 if space == "2d" else 3):
			return false
		for v in p:
			if not is_finite(float(v)):
				return false
	return true


func _alpha(it: Dictionary) -> float:
	var life := float(it.get("ttl", 0.0))
	if life <= 0.0:
		return 1.0
	var age := Time.get_unix_time_from_system() - float(it.get("created", 0.0))
	if age >= life:
		return 0.0
	var left := life - age
	if left < FADE_S:
		return clampf(left / FADE_S, 0.0, 1.0)
	return 1.0


func _label(ov: Control, at: Vector2, text: String, col: Color) -> void:
	if text.is_empty():
		return
	var font := ov.get_theme_default_font()
	var fs := int(12 * EditorInterface.get_editor_scale())
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var r := Rect2(at + Vector2(0, -fs - 6), Vector2(w + 10, fs + 6))
	ov.draw_rect(r, col)
	ov.draw_string(font, r.position + Vector2(5, fs + 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.BLACK if col.get_luminance() > 0.6 else Color.WHITE)


func _draw_marker(ov: Control, at: Vector2, col: Color, name: String) -> void:
	var k := EditorInterface.get_editor_scale()
	ov.draw_line(at + Vector2(0, -6) * k, at + Vector2(0, 8) * k, col, 2.0 * k)
	ov.draw_circle(at + Vector2(0, -6) * k, 6.0 * k, col)
	ov.draw_arc(at + Vector2(0, -6) * k, 8.5 * k, 0, TAU, 32, col, 1.5 * k)
	_label(ov, at + Vector2(10, 10) * k, name, col)


func _draw_arrow(ov: Control, a: Vector2, b: Vector2, col: Color, w: float) -> void:
	ov.draw_line(a, b, col, w)
	var d := b - a
	if d.length() < 0.01:
		return
	var dir := d.normalized()
	var side := Vector2(-dir.y, dir.x)
	var k := EditorInterface.get_editor_scale()
	var head := dir * 12.0 * k
	ov.draw_line(b, b - head + side * 6.0 * k, col, w)
	ov.draw_line(b, b - head - side * 6.0 * k, col, w)


func draw_2d(ov: Control) -> void:
	if not plugin.feature("annotations", true):
		return
	var scene := _current_scene()
	if scene.is_empty():
		return
	for it in items:
		if String(it.get("scene", "")) != scene or String(it.get("space", "2d")) != "2d":
			continue
		var a := _alpha(it)
		if a <= 0.0:
			continue
		var col := Color.from_string(String(it.get("color", "ffcc00")), Color.GOLD)
		col.a = a
		var pts: Array = it.get("pts", [])
		var kind := String(it.get("kind", "marker"))
		var w := float(it.get("width", 2.5))
		if kind == "marker" and pts.size() >= 1:
			_draw_marker(ov, Presence.world_to_overlay(Vector2(pts[0][0], pts[0][1])), col, String(it.get("name", "")))
		elif kind == "arrow" and pts.size() >= 2:
			_draw_arrow(ov, Presence.world_to_overlay(Vector2(pts[0][0], pts[0][1])), Presence.world_to_overlay(Vector2(pts[1][0], pts[1][1])), col, w)
		elif kind == "freehand" and pts.size() >= 2:
			var poly := PackedVector2Array()
			for q in pts:
				poly.append(Presence.world_to_overlay(Vector2(q[0], q[1])))
			ov.draw_polyline(poly, col, w)


func draw_3d(ov: Control, camera: Camera3D) -> void:
	if not plugin.feature("annotations", true) or camera == null:
		return
	var scene := _current_scene()
	if scene.is_empty():
		return
	for it in items:
		if String(it.get("scene", "")) != scene or String(it.get("space", "")) != "3d":
			continue
		var a := _alpha(it)
		if a <= 0.0:
			continue
		var col := Color.from_string(String(it.get("color", "ffcc00")), Color.GOLD)
		col.a = a
		var pts: Array = it.get("pts", [])
		var kind := String(it.get("kind", "marker"))
		if kind == "marker" and pts.size() >= 1:
			var p := Vector3(pts[0][0], pts[0][1], pts[0][2])
			if not camera.is_position_behind(p):
				_draw_marker(ov, camera.unproject_position(p), col, String(it.get("name", "")))
		elif kind == "arrow" and pts.size() >= 2:
			var a3 := Vector3(pts[0][0], pts[0][1], pts[0][2])
			var b3 := Vector3(pts[1][0], pts[1][1], pts[1][2])
			if not camera.is_position_behind(a3) and not camera.is_position_behind(b3):
				_draw_arrow(ov, camera.unproject_position(a3), camera.unproject_position(b3), col, float(it.get("width", 2.5)))
