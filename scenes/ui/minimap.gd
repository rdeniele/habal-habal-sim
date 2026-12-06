class_name Minimap
extends Control
## Corner minimap (turns with the camera) or full-screen map (north up, whole city).
## Two layers so it stays fast on a big city:
##   this Control      -> background, sea, roads (minimap: only nearby roads; full map: drawn once)
##   _overlay (child)  -> GPS route, places, landmarks, pin, target, you (redrawn every frame)
## Performance: the full map's ~15,000 roads and ~1,400 food stalls are packed once into a few
## big line lists and drawn in 3 calls (drawing them one by one made opening the map lag).
## Full map: mouse wheel (or + / -) zooms, drag to move around, Space centers on you,
## click = drop a pin (GPS takes you there), right click = remove the pin.
## Street names show up when you zoom in.

signal clicked(world_pos: Vector3, button: int)

const ROAD_COLOR := Color("#5b6470")
const MAJOR_ROAD_COLOR := Color("#8d96a3")
const BG_COLOR := Color(0.13, 0.2, 0.16, 0.9)
const SEA_COLOR := Color(0.16, 0.36, 0.55, 0.95)
const ROUTE_COLOR := Color("#29b6f6")
const STALL_COLOR := Color("#f4a261")
const PIN_COLOR := Color("#ff5dc8")
const MOTOR_COLOR := Color("#ff7b54")
const LANDMARK_COLOR := Color("#c77dff")
const ENFORCER_COLOR := Color("#d4ff3a")
const DRINK_COLOR := Color("#4cc9f0")
const GAS_COLOR := Color("#e63946")
const SEARCH_COLOR := Color(0.3, 0.55, 1.0, 0.22)
## Map filters (shared by every map). Click the legend on the big map (M) to switch them.
static var show_food := true
static var show_drinks := true
static var show_gas := true
const LEGEND := [["food", "Food", "#f4a261"], ["drinks", "Drinks / water", "#4cc9f0"], ["gas", "Gas", "#e63946"]]
const ICONS := {
	"home": ["H", Color("#ffd166")],
	"gas_station": ["G", Color("#e63946")],
	"motor_shop": ["M", Color("#3d8bd9")],
	"repair_shop": ["R", Color("#efa83d")],
	"clinic": ["+", Color("#f8f9fa")],
	"driving_school": ["S", Color("#7bc96f")],
	"sari_sari": ["T", Color("#f4a261")],      # tindahan
	"karinderya": ["K", Color("#e76f51")],
}
## Short names for the big places (shown on the maps).
const LANDMARK_SHORT := {
	"cathedral": "Cathedral", "plaza": "Plaza", "capitol": "Capitol", "lagoon": "Lagoon",
	"sm": "SM City", "ayala": "Ayala",
}

var world: GameWorld:
	set(value):
		world = value
		_sea_tris = PackedInt32Array()
		_sea_checked = false
		_packed = false
		queue_redraw()
var full := false            # true = full-screen map (north up)
var meters_across := 260.0   # minimap zoom (how many meters fit across)

var center := Vector3.ZERO   # usually the player
var view_yaw := 0.0          # camera yaw: minimap rotates so "up" = where you look
var facing_yaw := 0.0        # which way you face (arrow)
var route := PackedVector3Array()
var has_target := false
var target := Vector3.ZERO
var target_color := Color.WHITE
var has_pin := false
var pin := Vector3.ZERO
var has_motor := false      # your parked motor (not shown while you ride it)
var motor_pos := Vector3.ZERO
var enforcers := PackedVector3Array()   # traffic enforcers nearby (minimap only)
var zones: Array[Dictionary] = []       # today's bad areas: {"pos", "radius"}
var zone_color := Color.TRANSPARENT
var map_zoom := 1.0                     # full map: 1 = whole city fits, up to MAX_ZOOM
var map_pan := Vector2.ZERO             # full map: how far (meters) the view moved from the city center
const MAX_ZOOM := 16.0
const LABEL_ZOOM := 3.0                 # street names appear from this zoom
var _press_pos := Vector2.ZERO
var _pressing := false
var _dragging := false
var _labels_sorted := false

