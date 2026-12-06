class_name BuildingKit
extends RefCounted
## City buildings made of simple modelled low-poly parts instead of painted pictures:
## plain painted walls, framed windows with sills, doors with a step, store shutters under
## an awning and a signboard, balconies, parapets and pitched tin roofs.
## The Bacolod mix: small houses, 2-3 storey shophouses, taller blocks downtown.
## Everything goes into three MeshBuilders per chunk, so it is safe on a background thread:
##   wall   walls, roofs, parapets (always drawn, casts shadows)
##   detail frames, sills, doors, awnings, balconies, tanks (drawn near you only)
##   glass  window glass (glows at night; vertex alpha 1 = a lit room)

const FLOOR_H := 3.2
const BAY := 3.2                      # one window per bay
const LIT_CHANCE := 0.35

const WALL_COLORS := ["#f2cf7a", "#f3a27b", "#86b5dc", "#a7d39a", "#ecb8b4", "#f4ead2",
	"#cdb8e6", "#8fd0c6", "#f9c8bc", "#e9e3a6", "#bcdcf5", "#ddd8cb"]
const TIN := ["#b5452b", "#9a3b2c", "#3f7f5f", "#3d6fa0", "#8f999e", "#b9bfc2", "#6e7f86"]
const CONCRETE := ["#a9a39a", "#9c968c", "#b3aea5"]
const TRIM := ["#f4f1ea", "#e9e4d8", "#d9d4c7", "#c7ccd1", "#ffffff"]
const GLASS := ["#2f4f5c", "#38606e", "#2a4450", "#4a6f7c"]
const DOORS := ["#6b4226", "#5a3a22", "#7a4e2d", "#3c4a57", "#8a5a34", "#2f6f5e"]
const AWNINGS := ["#e63946", "#2a9d8f", "#f4a261", "#3a86ff", "#ffbe0b", "#2b9348", "#9b5de5"]
const SHUTTER := Color("#8e979c")
const DARK := Color("#2d2a26")
const STEP := Color("#b9b4aa")

# faces of a block
const FRONT := 1
const TOP := 2
const BOTTOM := 4
const ENDS := 8
const BACK := 16


class Out:
	var wall := MeshBuilder.new()
	var detail := MeshBuilder.new()
	var glass := MeshBuilder.new()
	var full := true      # false (low graphics): plain glass, no frames or sills


