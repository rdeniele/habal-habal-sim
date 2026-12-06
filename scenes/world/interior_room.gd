class_name InteriorRoom
extends Node3D
## One small room you walk into through a door in the city (see Interiors).
## Every room is the same simple shell (floor, four walls, ceiling, a lamp, the door you came in
## by) filled with low-poly things for its kind. Local layout: the door is in the +Z wall,
## you start just inside it looking at the room (-Z).
##
## To add a new kind of room: add a `match` case in make() that sets the size and colors,
## fills the room and adds its spots.

var kind := ""
var size := Vector2(8, 7)            # width (x), depth (z)
var spawn := Vector3.ZERO            # where you stand after coming in
var exit_point := Vector3.ZERO       # stand here and press E to go back out
## Things you can use inside: {"pos": Vector3 (local), "prompt": String, "action": String}
var spots: Array[Dictionary] = []
## House only: the furniture you can move in edit mode (one node per piece, meta "id" and "r"),
## and floor areas that must stay free (the doorway, the key rack).
var furniture_root: Node3D
var keep_clear: Array[Rect2] = []
var ceiling: Node3D

const HEIGHT := 3.0
const DOOR_W := 1.3
const SPOT_RADIUS := 1.4
## The bikes on show in the Motor Shop (ids from config/motors.gd).
const SHOWROOM := ["bayani_100", "lakbay_pitik", "lakbay_liksi", "bughaw_sigla", "bughaw_alon"]
const EXIT_RADIUS := 1.1


static func make(room_kind: String) -> InteriorRoom:
	var r := InteriorRoom.new()
	r.kind = room_kind
	r.name = "Room_" + room_kind
	match room_kind:
		"house":
			r._shell(Vector2(8, 7), Color("#f6e7cf"), Color("#b07d4f"), Color("#ffd6a5"))
			r._house()
		"sari_sari":
			r._shell(Vector2(6, 5), Color("#f3d9a4"), Color("#9c968c"), Color("#e63946"))
			r._sari_sari()
		"karinderya":
			r._shell(Vector2(8, 6), Color("#fff1d6"), Color("#d8cbb5"), Color("#2a9d8f"))
			r._karinderya()
		"motor_shop":
			r._shell(Vector2(12, 10), Color("#eef1f4"), Color("#cfd6dc"), Color("#3d8bd9"))
			r._motor_shop()
	var skip: Array = []
	for n in r.get_children():
		if n.name.begins_with("Keep"):
			skip.append(n)
	MeshMerger.merge(r, skip)   # performance: one mesh for the whole room
	return r


## The spot you're standing at (or {}), `local` = your position in this room's space.
func spot_at(local: Vector3) -> Dictionary:
	for s in spots:
		var p: Vector3 = s["pos"]
		if Vector2(p.x - local.x, p.z - local.z).length() < SPOT_RADIUS:
			return s
	return {}


func at_exit(local: Vector3) -> bool:
	return Vector2(exit_point.x - local.x, exit_point.z - local.z).length() < EXIT_RADIUS


# --- The shell -----------------------------------------------------------------------