var _scale := 1.0
var _origin := Vector2.ZERO
var _font: Font
var _overlay: Control
var _sea_tris := PackedInt32Array()
var _sea_checked := false
# packed full-map geometry (world x/z coordinates)
var _packed := false
var _minor := PackedVector2Array()
var _major := PackedVector2Array()
var _stalls := PackedVector2Array()
var _drink_dots := PackedVector2Array()
var _stall_kind := {}            # stall position -> "food" / "drinks"
var _stall_kind_n := -1
var police_search := {}          # {"pos": Vector3, "radius": float} while police look for you


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP if full else Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)
	resized.connect(queue_redraw)


## Called every frame. The full map's roads only redraw when asked (redraw_roads()).
func refresh() -> void:
	if not full:
		queue_redraw()
	_overlay.queue_redraw()


func redraw_roads() -> void:
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if not full or world == null:
		return
	_update_transform()
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			var hit := _legend_hit(mb.position)
			if hit != "":
				match hit:
					"food": show_food = not show_food
					"drinks": show_drinks = not show_drinks
					"gas": show_gas = not show_gas
				_packed = false
				_view_changed()
				accept_event()
				return
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					zoom_at(mb.position, 1.25)
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					zoom_at(mb.position, 0.8)
			MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_pressing = true
					_dragging = false
					_press_pos = mb.position
				else:
					if _pressing and not _dragging:
						clicked.emit(_to_world(mb.position), MOUSE_BUTTON_LEFT)   # a click, not a drag: pin
					_pressing = false
					_dragging = false
			MOUSE_BUTTON_RIGHT:
				if mb.pressed:
					clicked.emit(_to_world(mb.position), MOUSE_BUTTON_RIGHT)
		accept_event()
	elif event is InputEventMouseMotion and _pressing:
		var mm := event as InputEventMouseMotion
		if not _dragging and mm.position.distance_to(_press_pos) > 6.0:
			_dragging = true
		if _dragging:
			map_pan -= mm.relative / _scale
			_clamp_pan()
			_view_changed()
		accept_event()


func _unhandled_input(event: InputEvent) -> void:
	if not full or not is_visible_in_tree() or world == null:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k := (event as InputEventKey).physical_keycode
		if k == KEY_EQUAL or k == KEY_KP_ADD:
			zoom_at(size * 0.5, 1.5)
		elif k == KEY_MINUS or k == KEY_KP_SUBTRACT:
			zoom_at(size * 0.5, 1.0 / 1.5)
		elif k == KEY_SPACE:
			center_on(center, maxf(map_zoom, 5.0))
		else:
			return
		get_viewport().set_input_as_handled()


## Zoom by `factor`, keeping the spot under `screen_pos` where it is.
func zoom_at(screen_pos: Vector2, factor: float) -> void:
	_update_transform()
	var before := _to_world(screen_pos)
	map_zoom = clampf(map_zoom * factor, 1.0, MAX_ZOOM)
	_update_transform()
	var after := _to_world(screen_pos)
	map_pan += Vector2(before.x - after.x, before.z - after.z)
	_clamp_pan()
	_view_changed()


## Look at a spot (e.g. yourself) at a zoom level.
func center_on(pos: Vector3, zoom: float) -> void:
	var m := world.get_map_rect()
	map_zoom = clampf(zoom, 1.0, MAX_ZOOM)
	map_pan = Vector2(pos.x, pos.z) - m.get_center()
	_clamp_pan()
	_view_changed()


func _clamp_pan() -> void:
	var half := world.get_map_rect().size * 0.5
	map_pan = map_pan.clamp(-half, half)


func _view_changed() -> void:
	queue_redraw()
	_overlay.queue_redraw()


func _update_transform() -> void:
	if full and world != null:
		var m := world.get_map_rect()
		_scale = minf(size.x / m.size.x, size.y / m.size.y) * 0.96 * map_zoom
	else:
		_scale = minf(size.x, size.y) / meters_across
	_origin = size * 0.5


## Meters per screen pixel (to turn "click within 12 px" into meters).
func meters_per_pixel() -> float:
	_update_transform()
	return 1.0 / maxf(_scale, 0.0001)