## One building. `poly` is its footprint (x, z), `street` the nearest road point (or INF).
## opts (for the game's own places): "front" wall index, "style" ("house", "shop",
## "showroom", "garage"), "roof" ("hip", "flat"), "wall"/"roof_color" colors, "door_at" (m).
static func add(poly: PackedVector2Array, h: float, ci: int, tag: String, street: Vector2, out: Out,
		opts: Dictionary = {}) -> void:
	var look := RandomNumberGenerator.new()
	look.seed = hash(poly[0]) + ci
	if _area(poly) < 0.0:
		poly.reverse()
	var n := poly.size()
	var church := tag in ["church", "cathedral", "religious"]
	var floors := maxi(1, roundi(h / FLOOR_H))
	var floor_h := h / floors
	var tower := floors >= 5
	var wall_col: Color = opts.get("wall", Color("#ece3cf") if church else Color(WALL_COLORS[ci % WALL_COLORS.size()]))
	var trim := Color(TRIM[look.randi() % TRIM.size()])
	var glass := Color(GLASS[look.randi() % GLASS.size()])
	var style: String = opts.get("style", "")
	if style == "":
		var shop_chance := 0.45 if floors >= 2 else 0.15
		style = "shop" if not church and (tag in ["commercial", "retail"] or look.randf() < shop_chance) else "house"
		if tower:
			style = "showroom"   # glass lobby
	var front: int = opts.get("front", _front_wall(poly, street))
	var awning := Color(AWNINGS[look.randi() % AWNINGS.size()])
	var balcony := floors >= 2 and not tower and look.randf() < 0.35

	for i in n:
		var p0 := poly[i]
		var p1 := poly[(i + 1) % n]
		var d := p1 - p0
		var length := d.length()
		if length < 0.05:
			continue
		var u := d / length
		var nrm := Vector2(u.y, -u.x)   # outward (footprint is counter-clockwise in x/z)
		out.wall.add_wall(p0, p1, 0.0, h, Vector3(nrm.x, 0, nrm.y), wall_col, 0.0, 0.0, 0.0)
		var mid := (p0 + p1) * 0.5
		var faces_street := i == front or (street.x < INF and mid.distance_to(street) < 30.0 \
			and nrm.dot((street - mid).normalized()) > 0.6)
		var nice := faces_street and out.full
		var w := Wall.new(p0, u, nrm, length)
		if length < 1.6:
			continue
		var bays := maxi(1, floori(length / BAY))
		var bay_w := length / bays
		for f in floors:
			var y0 := f * floor_h
			if tower and f > 0:
				_ribbon(out, w, y0, floor_h, glass, trim, nice, look)
				continue
			for k in bays:
				var s := (k + 0.5) * bay_w
				if f == 0 and i == front:
					_ground_front(out, w, k, bays, bay_w, floor_h, style, wall_col, trim, glass, awning, opts, look)
				elif balcony and i == front and f > 0 and k == bays / 2 and nice:
					_balcony(out, w, s, bay_w, y0, trim, glass, look)
				else:
					var tall := 2.3 if church else 1.25
					_window(out, w, s, minf(1.3 if not church else 0.95, bay_w * 0.55), y0 + (0.95 if f == 0 else 1.0),
						tall, glass, trim, nice, look)
		if i == front and style in ["shop", "store"] and floors >= 1:
			_store_sign(out, w, floor_h, awning, trim, nice)

	var roof: String = opts.get("roof", "")
	if roof == "":
		roof = "hip" if floors <= 2 and n == 4 and _is_boxy(poly) and absf(_area(poly)) < 260.0 \
			and look.randf() < (0.85 if floors == 1 else 0.4) else "flat"
	if roof == "hip" and _hip_roof(out, poly, h, Color(opts.get("roof_color", TIN[look.randi() % TIN.size()])), wall_col,
			look.randf() < 0.3):
		return
	_flat_roof(out, poly, h, wall_col, trim, look)
	if floors >= 2 and not tower and look.randf() < 0.3 and out.full:
		var c := _centroid(poly)
		_box(out.detail, Vector3(c.x, h + 0.75, c.y), Vector3(1.2, 1.5, 1.2), Color("#3a7fc1"))   # water tank


# --- Wall parts --------------------------------------------------------------------

## A wall: starts at `p0`, runs along `u`; `n` points out. Positions on it are
## (s along, y up, d out).
class Wall:
	var p0: Vector2
	var u: Vector2
	var n: Vector2
	var length: float

	func _init(start: Vector2, along: Vector2, out: Vector2, size: float) -> void:
		p0 = start
		u = along
		n = out
		length = size

	func at(s: float, y: float, d: float) -> Vector3:
		var q := p0 + u * s + n * d
		return Vector3(q.x, y, q.y)


static func _window(out: Out, w: Wall, s: float, width: float, y: float, tall: float, glass: Color, trim: Color,
		nice: bool, look: RandomNumberGenerator) -> void:
	var lit := look.randf() < LIT_CHANCE
	var a := s - width * 0.5
	var b := s + width * 0.5
	if not nice:
		_pane(out.glass, w, a, b, y, y + tall, 0.05, glass, lit)
		return
	_block(out.detail, w, a - 0.09, b + 0.09, y - 0.09, y + tall + 0.09, 0.0, 0.07, trim, FRONT | TOP | BOTTOM | ENDS)
	_pane(out.glass, w, a, b, y, y + tall, 0.075, glass, lit)
	_block(out.detail, w, a - 0.16, b + 0.16, y - 0.2, y - 0.09, 0.0, 0.16, trim, FRONT | TOP | ENDS)   # sill
	if width > 1.0:   # the middle bar of a two-part window
		_block(out.detail, w, s - 0.03, s + 0.03, y, y + tall, 0.07, 0.085, trim, FRONT)


## Towers: one band of glass per floor, with a concrete edge between the floors.
static func _ribbon(out: Out, w: Wall, y0: float, floor_h: float, glass: Color, trim: Color, nice: bool,
		look: RandomNumberGenerator) -> void:
	if w.length < 2.0:
		return
	_pane(out.glass, w, 0.35, w.length - 0.35, y0 + 0.85, y0 + floor_h - 0.35, 0.04, glass, look.randf() < LIT_CHANCE)
	if nice:
		_block(out.detail, w, 0.0, w.length, y0 - 0.12, y0 + 0.14, 0.0, 0.14, trim, FRONT | TOP | BOTTOM)
		var posts := floori(w.length / 1.8)
		for k in range(1, posts):
			var s := w.length * k / posts
			_block(out.detail, w, s - 0.04, s + 0.04, y0 + 0.85, y0 + floor_h - 0.35, 0.04, 0.09, trim, FRONT)


