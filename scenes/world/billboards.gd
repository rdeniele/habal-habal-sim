class_name Billboards
extends Node
## Roadside billboards. Every advert is drawn once in code into a picture (a SubViewport)
## and shared by all boards that show it. All brands are made up for the game, except the
## Acqron one (the studio's real site, https://www.acqron.com/), which only some boards show.

const SIZE := Vector2i(768, 432)
const PANEL := Vector2(4.8, 2.7)     # meters
const BOTTOM := 2.9                  # height of the panel's lower edge
const ACQRON_CHANCE := 0.16          # the rest share the made-up adverts
const CHUNK_CHANCE := 0.75           # at most one board per map chunk
const FROM_ROAD := 4.0               # panel center, beyond the road edge

## [background, accent, headline, second line, small line, shape]
const ADS := [
	["#8c1c13", "#ffd166", "LOLA NENA'S\nBATCHOY", "Mainit pa sa tanghali!", "Likod sang plaza  ·  ₱65", "bowl"],
	["#2b1a12", "#f4a261", "TURBOKAPE\n3-in-1", "Gising hanggang huling pasahero.", "Isang tasa, isang biyahe pa", "cup"],
	["#0b4f6c", "#7ae582", "SUKI LOAD\n& PADALA", "Load na, dali!", "Sa tapat ng barangay hall", "dots"],
	["#1d1d1d", "#ffbe0b", "KUYA BERT\nVULCANIZING", "Flat? Ayos 'yan!", "Bukas 24 oras", "wheel"],
	["#f1faee", "#1d70b8", "SUPER BULA\nSABON PANLABA", "Isang kusot, tanggal ang mantsa.", "Mura sa sari-sari store", "dots"],
	["#e63946", "#ffffff", "HELMET\nMUNA!", "Ang ulo mo, isa lang.", "Paalala para sa lahat ng rider", "wheel"],
	["#5b3a29", "#ffe8b6", "PIAYA NI\nTITA BABY", "Pasalubong gikan sa Bacolod", "Bag-o luto adlaw-adlaw", "bowl"],
]

var _materials: Array[StandardMaterial3D] = []
var _acqron: StandardMaterial3D


## Where the boards of a chunk go (safe to call from a background thread: it only reads).
## A board stands beside a wide road, facing the traffic, clear of roads and buildings.
static func plan(city: BacolodCity, key: String, data: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key) + 77
	if rng.randf() > CHUNK_CHANCE:
		return out
	var footprints: Array[PackedVector2Array] = []
	for bd: Dictionary in data.get("buildings", []):
		var poly := PackedVector2Array()
		for p: Array in bd.get("pts", bd.get("p", [])):
			poly.append(Vector2(p[0], p[1]))
		footprints.append(poly)
	var spots: Array[Dictionary] = []
	for r: Dictionary in data.get("roads", []):
		var w := float(r["w"])
		if w < 6.0 or str(r["k"]) == "service":
			continue
		var pts: Array = r["pts"]
		for i in pts.size() - 1:
			var a := Vector2(pts[i][0], pts[i][1])
			var b := Vector2(pts[i + 1][0], pts[i + 1][1])
			if a.distance_to(b) < 14.0:
				continue
			var dir := (b - a).normalized()
			for side: float in [1.0, -1.0]:
				var nrm := Vector2(-dir.y, dir.x) * side
				spots.append({"pos": a.lerp(b, 0.5) + nrm * (w * 0.5 + FROM_ROAD), "across": nrm, "along": dir})
	for attempt in mini(spots.size(), 24):
		var spot: Dictionary = spots[rng.randi() % spots.size()]
		if _is_clear(city, spot, footprints):
			var acqron := rng.randf() < ACQRON_CHANCE
			spot["ad"] = -1 if acqron else rng.randi() % ADS.size()
			out.append(spot)
			break
	return out