## The big named places (SM, Ayala, Cathedral...) if this world has them.
func get_landmarks() -> Array:
	if world == null:
		return []
	var lms: Variant = world.get("landmarks")
	return lms if lms is Array else []


# --- Background layer: sea + roads ---------------------------------------------

func _draw() -> void:
	if world == null:
		return
	_update_transform()
	var bg := StyleBoxFlat.new()
	bg.bg_color = BG_COLOR
	bg.set_corner_radius_all(16 if not full else 10)
	bg.border_color = Color(1, 1, 1, 0.25)
	bg.set_border_width_all(2)
	draw_style_box(bg, Rect2(Vector2.ZERO, size))
	_draw_sea()
	if full:
		var border := world.get_boundary_polygon()
		if border.size() >= 3:
			var pts := PackedVector2Array()
			for p in border:
				pts.append(_to_screen(Vector3(p.x, 0, p.y)))
			pts.append(pts[0])
			draw_polyline(pts, Color(1.0, 0.85, 0.4, 0.7), 2.0)
		_draw_full_roads()
		return

	var rg := world.road_graph
	var ids := rg.segments_near(center, meters_across * 0.75)
	# minor roads first, then major roads on top
	for pass_major: bool in [false, true]:
		for idx: int in ids:
			var seg: Dictionary = rg.segments[idx]
			var major: bool = seg.get("major", false)
			if major != pass_major:
				continue
			var ends := rg.segment_ends(seg)
			var w := maxf(2.0, float(seg["width"]) * _scale)
			draw_line(_to_screen(ends[0]), _to_screen(ends[1]), MAJOR_ROAD_COLOR if major else ROAD_COLOR, w)


## Pack every road and food stall into 3 line lists (once), then draw them in 3 calls.
func _pack_full_map() -> void:
	_packed = true
	_minor.clear()
	_major.clear()
	_stalls.clear()
	_drink_dots.clear()
	var rg := world.road_graph
	for seg in rg.segments:
		var ends := rg.segment_ends(seg)
		var arr := _major if bool(seg.get("major", false)) else _minor
		arr.append(Vector2(ends[0].x, ends[0].z))
		arr.append(Vector2(ends[1].x, ends[1].z))
	for s in world.food_stalls:
		var kind := stall_kind(s)
		if not _shown(kind):
			continue
		var arr := _drink_dots if kind == "drinks" else _stalls
		arr.append(Vector2(s.x - 4.0, s.z))   # a short thick line = a little square dot
		arr.append(Vector2(s.x + 4.0, s.z))


## "food" or "drinks" (6/Seven stores and water refilling stations).
func stall_kind(s: Vector3) -> String:
	if _stall_kind_n != world.food_stalls.size():
		_stall_kind_n = world.food_stalls.size()
		_stall_kind.clear()
		for w in world.water_stations:
			_stall_kind[w] = "drinks"
		for w in world.seven_stores:
			_stall_kind[w] = "drinks"
	return _stall_kind.get(s, "food")


func _shown(kind: String) -> bool:
	match kind:
		"food": return show_food
		"drinks": return show_drinks
		"gas": return show_gas
	return true


func _legend_rect(i: int) -> Rect2:
	return Rect2(Vector2(12, size.y - 40 - (LEGEND.size() - i) * 24), Vector2(150, 21))


## Which legend row (if any) is under this screen point ("" = none).
func _legend_hit(p: Vector2) -> String:
	if not full:
		return ""
	for i in LEGEND.size():
		if _legend_rect(i).has_point(p):
			return str(LEGEND[i][0])
	return ""


func _draw_legend() -> void:
	var o := _overlay
	var bg := Rect2(_legend_rect(0).position - Vector2(6, 6), Vector2(162, LEGEND.size() * 24 + 8))
	o.draw_rect(bg, Color(0, 0, 0, 0.55))
	for i in LEGEND.size():
		var r := _legend_rect(i)
		var on := _shown(str(LEGEND[i][0]))
		var c := Color(str(LEGEND[i][2]))
		o.draw_rect(Rect2(r.position + Vector2(2, 3), Vector2(15, 15)), c if on else Color(c, 0.25))
		o.draw_rect(Rect2(r.position + Vector2(2, 3), Vector2(15, 15)), Color.WHITE, false, 1.0)
		if on:
			o.draw_string(_font, r.position + Vector2(4, 16), "✓", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("#1d2733"))
		o.draw_string(_font, r.position + Vector2(24, 15), str(LEGEND[i][1]), HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
			Color(1, 1, 1, 0.95 if on else 0.45))