## The ground floor of the front wall: the door, and windows / shutters / shop glass.
static func _ground_front(out: Out, w: Wall, k: int, bays: int, bay_w: float, floor_h: float, style: String,
		wall_col: Color, trim: Color, glass: Color, awning: Color, opts: Dictionary, look: RandomNumberGenerator) -> void:
	var s0 := k * bay_w
	var s1 := s0 + bay_w
	var s := (s0 + s1) * 0.5
	var door_at: float = opts.get("door_at", -1.0)
	var door_here := (door_at >= s0 and door_at < s1) if door_at >= 0.0 else k == bays / 2
	if door_here and door_at >= 0.0:
		s = door_at
	match style:
		"shop":
			# roll-up shutters, one of them open into a dark store
			var open := door_here or look.randf() < 0.3
			_block(out.detail, w, s0 + 0.15, s1 - 0.15, 0.0, 2.75, 0.0, 0.05, DARK if open else SHUTTER, FRONT | ENDS | TOP)
			if not open:
				for y: float in [0.7, 1.4, 2.1]:   # the ridges of the shutter
					_block(out.detail, w, s0 + 0.15, s1 - 0.15, y, y + 0.05, 0.05, 0.08, SHUTTER.darkened(0.15), FRONT | TOP)
			else:
				_block(out.detail, w, s0 + 0.35, s1 - 0.35, 0.0, 0.9, 0.0, 0.6, Color("#7a5a3c"), FRONT | TOP | ENDS)   # counter
			_block(out.detail, w, s0 + 0.15, s1 - 0.15, 0.0, 0.12, 0.0, 0.5, STEP, FRONT | TOP | ENDS)
		"store":
			# a walk-in shop: a glass door in the middle, shop windows full of goods beside it
			if door_here:
				_door(out, w, s, 1.1, 2.3, Color("#3f6f7c"), trim)
			else:
				_block(out.detail, w, s0 + 0.3, s1 - 0.3, 0.45, 2.55, 0.0, 0.06, trim, FRONT | TOP | BOTTOM | ENDS)
				_pane(out.glass, w, s0 + 0.4, s1 - 0.4, 0.55, 2.45, 0.065, Color("#4f7f8f"), true)
				_block(out.detail, w, s0 + 0.3, s1 - 0.3, 0.0, 0.45, 0.0, 0.12, wall_col.darkened(0.25), FRONT | TOP | ENDS)
		"showroom", "garage":
			var garage := style == "garage"
			if door_here:
				_door(out, w, s, 1.6 if not garage else 2.6, 2.4, Color("#2f3a46") if not garage else DARK, trim)
			elif garage:
				_block(out.detail, w, s0 + 0.15, s1 - 0.15, 0.0, 2.75, 0.0, 0.05, DARK, FRONT | ENDS | TOP)
			else:
				_block(out.detail, w, s0 + 0.08, s1 - 0.08, 0.0, 2.8, 0.0, 0.06, trim, FRONT | TOP | ENDS)
				_pane(out.glass, w, s0 + 0.16, s1 - 0.16, 0.1, 2.7, 0.065, Color("#4f7f8f"), true)
		_:
			if door_here:
				_door(out, w, s, 0.95, 2.1, Color(DOORS[look.randi() % DOORS.size()]), trim)
				if look.randf() < 0.4 and out.full:   # a little tin roof over the door
					_slope(out.detail, w, s - 0.9, s + 0.9, 2.55, 2.35, 0.0, 0.9, Color(TIN[look.randi() % TIN.size()]))
			else:
				_window(out, w, s, minf(1.3, bay_w * 0.55), 0.95, 1.25, glass, trim, out.full, look)