static func _is_clear(city: BacolodCity, spot: Dictionary, footprints: Array[PackedVector2Array]) -> bool:
	var pos: Vector2 = spot["pos"]
	var across: Vector2 = spot["across"]
	var along: Vector2 = spot["along"]
	for i in 9:
		var along_panel := (i / 8.0 - 0.5) * (PANEL.x + 0.8)
		for depth: float in [-0.8, 0.0, 0.8]:
			var p := pos + across * along_panel + along * depth
			if not city._post_clear_of_roads(p):
				return false
			for poly in footprints:
				if poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, poly):
					return false
	for place: Dictionary in city.places:
		var door: Vector3 = place["door"]
		if pos.distance_to(Vector2(door.x, door.z)) < 14.0:
			return false
	return true


## Put one board into a chunk (main thread).
func build(root: Node3D, spot: Dictionary) -> void:
	if _materials.is_empty():
		_paint_all()
	var pos: Vector2 = spot["pos"]
	var across: Vector2 = spot["across"]
	var board := Node3D.new()
	board.name = "Billboard"
	board.position = Vector3(pos.x, 0, pos.y)
	# the panel's width runs away from the road, so riders coming either way read it
	board.rotation.y = atan2(-across.y, across.x)
	board.add_to_group("billboards")
	root.add_child(board)
	var mid := BOTTOM + PANEL.y * 0.5
	var steel := Color("#4a4e57")
	var body := StaticBody3D.new()
	for x: float in [-PANEL.x * 0.34, PANEL.x * 0.34]:
		LowPoly.cylinder(board, 0.09, BOTTOM + 0.2, steel, Vector3(x, (BOTTOM + 0.2) * 0.5, 0), 8)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.22, BOTTOM, 0.22)
		shape.shape = box
		shape.position = Vector3(x, BOTTOM * 0.5, 0)
		body.add_child(shape)
	board.add_child(body)
	LowPoly.box(board, Vector3(PANEL.x + 0.16, PANEL.y + 0.16, 0.12), steel, Vector3(0, mid, 0))
	var ad: int = spot["ad"]
	board.set_meta("ad", ad)
	for face: float in [1.0, -1.0]:
		var quad := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		mesh.size = PANEL
		quad.mesh = mesh
		quad.material_override = _acqron if ad < 0 else _materials[ad]
		quad.position = Vector3(0, mid, 0.065 * face)
		quad.rotation.y = 0.0 if face > 0 else PI
		quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		quad.visibility_range_end = 260.0
		board.add_child(quad)


# --- Drawing the adverts --------------------------------------------------------

func _paint_all() -> void:
	for ad: Array in ADS:
		var view := _viewport()
		_paint_ad(view, ad)
		_materials.append(_material(view))
	var view := _viewport()
	_paint_acqron(view)
	_acqron = _material(view)


func _viewport() -> SubViewport:
	var view := SubViewport.new()
	view.size = SIZE
	view.own_world_3d = true
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	_freeze(view)
	return view


## The picture never changes: stop drawing it once it has been drawn a few times.
func _freeze(view: SubViewport) -> void:
	if not is_inside_tree():
		return
	for i in 4:
		await get_tree().process_frame
	if is_instance_valid(view):
		view.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _material(view: SubViewport) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = view.get_texture()
	m.roughness = 0.8
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	m.emission_enabled = true   # lit a little, readable at night
	m.emission_texture = view.get_texture()
	m.emission = Color.BLACK
	m.emission_energy_multiplier = 0.22
	m.emission_operator = BaseMaterial3D.EMISSION_OP_ADD
	return m


static func _rect(parent: Node, pos: Vector2, size: Vector2, color: Color, radius: float = 0.0) -> Panel:
	var p := Panel.new()
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(int(radius))
	p.add_theme_stylebox_override("panel", box)
	p.position = pos
	p.size = size
	parent.add_child(p)
	return p