func _draw_full_roads() -> void:
	if not _packed:
		_pack_full_map()
	var c := _view_center()
	# draw in world meters, scaled to the screen by the canvas transform
	draw_set_transform(_origin - c * _scale, 0.0, Vector2(_scale, _scale))
	var px := 1.0 / _scale
	if not _minor.is_empty():
		draw_multiline(_minor, ROAD_COLOR, 1.3 * px)
	if not _major.is_empty():
		draw_multiline(_major, MAJOR_ROAD_COLOR, 2.4 * px)
	if not _stalls.is_empty():
		draw_multiline(_stalls, STALL_COLOR, 3.0 * px)
	if not _drink_dots.is_empty():
		draw_multiline(_drink_dots, DRINK_COLOR, 3.0 * px)
	draw_set_transform(Vector2.ZERO)


func _draw_sea() -> void:
	var sea := world.get_sea_polygon()
	if sea.size() < 3:
		return
	if not _sea_checked:
		_sea_checked = true
		_sea_tris = Geometry2D.triangulate_polygon(sea)
	if _sea_tris.is_empty():
		return
	var pts := PackedVector2Array()
	for p in sea:
		pts.append(_to_screen(Vector3(p.x, 0, p.y)))
	# Already triangulated: hand the triangles straight to the renderer (no re-triangulation).
	var colors := PackedColorArray()
	colors.resize(pts.size())
	colors.fill(SEA_COLOR)
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), _sea_tris, pts, colors)


# --- Overlay layer: route, places, you -------------------------------------------