static func _door(out: Out, w: Wall, s: float, width: float, tall: float, color: Color, trim: Color) -> void:
	var a := s - width * 0.5
	var b := s + width * 0.5
	_block(out.detail, w, a - 0.12, b + 0.12, 0.0, tall + 0.12, 0.0, 0.06, trim, FRONT | TOP | ENDS)    # frame
	_block(out.detail, w, a, b, 0.0, tall, 0.06, 0.08, color, FRONT)                                    # the door
	_block(out.detail, w, b - 0.2, b - 0.12, tall * 0.47, tall * 0.5, 0.08, 0.12, Color("#d8b13c"), FRONT | TOP)   # handle
	_block(out.detail, w, a - 0.35, b + 0.35, 0.0, 0.16, 0.0, 0.55, STEP, FRONT | TOP | ENDS)           # step


static func _store_sign(out: Out, w: Wall, floor_h: float, awning: Color, trim: Color, nice: bool) -> void:
	if w.length < 2.0:
		return
	_slope(out.detail, w, 0.0, w.length, 2.95, 2.6, 0.0, 1.35, awning)
	if nice:
		_block(out.detail, w, 0.1, w.length - 0.1, 2.95, minf(3.6, floor_h + 0.35), 0.0, 0.12, awning.lightened(0.2), FRONT | TOP | ENDS)
		_block(out.detail, w, 0.4, w.length - 0.4, 3.05, minf(3.5, floor_h + 0.25), 0.12, 0.14, trim, FRONT)


static func _balcony(out: Out, w: Wall, s: float, bay_w: float, y0: float, trim: Color, glass: Color,
		look: RandomNumberGenerator) -> void:
	var a := s - bay_w * 0.45
	var b := s + bay_w * 0.45
	_block(out.detail, w, a, b, y0 - 0.06, y0 + 0.12, 0.0, 1.0, trim, FRONT | TOP | BOTTOM | ENDS)          # floor
	_block(out.detail, w, a, b, y0 + 0.12, y0 + 1.0, 0.94, 1.0, trim.darkened(0.1), FRONT | TOP | ENDS | BACK)   # railing
	_block(out.detail, w, s - 0.5, s + 0.5, y0 + 0.12, y0 + 2.3, 0.0, 0.06, trim, FRONT | TOP | ENDS)
	_pane(out.glass, w, s - 0.42, s + 0.42, y0 + 0.12, y0 + 2.22, 0.065, glass, look.randf() < LIT_CHANCE)


# --- Roofs -------------------------------------------------------------------------

## Flat concrete roof with a low wall around it and a capped edge.
static func _flat_roof(out: Out, poly: PackedVector2Array, h: float, wall_col: Color, trim: Color,
		look: RandomNumberGenerator) -> void:
	var top := Color(CONCRETE[look.randi() % CONCRETE.size()])
	var tris := Geometry2D.triangulate_polygon(poly)
	for i in range(0, tris.size(), 3):
		out.wall.add_flat_tri(poly[tris[i]], poly[tris[i + 1]], poly[tris[i + 2]], h + 0.02, top, 0.0)
	var n := poly.size()
	for i in n:
		var d := poly[(i + 1) % n] - poly[i]
		var length := d.length()
		if length < 0.05:
			continue
		var u := d / length
		var w := Wall.new(poly[i], u, Vector2(u.y, -u.x), length)
		_block(out.wall, w, 0.0, length, h, h + 0.55, -0.18, 0.0, wall_col, FRONT | BACK)
		_block(out.wall, w, -0.04, length + 0.04, h + 0.55, h + 0.66, -0.22, 0.05, trim, FRONT | TOP | BOTTOM | ENDS)