static func _text(parent: Node, text: String, pos: Vector2, size: Vector2, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.position = pos
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", color)
	l.add_theme_constant_override("outline_size", int(font_size / 18.0))   # makes it bold
	l.add_theme_constant_override("line_spacing", -int(font_size * 0.12))
	l.size = size
	parent.add_child(l)
	return l


static func _paint_ad(view: SubViewport, ad: Array) -> void:
	var bg := Color(ad[0])
	var accent := Color(ad[1])
	var ink := Color("#14213d") if bg.get_luminance() > 0.6 else Color.WHITE
	_rect(view, Vector2.ZERO, Vector2(SIZE), bg)
	_rect(view, Vector2(0, 344), Vector2(SIZE.x, 88), accent)
	match str(ad[5]):   # a simple picture on the right
		"bowl":
			_rect(view, Vector2(530, 110), Vector2(200, 200), accent, 100)
			_rect(view, Vector2(556, 190), Vector2(148, 82), bg, 40)
			for i in 3:
				_rect(view, Vector2(582 + i * 40, 132), Vector2(14, 48), bg, 7)
		"cup":
			_rect(view, Vector2(550, 140), Vector2(130, 170), accent, 22)
			_rect(view, Vector2(662, 172), Vector2(60, 80), accent, 28)
			_rect(view, Vector2(668, 190), Vector2(32, 44), bg, 16)
			for i in 3:
				_rect(view, Vector2(570 + i * 36, 82), Vector2(14, 46), accent, 7)
		"wheel":
			_rect(view, Vector2(520, 90), Vector2(220, 220), accent, 110)
			_rect(view, Vector2(555, 125), Vector2(150, 150), bg, 75)
			_rect(view, Vector2(602, 172), Vector2(56, 56), accent, 28)
		_:
			for i in 7:
				var r := 90.0 - i * 9.0
				_rect(view, Vector2(520 + (i % 3) * 74, 60 + i * 34), Vector2(r, r), accent, r * 0.5)
	_text(view, ad[2], Vector2(36, 28), Vector2(500, 220), 66, ink)
	_text(view, ad[3], Vector2(38, 232), Vector2(480, 100), 34, accent if bg.get_luminance() <= 0.6 else ink)
	var small_ink := Color("#14213d") if accent.get_luminance() > 0.45 else Color.WHITE
	_text(view, ad[4], Vector2(38, 366), Vector2(700, 50), 32, small_ink)


## The Acqron board, with the billionaire smiling on it. Wording is taken from acqron.com.
func _paint_acqron(view: SubViewport) -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("#0d1526")
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color("#dfe3ee")
	env.environment.ambient_light_energy = 0.65
	view.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, -25, 0)
	sun.light_energy = 0.9
	view.add_child(sun)
	var man := CharacterModel.new()
	man.cast_shadows = false
	view.add_child(man)
	man.build_look(CharacterModel.billionaire_look())
	man.rotation.y = PI * 1.08   # turned a touch toward the text
	var cam := Camera3D.new()
	cam.fov = 24.0
	view.add_child(cam)
	cam.position = Vector3(-0.42, 1.52, 2.15)   # head and shoulders on the right side
	cam.current = true
	var ui := CanvasLayer.new()
	view.add_child(ui)
	_rect(ui, Vector2(36, 40), Vector2(10, 70), Color("#4f8cff"), 3)
	_text(ui, "Acqron", Vector2(62, 30), Vector2(420, 100), 72, Color.WHITE)
	_text(ui, "Purpose-built software for Real Estate, Law, and Accounting firms.",
		Vector2(38, 138), Vector2(470, 180), 36, Color("#e8edf7"))
	_rect(ui, Vector2(0, 344), Vector2(SIZE.x, 88), Color("#4f8cff"))
	_text(ui, "Book a free 30-minute strategy call.", Vector2(38, 350), Vector2(700, 44), 29, Color.WHITE)
	_text(ui, "www.acqron.com", Vector2(38, 388), Vector2(700, 40), 26, Color("#0d1526"))