func _draw_overlay() -> void:
	if world == null:
		return
	_update_transform()
	var o := _overlay
	var rect := Rect2(Vector2.ZERO, size)

	# Today's bad areas (CityDay), under the GPS line
	for z in zones:
		o.draw_circle(_to_screen(z["pos"]), maxf(float(z["radius"]) * _scale, 3.0), zone_color)
	# Where the police are looking for you
	if not police_search.is_empty():
		var sc := _to_screen(police_search["pos"])
		var sr := maxf(float(police_search["radius"]) * _scale, 6.0)
		o.draw_circle(sc, sr, SEARCH_COLOR)
		o.draw_arc(sc, sr, 0.0, TAU, 48, Color(0.45, 0.65, 1.0, 0.85), 2.0)

	if route.size() >= 2:
		var pts := PackedVector2Array()
		for p in route:
			pts.append(_to_screen(p))
		o.draw_polyline(pts, ROUTE_COLOR, 4.0 if not full else 3.0, true)

	if not full:
		# Food stalls nearby (the full map has them in the road layer)
		var stall_r := meters_across * 0.75
		for s in world.food_stalls:
			if Vector2(s.x - center.x, s.z - center.z).length() > stall_r:
				continue
			var kind := stall_kind(s)
			if not _shown(kind):
				continue
			var sp := _to_screen(s)
			if rect.grow(-4).has_point(sp):
				o.draw_circle(sp, 3.0, DRINK_COLOR if kind == "drinks" else STALL_COLOR)
		# Traffic enforcers nearby (so you know which crossings are watched)
		for e in enforcers:
			var ep := _to_screen(e)
			if rect.grow(-4).has_point(ep):
				o.draw_circle(ep, 4.5, Color(0, 0, 0, 0.6))
				o.draw_circle(ep, 3.2, ENFORCER_COLOR)

	if full and map_zoom >= LABEL_ZOOM:
		_draw_street_names(rect)

	# Landmarks (SM, Ayala, Cathedral...)
	for lm: Dictionary in get_landmarks():
		var lp := _to_screen(Vector3(float(lm["x"]), 0, float(lm["z"])))
		if not full and not rect.grow(-8).has_point(lp):
			continue
		_draw_icon(lp, "★", LANDMARK_COLOR, 7.0 if not full else 6.0)
		if full:
			var name_text: String = LANDMARK_SHORT.get(str(lm["id"]), str(lm.get("name", "")))
			_draw_tag(lp + Vector2(9, -2), name_text, LANDMARK_COLOR)

	# Places
	for place in world.places:
		var type: String = place.get("type", place["id"])
		if not ICONS.has(type):
			continue
		if type == "gas_station" and not show_gas:
			continue
		if (type == "karinderya" or type == "sari_sari") and not show_food:
			continue
		var icon: Array = ICONS[type]
		var pos := _to_screen(place["door"])
		if full and (type == "gas_station" or type == "clinic") and map_zoom < LABEL_ZOOM:
			o.draw_circle(pos, 3.5, icon[1])   # many of these: small dots on the big map
			continue
		if not full:
			if type == "home":
				pos = _clamp_to_edge(pos, 12.0)   # HOME always shows, at the edge if far away
			elif not rect.grow(-6).has_point(pos):
				continue
		_draw_icon(pos, icon[0], icon[1], 9.0 if type == "home" else 7.0)
		if full and type == "home":
			_draw_tag(pos + Vector2(11, -2), "HOME", icon[1])

	# Your pin
	if has_pin:
		var pp := _to_screen(pin)
		if not full:
			pp = _clamp_to_edge(pp, 12.0)
		_draw_pin(pp)

	if has_target:
		var tp := _to_screen(target)
		if not full:
			tp = _clamp_to_edge(tp, 10.0)
		o.draw_circle(tp, 8.0, Color(0, 0, 0, 0.5))
		o.draw_circle(tp, 6.5, target_color)

	# Your parked motor: always on the minimap, at the edge when far away
	if has_motor:
		var mp := _to_screen(motor_pos)
		if not full:
			mp = _clamp_to_edge(mp, 12.0)
		_draw_motor(mp)
		if full:
			_draw_tag(mp + Vector2(13, 4), "MY MOTOR", MOTOR_COLOR)

	# You (arrow)
	var me := _to_screen(center)
	var fwd := Vector2(-sin(facing_yaw), -cos(facing_yaw))
	if not full:
		fwd = fwd.rotated(view_yaw)
	var side := Vector2(-fwd.y, fwd.x)
	var arrow := PackedVector2Array([me + fwd * 10.0, me - fwd * 6.0 + side * 7.0, me - fwd * 3.0, me - fwd * 6.0 - side * 7.0])
	o.draw_colored_polygon(arrow, Color.WHITE)
	o.draw_polyline(PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[3], arrow[0]]), Color(0, 0, 0, 0.6), 1.5)

	if not full:
		var north := (Vector2(0, -1).rotated(view_yaw) * (minf(size.x, size.y) * 0.5 - 12.0)) + _origin
		o.draw_string(_font, north + Vector2(-5, 5), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("#ff6b6b"))
	else:
		_draw_legend()
		o.draw_string(_font, Vector2(12, size.y - 12),
			"Wheel / + -: zoom (%.0fx)   Drag: move   Space: find me   Click: pin   Right click: remove pin   Esc: close" % map_zoom,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.85))
		var credit := world.get_map_credit()
		if credit != "":
			o.draw_string(_font, Vector2(size.x - 330, 20), credit, HORIZONTAL_ALIGNMENT_RIGHT, 320, 12, Color(1, 1, 1, 0.7))


func _to_screen(p: Vector3) -> Vector2:
	var c := center
	if full:
		var vc := _view_center()
		c = Vector3(vc.x, 0, vc.y)
	var rel := Vector2(p.x - c.x, p.z - c.z)
	if not full:
		rel = rel.rotated(view_yaw)
	return _origin + rel * _scale


## Screen point on the full map -> world position.
func _to_world(sp: Vector2) -> Vector3:
	var c := _view_center()
	var rel := (sp - _origin) / _scale
	return Vector3(c.x + rel.x, 0, c.y + rel.y)


## Full map: the world point in the middle of the view.
func _view_center() -> Vector2:
	return world.get_map_rect().get_center() + map_pan


func _clamp_to_edge(p: Vector2, margin: float) -> Vector2:
	var half := size * 0.5 - Vector2(margin, margin)
	var rel := p - _origin
	var k := maxf(absf(rel.x) / half.x, absf(rel.y) / half.y)
	return _origin + rel / k if k > 1.0 else p