## A pitched tin roof (hip, or gable with painted ends) over a 4-cornered footprint,
## hanging a little past the walls.
static func _hip_roof(out: Out, poly: PackedVector2Array, h: float, tin: Color, wall_col: Color, gable: bool) -> bool:
	var grown := Geometry2D.offset_polygon(poly, 0.45, Geometry2D.JOIN_MITER)
	if grown.size() != 1 or (grown[0] as PackedVector2Array).size() != 4:
		return false
	var q: PackedVector2Array = grown[0]
	if _area(q) < 0.0:
		q.reverse()
	# long sides q0-q1 and q2-q3
	if q[0].distance_to(q[1]) < q[1].distance_to(q[2]):
		q = PackedVector2Array([q[1], q[2], q[3], q[0]])
	var m1 := (q[1] + q[2]) * 0.5
	var m3 := (q[3] + q[0]) * 0.5
	var short := (q[1].distance_to(q[2]) + q[3].distance_to(q[0])) * 0.5
	var along := (m1 - m3).normalized()
	var inset := 0.0 if gable else minf(short * 0.5, m1.distance_to(m3) * 0.5)
	var rise := clampf(short * 0.26, 0.9, 2.2)
	var y := h - 0.05
	var c := [Vector3(q[0].x, y, q[0].y), Vector3(q[1].x, y, q[1].y), Vector3(q[2].x, y, q[2].y), Vector3(q[3].x, y, q[3].y)]
	var r1 := m1 - along * inset
	var r3 := m3 + along * inset
	var top1 := Vector3(r1.x, y + rise, r1.y)
	var top3 := Vector3(r3.x, y + rise, r3.y)
	_quad_up(out.wall, c[0], c[1], top1, top3, tin)
	_quad_up(out.wall, c[2], c[3], top3, top1, tin.darkened(0.06))
	var ends := wall_col if gable else tin.lightened(0.04)
	_tri_out(out.wall, c[1], c[2], top1, ends, _centroid(poly))
	_tri_out(out.wall, c[3], c[0], top3, ends, _centroid(poly))
	# underside of the overhang
	_quad(out.wall, c[0], c[1], c[2], c[3], Vector3.DOWN, tin.darkened(0.35))
	return true


# --- Low-level shapes --------------------------------------------------------------

## A box against a wall: s0..s1 along it, y0..y1 up, d0..d1 out of it.
static func _block(mb: MeshBuilder, w: Wall, s0: float, s1: float, y0: float, y1: float, d0: float, d1: float,
		color: Color, faces: int) -> void:
	var n3 := Vector3(w.n.x, 0, w.n.y)
	var u3 := Vector3(w.u.x, 0, w.u.y)
	if faces & FRONT:
		_quad(mb, w.at(s0, y0, d1), w.at(s1, y0, d1), w.at(s1, y1, d1), w.at(s0, y1, d1), n3, color)
	if faces & BACK:
		_quad(mb, w.at(s0, y0, d0), w.at(s1, y0, d0), w.at(s1, y1, d0), w.at(s0, y1, d0), -n3, color)
	if faces & TOP:
		_quad(mb, w.at(s0, y1, d0), w.at(s1, y1, d0), w.at(s1, y1, d1), w.at(s0, y1, d1), Vector3.UP, color.lightened(0.05))
	if faces & BOTTOM:
		_quad(mb, w.at(s0, y0, d0), w.at(s1, y0, d0), w.at(s1, y0, d1), w.at(s0, y0, d1), Vector3.DOWN, color.darkened(0.1))
	if faces & ENDS:
		_quad(mb, w.at(s0, y0, d0), w.at(s0, y0, d1), w.at(s0, y1, d1), w.at(s0, y1, d0), -u3, color)
		_quad(mb, w.at(s1, y0, d0), w.at(s1, y0, d1), w.at(s1, y1, d1), w.at(s1, y1, d0), u3, color)


## A flat pane on a wall (glass). Alpha 1 = lit at night.
static func _pane(mb: MeshBuilder, w: Wall, s0: float, s1: float, y0: float, y1: float, d: float, color: Color, lit: bool) -> void:
	color.a = 1.0 if lit else 0.0
	_quad(mb, w.at(s0, y0, d), w.at(s1, y0, d), w.at(s1, y1, d), w.at(s0, y1, d), Vector3(w.n.x, 0, w.n.y), color)


## A sloping sheet (awning) from the wall at height y_wall out to height y_out at depth.
static func _slope(mb: MeshBuilder, w: Wall, s0: float, s1: float, y_wall: float, y_out: float, d0: float, d1: float,
		color: Color) -> void:
	var a := w.at(s0, y_wall, d0)
	var b := w.at(s1, y_wall, d0)
	var c := w.at(s1, y_out, d1)
	var e := w.at(s0, y_out, d1)
	var up := (b - a).cross(e - a).normalized()
	if up.y < 0.0:
		up = -up
	_quad(mb, a, b, c, e, up, color)
	_quad(mb, a, b, c, e, -up, color.darkened(0.3))
	_block(mb, w, s0, s1, y_out - 0.18, y_out, d1, d1 + 0.03, color.darkened(0.1), FRONT | ENDS)   # front edge