func _shell(room: Vector2, wall: Color, floor_color: Color, accent: Color) -> void:
	size = room
	var hw := room.x * 0.5
	var hd := room.y * 0.5
	spawn = Vector3(0, 0.15, hd - 1.3)
	exit_point = Vector3(0, 0, hd - 0.5)
	_solid(Vector3(room.x + 0.4, 0.2, room.y + 0.4), floor_color, Vector3(0, -0.1, 0))
	ceiling = Node3D.new()
	ceiling.name = "KeepCeiling"   # its own node: edit mode hides it to look down into the room
	add_child(ceiling)
	LowPoly.box(ceiling, Vector3(room.x + 0.4, 0.12, room.y + 0.4), wall.lightened(0.35), Vector3(0, HEIGHT + 0.06, 0))
	LowPoly.box(ceiling, Vector3(0.9, 0.06, 0.9), Color("#fff6dc"), Vector3(0, HEIGHT - 0.03, 0))
	MeshMerger.merge(ceiling)
	var roof_body := StaticBody3D.new()
	var roof_shape := CollisionShape3D.new()
	var roof_box := BoxShape3D.new()
	roof_box.size = Vector3(room.x + 0.4, 0.12, room.y + 0.4)
	roof_shape.shape = roof_box
	roof_shape.position = Vector3(0, HEIGHT + 0.06, 0)
	roof_body.add_child(roof_shape)
	add_child(roof_body)
	_solid(Vector3(room.x, HEIGHT, 0.2), wall, Vector3(0, HEIGHT * 0.5, -hd - 0.1))                       # back
	for sx: float in [-1.0, 1.0]:
		_solid(Vector3(0.2, HEIGHT, room.y), wall, Vector3(sx * (hw + 0.1), HEIGHT * 0.5, 0))           # sides
		var seg := hw - DOOR_W * 0.5
		_solid(Vector3(seg, HEIGHT, 0.2), wall, Vector3(sx * (DOOR_W * 0.5 + seg * 0.5), HEIGHT * 0.5, hd + 0.1))
	_solid(Vector3(DOOR_W, HEIGHT - 2.3, 0.2), wall, Vector3(0, 2.3 + (HEIGHT - 2.3) * 0.5, hd + 0.1))       # over the door
	# the door you came in by: frame, a closed door, a mat in front of it
	LowPoly.box(self, Vector3(DOOR_W + 0.24, 2.42, 0.08), Color("#f4f1ea"), Vector3(0, 1.21, hd - 0.02))
	_solid(Vector3(DOOR_W - 0.1, 2.25, 0.08), Color("#6b4226"), Vector3(0, 1.13, hd + 0.04))
	LowPoly.box(self, Vector3(0.08, 0.08, 0.12), Color("#d8b13c"), Vector3(0.45, 1.05, hd - 0.04))
	LowPoly.box(self, Vector3(1.2, 0.02, 0.7), accent, Vector3(0, 0.01, hd - 0.55))
	var sign := LowPoly.label(self, "GAWAS", Vector3(0, 2.55, hd - 0.08), 0.22)
	sign.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	sign.modulate = Color("#25323a")
	sign.name = "KeepSign"
	# a stripe of the shop's color, skirting along the walls, and a ceiling lamp
	LowPoly.box(self, Vector3(room.x, 0.12, 0.04), accent, Vector3(0, 0.06, -hd + 0.02))
	var lamp := OmniLight3D.new()
	lamp.name = "KeepLamp"
	lamp.position = Vector3(0, HEIGHT - 0.4, 0)
	lamp.omni_range = maxf(room.x, room.y) * 1.1
	lamp.light_energy = 1.3
	lamp.light_color = Color("#ffe9c7")
	lamp.shadow_enabled = false
	add_child(lamp)


# --- The rooms -----------------------------------------------------------------------

func _house() -> void:
	var hw := size.x * 0.5
	var hd := size.y * 0.5
	_window(Vector3(1.6, 0, -hd), 0.0)
	keep_clear = [Rect2(-1.0, hd - 1.7, 2.0, 1.7), Rect2(hw - 1.5, 1.2, 1.5, 1.2)]
	furniture_root = Node3D.new()
	furniture_root.name = "KeepFurniture"   # not merged: edit mode moves the pieces
	add_child(furniture_root)
	set_layout(GameState.house_layout)
	# the key rack by the door: pick which of your bikes to ride (your garage)
	LowPoly.box(self, Vector3(0.05, 0.5, 0.8), Color("#7a4e2d"), Vector3(hw - 0.03, 1.5, 1.8))
	for k in 3:
		LowPoly.box(self, Vector3(0.06, 0.16, 0.06), Color("#d8b13c"), Vector3(hw - 0.08, 1.45, 1.55 + k * 0.25))
	spots.append({"pos": Vector3(hw - 0.9, 0, 1.8), "prompt": "[E]  Garahe  (Pick your bike)", "action": "garage"})