func _draw_icon(pos: Vector2, letter: String, color: Color, radius: float) -> void:
	var o := _overlay
	o.draw_circle(pos, radius + 1.5, Color(0, 0, 0, 0.55))
	o.draw_circle(pos, radius, color)
	var fs := int(radius * 1.5)
	o.draw_string(_font, pos + Vector2(-radius, fs * 0.36), letter, HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, fs, Color("#1d2733"))


## Street names along the roads (zoomed-in full map). Big and long roads first; names that
## would overlap one already drawn are skipped.
func _draw_street_names(rect: Rect2) -> void:
	var labels: Variant = world.get("street_labels")
	if not (labels is Array):
		return
	var list: Array = labels
	if not _labels_sorted:
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a["major"] != b["major"]:
				return a["major"]
			return float(a["len"]) > float(b["len"]))
		_labels_sorted = true
	var o := _overlay
	var used: Array[Rect2] = []
	var drawn := 0
	var fs := 11 if map_zoom < 6.0 else 13
	var seen_names := {}
	for lab: Dictionary in list:
		var sp := _to_screen(Vector3(lab["pos"].x, 0, lab["pos"].y))
		if not rect.grow(-20).has_point(sp):
			continue
		var text: String = lab["name"]
		var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		if float(lab["len"]) * _scale < w * 0.8:
			continue   # the road is too short on screen for its name
		# one label per street per screen area
		var cell := Vector2i(int(sp.x / 220.0), int(sp.y / 220.0))
		var key := "%s_%d_%d" % [text, cell.x, cell.y]
		if seen_names.has(key):
			continue
		var box := Rect2(sp - Vector2(w * 0.5 + 4, fs), Vector2(w + 8, fs * 1.6))
		var overlaps := false
		for r in used:
			if r.intersects(box):
				overlaps = true
				break
		if overlaps:
			continue
		used.append(box)
		seen_names[key] = true
		o.draw_set_transform(sp, float(lab["angle"]), Vector2.ONE)
		o.draw_string_outline(_font, Vector2(-w * 0.5, fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0, 0, 0, 0.75))
		o.draw_string(_font, Vector2(-w * 0.5, fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			Color(1, 1, 1, 0.95) if lab["major"] else Color(0.85, 0.88, 0.92, 0.9))
		drawn += 1
		if drawn >= 70:
			break
	o.draw_set_transform(Vector2.ZERO)


## A small name tag (full map).
func _draw_tag(pos: Vector2, text: String, color: Color) -> void:
	var o := _overlay
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	o.draw_rect(Rect2(pos + Vector2(-3, -11), Vector2(w + 6, 15)), Color(0, 0, 0, 0.6))
	o.draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)


## Your motor: an orange dot with a little motorbike.
func _draw_motor(pos: Vector2) -> void:
	var o := _overlay
	var ink := Color("#1d2733")
	o.draw_circle(pos, 10.5, Color(0, 0, 0, 0.55))
	o.draw_circle(pos, 9.0, MOTOR_COLOR)
	o.draw_circle(pos + Vector2(-4.2, 2.5), 2.4, ink)
	o.draw_circle(pos + Vector2(4.2, 2.5), 2.4, ink)
	o.draw_polyline(PackedVector2Array([pos + Vector2(-4.2, 2.5), pos + Vector2(-1.0, -1.5), pos + Vector2(2.5, -1.5),
		pos + Vector2(4.2, 2.5)]), ink, 1.8)
	o.draw_line(pos + Vector2(2.5, -1.5), pos + Vector2(1.6, -4.5), ink, 1.6)


## Map pin: a pink drop with a white dot, its tip on the spot.
func _draw_pin(tip: Vector2) -> void:
	var o := _overlay
	var head := tip + Vector2(0, -14)
	o.draw_colored_polygon(PackedVector2Array([tip, head + Vector2(-6, 3), head + Vector2(6, 3)]), PIN_COLOR)
	o.draw_circle(head, 8.0, Color(0, 0, 0, 0.5))
	o.draw_circle(head, 7.0, PIN_COLOR)
	o.draw_circle(head, 2.8, Color.WHITE)