static func _box(mb: MeshBuilder, center: Vector3, size: Vector3, color: Color) -> void:
	var w := Wall.new(Vector2(center.x - size.x * 0.5, center.z + size.z * 0.5), Vector2.RIGHT, Vector2.DOWN, size.x)
	_block(mb, w, 0.0, size.x, center.y - size.y * 0.5, center.y + size.y * 0.5, -size.z, 0.0, color,
		FRONT | BACK | TOP | ENDS)


static func _quad(mb: MeshBuilder, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3, color: Color) -> void:
	if (b - a).cross(c - a).dot(normal) > 0.0:   # Godot: clockwise seen from the front
		var t := b
		b = d
		d = t
	for p: Vector3 in [a, b, c, a, c, d]:
		mb.add_vertex(p, normal, color, Vector2.ZERO)


static func _quad_up(mb: MeshBuilder, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	var normal := (b - a).cross(d - a).normalized()
	if normal.y < 0.0:
		normal = -normal
	_quad(mb, a, b, c, d, normal, color)


## A triangle facing away from the building's middle.
static func _tri_out(mb: MeshBuilder, a: Vector3, b: Vector3, c: Vector3, color: Color, middle: Vector2) -> void:
	var normal := (b - a).cross(c - a).normalized()
	var center := (a + b + c) / 3.0
	if normal.dot(Vector3(center.x - middle.x, 0, center.z - middle.y)) < 0.0:
		normal = -normal
	if (b - a).cross(c - a).dot(normal) > 0.0:
		var t := b
		b = c
		c = t
	for p: Vector3 in [a, b, c]:
		mb.add_vertex(p, normal, color, Vector2.ZERO)


# --- Footprint helpers -------------------------------------------------------------

static func _area(poly: PackedVector2Array) -> float:
	var s := 0.0
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		s += a.x * b.y - b.x * a.y
	return s * 0.5


static func _centroid(poly: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	return c / poly.size()


## Corners close to square (so a pitched roof fits).
static func _is_boxy(poly: PackedVector2Array) -> bool:
	for i in 4:
		var a := (poly[(i + 1) % 4] - poly[i]).normalized()
		var b := (poly[(i + 2) % 4] - poly[(i + 1) % 4]).normalized()
		if absf(a.dot(b)) > 0.35:
			return false
	return true


## The wall that looks at the street (the longest one when there is no street nearby).
static func _front_wall(poly: PackedVector2Array, street: Vector2) -> int:
	var best := 0
	var best_score := -INF
	var n := poly.size()
	if _area(poly) < 0.0:
		poly.reverse()
	for i in n:
		var d := poly[(i + 1) % n] - poly[i]
		var length := d.length()
		if length < 0.05:
			continue
		var score := length * 0.02
		if street.x < INF:
			var mid := poly[i] + d * 0.5
			var nrm := Vector2(d.y, -d.x) / length
			score += nrm.dot((street - mid).normalized()) - (0.0 if length > 2.5 else 2.0)
		if score > best_score:
			best_score = score
			best = i
	return best


## Road pieces of a chunk in a coarse grid, to find the street next to a building fast.
static func street_index(roads: Array) -> Dictionary:
	var grid := {}
	for r: Dictionary in roads:
		var pts: Array = r["pts"]
		for i in pts.size() - 1:
			var a := Vector2(float(pts[i][0]), float(pts[i][1]))
			var b := Vector2(float(pts[i + 1][0]), float(pts[i + 1][1]))
			var box := Rect2(a, Vector2.ZERO).expand(b)
			for x in range(floori(box.position.x / 30.0), floori(box.end.x / 30.0) + 1):
				for z in range(floori(box.position.y / 30.0), floori(box.end.y / 30.0) + 1):
					var cell := Vector2i(x, z)
					if not grid.has(cell):
						grid[cell] = []
					(grid[cell] as Array).append([a, b])
	return grid


static func nearest_street(grid: Dictionary, p: Vector2) -> Vector2:
	var best := Vector2(INF, INF)
	var best_d := 45.0 * 45.0
	var cx := floori(p.x / 30.0)
	var cz := floori(p.y / 30.0)
	for x in range(cx - 1, cx + 2):
		for z in range(cz - 1, cz + 2):
			for seg: Array in grid.get(Vector2i(x, z), []):
				var q := Geometry2D.get_closest_point_to_segment(p, seg[0], seg[1])
				var dd := p.distance_squared_to(q)
				if dd < best_d:
					best_d = dd
					best = q
	return best