func _sari_sari() -> void:
	var hd := size.y * 0.5
	# the counter with a grille above it: you buy through the window, like a real tindahan
	_solid(Vector3(4.6, 1.0, 0.6), Color("#8a5a34"), Vector3(0, 0.5, -0.4))
	LowPoly.box(self, Vector3(4.7, 0.06, 0.7), Color("#c9a06a"), Vector3(0, 1.03, -0.4))
	for i in 12:
		LowPoly.box(self, Vector3(0.04, 1.9, 0.04), Color("#3d4a52"), Vector3(-2.2 + i * 0.4, 2.0, -0.62))
	LowPoly.box(self, Vector3(4.6, 0.06, 0.06), Color("#3d4a52"), Vector3(0, 2.95, -0.62))
	# snacks hanging in strips over the counter
	var snacks: Array = [Color("#e63946"), Color("#ffbe0b"), Color("#3a86ff"), Color("#2b9348"), Color("#f4a261")]
	for i in 7:
		var strip: Color = snacks[i % snacks.size()]
		for k in 4:
			LowPoly.box(self, Vector3(0.2, 0.18, 0.03), strip.darkened(k * 0.06), Vector3(-1.8 + i * 0.6, 2.55 - k * 0.2, -0.25))
	_shelves(Vector3(0, 0, -hd + 0.3), 4.8, snacks)
	# the jars on the counter (candies)
	for x: float in [-1.6, -1.1, 1.2]:
		LowPoly.cylinder(self, 0.13, 0.32, Color("#cfe8ef"), Vector3(x, 1.22, -0.45), 8)
		LowPoly.cylinder(self, 0.14, 0.05, Color("#e63946"), Vector3(x, 1.4, -0.45), 8)
	LowPoly.box(self, Vector3(0.5, 0.45, 0.5), Color("#2f6f9e"), Vector3(size.x * 0.5 - 0.5, 0.23, 1.0))   # an ice box
	spots.append({"pos": Vector3(0, 0, 0.25), "prompt": "[E]  Bakal  (Buy)", "action": "buy:Sari-sari store"})


func _karinderya() -> void:
	var hw := size.x * 0.5
	var hd := size.y * 0.5
	# the display counter with the pots of food (ulam)
	_solid(Vector3(5.0, 0.95, 0.8), Color("#e9e4d8"), Vector3(-0.6, 0.48, -hd + 1.0))
	LowPoly.box(self, Vector3(5.0, 0.04, 0.8), Color("#bcdcf5"), Vector3(-0.6, 1.36, -hd + 1.0))       # glass top
	for k in 4:
		LowPoly.box(self, Vector3(0.04, 0.4, 0.04), Color("#c7ccd1"), Vector3(-3.0 + k * 1.6, 1.16, -hd + 1.38))
	var food: Array = [Color("#8a4a22"), Color("#d9a050"), Color("#4f9d4a"), Color("#c0392b"), Color("#e9c46a")]
	for i in 5:
		var x := -2.6 + i * 1.0
		LowPoly.cylinder(self, 0.3, 0.3, Color("#b9bfc2"), Vector3(x, 1.1, -hd + 0.95), 10)
		LowPoly.cylinder(self, 0.26, 0.04, food[i], Vector3(x, 1.26, -hd + 0.95), 10)
	LowPoly.cylinder(self, 0.38, 0.5, Color("#8f999e"), Vector3(hw - 1.0, 1.2, -hd + 0.7), 10)   # the rice pot
	# two tables with benches
	for tx: float in [-1.8, 1.8]:
		_solid(Vector3(1.6, 0.06, 0.9), Color("#d1495b"), Vector3(tx, 0.76, 0.8))
		LowPoly.box(self, Vector3(0.1, 0.72, 0.1), Color("#5a3a22"), Vector3(tx, 0.36, 0.8))
		for sz: float in [-1.0, 1.0]:
			_solid(Vector3(1.6, 0.08, 0.32), Color("#8a5a34"), Vector3(tx, 0.45, 0.8 + sz * 0.7))
			LowPoly.box(self, Vector3(0.08, 0.41, 0.08), Color("#5a3a22"), Vector3(tx, 0.2, 0.8 + sz * 0.7))
	_window(Vector3(hw, 0, -0.2), -PI * 0.5)
	spots.append({"pos": Vector3(-0.6, 0, -hd + 2.0), "prompt": "[E]  Kaon  (Eat)", "action": "buy:Karinderya"})


func _motor_shop() -> void:
	var hw := size.x * 0.5
	var hd := size.y * 0.5
	LowPoly.box(self, Vector3(size.x, 0.5, 0.04), Color("#3d8bd9"), Vector3(0, 2.3, -hd + 0.02))   # brand stripe
	LowPoly.box(self, Vector3(size.x, 0.12, 0.04), Color("#ffd166"), Vector3(0, 2.0, -hd + 0.02))
	# the cashier's counter
	_solid(Vector3(2.6, 1.05, 0.8), Color("#2b2d31"), Vector3(hw - 2.0, 0.53, -hd + 1.4))
	LowPoly.box(self, Vector3(2.7, 0.06, 0.9), Color("#ffd166"), Vector3(hw - 2.0, 1.08, -hd + 1.4))
	spots.append({"pos": Vector3(hw - 2.0, 0, -hd + 2.6), "prompt": "[E]  Tindahan sang motor  (Motor shop)",
		"action": "motor_shop"})
	# the bikes on show, each on a low platform with its price; E in front of one to look at it
	var bikes := Node3D.new()
	bikes.name = "KeepBikes"
	add_child(bikes)
	var spots_at: Array = [Vector3(-4.2, 0, -3.0), Vector3(-0.8, 0, -3.0), Vector3(-4.2, 0, 0.8),
		Vector3(-0.8, 0, 0.8), Vector3(2.8, 0, 0.8)]
	for i in SHOWROOM.size():
		var m: Dictionary = Motors.get_motor(SHOWROOM[i])
		var at: Vector3 = spots_at[i]
		_solid(Vector3(2.6, 0.12, 1.4), Color("#d9dee3"), at + Vector3(0, 0.06, 0))
		var bike := ItemArt.build("motor:%s:%s" % [m["id"], (m.get("colors", ["#d62828"]) as Array)[0]])
		bike.position = at + Vector3(0, 0.12, 0)
		bike.rotation.y = PI * 0.5 + 0.35
		bikes.add_child(bike)
		var tag := LowPoly.label(bikes, "%s\n%s" % [m["name"], Economy.format_peso(int(m["price"]))], at + Vector3(0, 1.75, 0), 0.22)
		tag.modulate = Color("#25323a")
		tag.outline_modulate = Color(1, 1, 1, 0.9)
		spots.append({"pos": at + Vector3(0, 0, 1.15), "prompt": "[E]  Tan-awa  (%s)" % m["name"], "action": "bike:" + str(m["id"])})


# --- House furniture (edit mode) ----------------------------------------------------------

## Rebuild the furniture from a layout [{"id", "x", "z", "r"}] and move the bed spot to the bed.
func set_layout(layout: Array) -> void:
	for c in furniture_root.get_children():
		furniture_root.remove_child(c)
		c.queue_free()
	for p: Dictionary in layout:
		add_piece(str(p["id"]), Vector3(float(p["x"]), 0, float(p["z"])), int(p.get("r", 0)))
	refresh_spots()


## One piece of furniture, standing at `at`, turned `r` quarter turns.
func add_piece(id: String, at: Vector3, r: int) -> Node3D:
	var piece := _furniture(id, at, r * PI * 0.5, furniture_root)
	piece.set_meta("id", id)
	piece.set_meta("r", posmod(r, 4))
	MeshMerger.merge(piece, [piece.get_child(piece.get_child_count() - 1)])
	return piece


## The layout as saved data.
func get_layout() -> Array:
	var out: Array = []
	for piece: Node3D in furniture_root.get_children():
		if piece.is_queued_for_deletion():
			continue
		out.append({"id": str(piece.get_meta("id")), "x": snappedf(piece.position.x, 0.01),
			"z": snappedf(piece.position.z, 0.01), "r": int(piece.get_meta("r"))})
	return out


## The floor a piece covers, in room space.
static func piece_rect(piece: Node3D) -> Rect2:
	var fp := Homes.footprint(str(piece.get_meta("id")), int(piece.get_meta("r")))
	return Rect2(Vector2(piece.position.x, piece.position.z) - fp * 0.5, fp)


## The bed's spot follows the bed (no bed, no sleeping).
func refresh_spots() -> void:
	spots = spots.filter(func(s: Dictionary) -> bool: return s["action"] != "sleep")
	for piece: Node3D in furniture_root.get_children():
		if str(piece.get_meta("id", "")) == "bed" and not piece.is_queued_for_deletion():
			# beside the bed, on its open side (the bed's head is at its local -Z)
			var beside := piece.transform * Vector3(1.0, 0, 0.3)
			var hw := size.x * 0.5 - 0.4
			var hd := size.y * 0.5 - 0.4
			beside = Vector3(clampf(beside.x, -hw, hw), 0, clampf(beside.z, -hd, hd))
			spots.push_front({"pos": beside, "prompt": "[E]  Matulog  (End the day)", "action": "sleep"})
			return


# --- Parts ---------------------------------------------------------------------------

func _furniture(id: String, at: Vector3, yaw: float, parent: Node3D = null) -> Node3D:
	var piece := HomeLot.make_furniture(id)
	piece.position = at
	piece.rotation.y = yaw
	(parent if parent != null else self).add_child(piece)
	var box := AABB()
	var first := true
	for mi: MeshInstance3D in piece.find_children("*", "MeshInstance3D", true, false):
		var b := mi.transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	if not first:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = box.size
		cs.shape = shape
		cs.position = box.get_center()
		body.add_child(cs)
		piece.add_child(body)
	return piece


## Shelves along a wall, full of colorful goods.
func _shelves(at: Vector3, width: float, colors: Array) -> void:
	_solid(Vector3(width, 2.2, 0.4), Color("#7a4e2d"), at + Vector3(0, 1.1, 0))
	for row in 4:
		var y := 0.35 + row * 0.5
		var count := int(width / 0.3)
		for i in count:
			var c: Color = colors[(row * 2 + i) % colors.size()]
			LowPoly.box(self, Vector3(0.2, 0.3, 0.08), c, at + Vector3(-width * 0.5 + 0.2 + i * 0.3, y + 0.15, 0.22))


## A window on a wall (glass and frame only: the room is far from the city).
func _window(at: Vector3, yaw: float) -> void:
	var w := Node3D.new()
	w.position = at + Vector3(0, 1.0, 0)
	w.rotation.y = yaw
	add_child(w)
	LowPoly.box(w, Vector3(1.5, 1.3, 0.06), Color("#f4f1ea"), Vector3(0, 0.65, 0.02))
	LowPoly.box(w, Vector3(1.3, 1.1, 0.04), Color("#9fd4e8"), Vector3(0, 0.65, 0.05))
	LowPoly.box(w, Vector3(0.05, 1.1, 0.05), Color("#f4f1ea"), Vector3(0, 0.65, 0.07))


func _solid(box_size: Vector3, color: Color, at: Vector3) -> void:
	LowPoly.box(self, box_size, color, at)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box_size
	cs.shape = shape
	cs.position = at
	body.add_child(cs)
	add_child(body)
