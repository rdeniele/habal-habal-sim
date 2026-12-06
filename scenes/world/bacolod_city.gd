class_name BacolodCity
extends GameWorld
## The real Bacolod City, built from OpenStreetMap data (tools/osm_convert.py output).
## Map data (c) OpenStreetMap contributors, ODbL.
##
## Always loaded: ground, sea, big parks, road graph (GPS), game places, landmarks, mountains.
## Streamed in 200 m chunks around the player: roads, buildings, small parks, rivers,
## street lamps, trees, sari-sari stores. Chunks build a few at a time so the game doesn't freeze.

const MAP_DIR := "res://data/map/bacolod/"
const BUILD_BUDGET_MSEC := 4       # max time per frame spent finishing chunks
const MAX_THREADS := 3             # chunks prepared in the background at the same time
const STREAM_INTERVAL := 0.5       # seconds between "which chunks do I need" checks
const POST_ROAD_CLEARANCE := 0.5   # includes the post's 0.3 m collision box
const ROAD_SURFACE_CELL := 100.0

const AREA_COLORS := {
	"park": Color("#6fae5a"), "grass": Color("#86b96a"), "pitch": Color("#5f9e4c"),
	"cemetery": Color("#93a97f"), "beach": Color("#e9d8a6"), "water": Color("#3f87b5"),
}
const MAJOR_CLASSES := ["motorway", "trunk", "primary", "secondary", "trunk_link", "primary_link"]

var meta: Dictionary = {}
var landmarks: Array[Dictionary] = []
var street_labels: Array = []        # {"pos": Vector2, "angle", "name", "len", "major"} for the map

var _chunk_size := 200.0
var _available := {}                 # chunk key -> true
var _loaded := {}                    # chunk key -> Node3D
var _queue: Array[String] = []       # chunks waiting to be built (nearest first)
var _needed := {}                    # chunks that should be loaded right now
var _tasks := {}                     # chunk key -> background task id
var _prepared := {}                  # chunk key -> prepared data (filled by threads)
var _mutex := Mutex.new()
var _stream_center := Vector3.ZERO
var _stream_timer := 0.0
var _map_rect := Rect2()
var _play_rect := Rect2()
var _sea := PackedVector2Array()
var _boundary := PackedVector2Array()   # Bacolod city limits
var _stalls_by_chunk := {}           # chunk key -> Array of generated stall dicts
var _shop_doors := {}                # building key -> BuildingKit opts for the shops you can walk into
var _road_surface_grid := {}        # cell -> asphalt triangles; read-only during streaming
var _crossings_by_chunk := {}        # chunk key -> Array of RoadGraph crossings (zebra paint)

var _mat_wall: StandardMaterial3D
var _mat_glass: ShaderMaterial
var _detail_range := 180.0
var _full_detail := true
var _mat_road: StandardMaterial3D
var _mat_sidewalk: StandardMaterial3D
var _mat_paint: StandardMaterial3D
var _mat_ground: StandardMaterial3D
var _mat_water: StandardMaterial3D
var _mat_flat: StandardMaterial3D
var _mat_lamp: StandardMaterial3D
var _billboards: Billboards
var _pole_mesh: Mesh
var _lamp_mesh: Mesh
var _trunk_mesh: Mesh
var _leaves_mesh: Mesh
var _wire_mesh: Mesh


func _ready() -> void:
	meta = _read_json(MAP_DIR + "meta.json")
	if meta.is_empty():
		push_error("Bacolod map data missing. Run: python tools/osm_convert.py")
		return
	_chunk_size = float(meta.get("chunk_size", 200.0))
	for k: String in meta.get("chunks", []):
		_available[k] = true
	var b: Array = meta["bounds"]
	_map_rect = Rect2(float(b[0]), float(b[1]), float(b[2]) - float(b[0]), float(b[3]) - float(b[1]))
	_play_rect = _map_rect.grow(-40.0)
	for p: Array in meta.get("sea", []):
		_sea.append(Vector2(float(p[0]), float(p[1])))
	for p: Array in meta.get("boundary", []):
		_boundary.append(Vector2(float(p[0]), float(p[1])))

	build_environment(0.0022)
	_make_materials()
	_billboards = Billboards.new()
	add_child(_billboards)
	_load_graph()
	_load_places()
	_pick_enterable_shops()
	_build_crossings()
	_build_ground()
	_build_sea()
	_build_big_areas()
	_build_places()
	_build_landmarks()
	_build_backdrop()
	update_streaming(get_place("home").get("door", Vector3.ZERO), true)


# --- GameWorld API ---------------------------------------------------------------

func get_map_rect() -> Rect2:
	return _map_rect


func get_sea_polygon() -> PackedVector2Array:
	return _sea


func get_map_credit() -> String:
	return "Map data © OpenStreetMap contributors"


func is_in_bounds(pos: Vector3) -> bool:
	var p := Vector2(pos.x, pos.z)
	if not _play_rect.has_point(p):
		return false
	if _sea.size() >= 3 and Geometry2D.is_point_in_polygon(p, _sea):
		return false
	if _boundary.size() >= 3 and not Geometry2D.is_point_in_polygon(p, _boundary):
		return false   # past the city limits (Talisay, Silay, Murcia, Bago...)
	return true


func get_boundary_polygon() -> PackedVector2Array:
	return _boundary


## How many chunks around you stay loaded (graphics setting).
func _stream_radius() -> int:
	match Settings.graphics:
		"low":
			return 1
		"high":
			return 3
	return 2


func update_streaming(pos: Vector3, now: bool = false) -> void:
	_stream_center = pos
	var r := _stream_radius()
	var cx := floori(pos.x / _chunk_size)
	var cz := floori(pos.z / _chunk_size)
	var needed := {}
	var wanted: Array = []
	for x in range(cx - r, cx + r + 1):
		for z in range(cz - r, cz + r + 1):
			var key := "%d_%d" % [x, z]
			if not _available.has(key):
				continue
			needed[key] = true
			if not _loaded.has(key) and not _queue.has(key):
				wanted.append([Vector2(x - cx, z - cz).length(), key])
	wanted.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for w: Array in wanted:
		_queue.append(w[1])
	# Unload chunks that are far away
	for key: String in _loaded.keys():
		var parts := key.split("_")
		if absi(int(parts[0]) - cx) > r + 1 or absi(int(parts[1]) - cz) > r + 1:
			(_loaded[key] as Node3D).queue_free()
			_loaded.erase(key)
			npc_doors.erase(key)
	_queue = _queue.filter(func(k: String) -> bool: return needed.has(k))
	_needed = needed
	if now:
		# load everything right away (spawn / teleport): no waiting for threads
		for key: String in _queue:
			if not _loaded.has(key):
				_add_chunk(key, _prepare_chunk(key))
		_queue.clear()


## Start background preparation of queued chunks, and finish prepared ones (a little per frame).
func _process(delta: float) -> void:
	_stream_timer -= delta
	while not _queue.is_empty() and _tasks.size() < MAX_THREADS:
		var key: String = _queue.pop_front()
		if _loaded.has(key) or _tasks.has(key):
			continue
		_tasks[key] = WorkerThreadPool.add_task(_prepare_task.bind(key), false, "chunk " + key)
	var start := Time.get_ticks_msec()
	for key: String in _tasks.keys():
		if Time.get_ticks_msec() - start >= BUILD_BUDGET_MSEC:
			break
		if not WorkerThreadPool.is_task_completed(_tasks[key]):
			continue
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
		_tasks.erase(key)
		_mutex.lock()
		var d: Dictionary = _prepared.get(key, {})
		_prepared.erase(key)
		_mutex.unlock()
		if not d.is_empty() and _needed.has(key) and not _loaded.has(key):
			_add_chunk(key, d)


func _prepare_task(key: String) -> void:
	var d := _prepare_chunk(key)
	_mutex.lock()
	_prepared[key] = d
	_mutex.unlock()


func _add_chunk(key: String, d: Dictionary) -> void:
	var node := _finish_chunk(key, d)
	_loaded[key] = node
	add_child(node)
	npc_doors[key] = d.get("doors", [])


func _exit_tree() -> void:
	for key: String in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
	_tasks.clear()


# --- Loading data -------------------------------------------------------------------

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _load_graph() -> void:
	var g := _read_json(MAP_DIR + "graph.json")
	var nodes: Array = g.get("nodes", [])
	var classes: Array = g.get("classes", [])
	var ids: Array[int] = []
	for n: Array in nodes:
		ids.append(road_graph.add_point(Vector3(float(n[0]), 0, float(n[1]))))
	var names: Array = g.get("names", [])
	for e: Dictionary in g.get("edges", []):
		var pts: Array = e["pts"]
		_add_street_label(e, pts, names, classes)
		var width := float(e["w"])
		_index_road_surface(_pts(pts), width)
		var major := MAJOR_CLASSES.has(str(classes[int(e["k"])]))
		var n := int(e.get("n", 0))
		var road_name := str(names[n]) if n > 0 and n < names.size() else ""
		var first: Array = pts[0]
		var last: Array = pts[pts.size() - 1]
		var mid := Vector2(float(first[0]) + float(last[0]), float(first[1]) + float(last[1])) * 0.5
		var lanes := RoadRules.lanes_per_side(str(classes[int(e["k"])]), width, road_name, mid)
		var prev := ids[int(e["a"])]
		for i in range(1, pts.size() - 1):
			var p: Array = pts[i]
			var id := road_graph.add_point(Vector3(float(p[0]), 0, float(p[1])))
			road_graph.add_road(prev, id, width, major, lanes)
			prev = id
		road_graph.add_road(prev, ids[int(e["b"])], width, major, lanes)


## Index the same asphalt geometry that chunks render, including mitered bends.
## Build this for the whole map before workers start: neighboring roads may be in other chunks.
func _index_road_surface(pts: PackedVector2Array, width: float) -> void:
	var surface := MeshBuilder.new()
	_strip(surface, pts, width * 0.5, 0.0, 5.0)
	for i in range(0, surface.verts.size(), 3):
		var tri := PackedVector2Array()
		for j in 3:
			var v := surface.verts[i + j]
			tri.append(Vector2(v.x, v.z))
		var bounds := Rect2(tri[0], Vector2.ZERO).expand(tri[1]).expand(tri[2]).grow(POST_ROAD_CLEARANCE)
		for x in range(floori(bounds.position.x / ROAD_SURFACE_CELL), floori(bounds.end.x / ROAD_SURFACE_CELL) + 1):
			for z in range(floori(bounds.position.y / ROAD_SURFACE_CELL), floori(bounds.end.y / ROAD_SURFACE_CELL) + 1):
				var cell := Vector2i(x, z)
				if not _road_surface_grid.has(cell):
					_road_surface_grid[cell] = []
				(_road_surface_grid[cell] as Array).append(tri)


func _post_clear_of_roads(p: Vector2) -> bool:
	var cell := Vector2i(floori(p.x / ROAD_SURFACE_CELL), floori(p.y / ROAD_SURFACE_CELL))
	for tri: PackedVector2Array in _road_surface_grid.get(cell, []):
		if Geometry2D.is_point_in_polygon(p, tri):
			return false
		for i in 3:
			var nearest := Geometry2D.get_closest_point_to_segment(p, tri[i], tri[(i + 1) % 3])
			if p.distance_squared_to(nearest) <= POST_ROAD_CLEARANCE * POST_ROAD_CLEARANCE:
				return false
	return true


## One label per named road piece (for the zoomed-in full map). Longest / biggest first.
func _add_street_label(e: Dictionary, pts: Array, names: Array, classes: Array) -> void:
	var n := int(e.get("n", 0))
	if n <= 0 or n >= names.size() or pts.size() < 2:
		return
	var length := 0.0
	for i in range(1, pts.size()):
		length += Vector2(float(pts[i][0]), float(pts[i][1])).distance_to(Vector2(float(pts[i - 1][0]), float(pts[i - 1][1])))
	if length < 40.0:
		return
	var mid := pts.size() / 2
	var a: Array = pts[maxi(mid - 1, 0)]
	var b: Array = pts[mini(mid, pts.size() - 1)] if pts.size() > 2 else pts[1]
	var pa := Vector2(float(a[0]), float(a[1]))
	var pb := Vector2(float(b[0]), float(b[1]))
	var angle := (pb - pa).angle()
	if angle > PI * 0.5:
		angle -= PI           # keep the text upright
	elif angle < -PI * 0.5:
		angle += PI
	street_labels.append({"pos": (pa + pb) * 0.5, "angle": angle, "name": str(names[n]), "len": length,
		"major": MAJOR_CLASSES.has(str(classes[int(e["k"])]))})


func _load_places() -> void:
	for p: Dictionary in meta.get("places", []):
		places.append({
			"id": p["id"], "type": p["type"], "name": p["name"],
			"door": Vector3(float(p["x"]), 0, float(p["z"])),
			"front": Vector3(float(p["fx"]), 0, float(p["fz"])).normalized(),
		})
	for a: Dictionary in meta.get("addresses", []):
		address_points.append({
			"pos": Vector3(float(a["x"]), 0, float(a["z"])),
			"road_dir": Vector3(float(a["rx"]), 0, float(a["rz"])),
			"street": a["s"], "label": a["l"],
		})
	for s: Dictionary in meta.get("food_stalls", []):
		var pos := Vector3(float(s["x"]), 0, float(s["z"]))
		food_stalls.append(pos)
		if int(s.get("gen", 0)) == 1:
			var key := "%d_%d" % [floori(pos.x / _chunk_size), floori(pos.z / _chunk_size)]
			if not _stalls_by_chunk.has(key):
				_stalls_by_chunk[key] = []
			(_stalls_by_chunk[key] as Array).append(s)
	_pick_seven_stores()
	for lm: Dictionary in meta.get("landmarks", []):
		landmarks.append(lm)
		var mall_id := str(lm.get("id", ""))
		if mall_id in ["sm", "ayala"]:
			var center := Vector3(float(lm["x"]), 0.0, float(lm["z"]))
			var road_point := road_graph.nearest_road_point(center)
			var front := (center - road_point).normalized()
			if front.length_squared() < 0.01:
				front = Vector3.FORWARD
			var door := road_point + front * 6.0
			places.append({"id": "mall_sm" if mall_id == "sm" else "mall_ayala", "type": "mall",
				"name": str(lm["name"]), "door": door, "front": front})


## A few real city buildings near home become shops you can walk into (a sari-sari store and a
## karinderya, taking turns): small one or two storey boxes right by a street. Each gets a door
## in the middle of its street side and is added to `places` (the door point is in front of it).
func _pick_enterable_shops() -> void:
	var home: Vector3 = get_place("home").get("door", Vector3.ZERO)
	var cx := floori(home.x / _chunk_size)
	var cz := floori(home.z / _chunk_size)
	var found: Array = []   # [distance, key, opts, door, front]
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var key := "%d_%d" % [cx + dx, cz + dz]
			if not _available.has(key):
				continue
			var data := _read_json(MAP_DIR + "chunks/" + key + ".json")
			var streets := BuildingKit.street_index(data.get("roads", []))
			for bd: Dictionary in data.get("buildings", []):
				var shop := _shop_candidate(bd, streets)
				if not shop.is_empty():
					shop[0] = home.distance_to(shop[3])
					found.append(shop)
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var kinds := [["sari_sari", "Sari-sari Store"], ["karinderya", "Karinderya"]]
	var taken: Array[Vector3] = []
	for p in places:
		taken.append(p["door"])
	for s in food_stalls:
		taken.append(s)
	var made := 0
	for shop: Array in found:
		if made >= Tuning.ENTERABLE_SHOPS:
			break
		var door: Vector3 = shop[3]
		var clear := true
		for t in taken:
			if Vector2(t.x - door.x, t.z - door.z).length() < 40.0:
				clear = false
				break
		if not clear:
			continue
		var kind: Array = kinds[made % kinds.size()]
		_shop_doors[shop[1]] = shop[2]
		places.append({"id": "%s_%d" % [kind[0], made / kinds.size() + 1], "type": kind[0], "name": kind[1],
			"door": door, "front": shop[4]})
		taken.append(door)
		made += 1


## [0, key, kit opts, door point, front] when this building can be a walk-in shop, else [].
func _shop_candidate(bd: Dictionary, streets: Dictionary) -> Array:
	var raw := _pts(bd["p"])
	var h := float(bd["h"])
	if raw.size() != 4 or h > 7.0 or str(bd.get("t", "")) in ["church", "cathedral", "religious"]:
		return []
	var poly := raw.duplicate()
	if BuildingKit._area(poly) < 0.0:
		poly.reverse()
	var area := BuildingKit._area(poly)
	if area < 35.0 or area > 220.0 or not BuildingKit._is_boxy(poly):
		return []
	var centre := BuildingKit._centroid(poly)
	var street := BuildingKit.nearest_street(streets, centre)
	if street.x == INF:
		return []
	var front := BuildingKit._front_wall(poly, street)
	var p0 := poly[front]
	var p1 := poly[(front + 1) % 4]
	var length := p0.distance_to(p1)
	var mid := (p0 + p1) * 0.5
	if length < 5.0 or mid.distance_to(street) > 16.0:
		return []
	var u := (p1 - p0) / length
	var n := Vector2(u.y, -u.x)
	var door := Vector3(mid.x + n.x * 1.4, 0, mid.y + n.y * 1.4)
	return [0.0, _building_key(raw), {"front": front, "door_at": length * 0.5, "style": "store"}, door,
		Vector3(n.x, 0, n.y)]


static func _building_key(raw: PackedVector2Array) -> String:
	return "%.1f,%.1f" % [raw[0].x, raw[0].y]


## About one in five of the generated stores is a 6/Seven, and always the one nearest home.
func _pick_seven_stores() -> void:
	var home := Vector3.ZERO
	for place in places:
		if place["type"] == "home":
			home = place["door"]
	var nearest: Dictionary = {}
	var nearest_d := INF
	var chosen: Array = []
	for list: Array in _stalls_by_chunk.values():
		for s: Dictionary in list:
			var pos := Vector3(float(s["x"]), 0, float(s["z"]))
			if posmod(hash(Vector2i(roundi(pos.x), roundi(pos.z))), 5) == 0:
				chosen.append(s)
			if pos.distance_squared_to(home) < nearest_d:
				nearest_d = pos.distance_squared_to(home)
				nearest = s
	if not nearest.is_empty() and not chosen.has(nearest):
		chosen.append(nearest)
	for s: Dictionary in chosen:
		s["seven"] = true
		seven_stores.append(Vector3(float(s["x"]), 0, float(s["z"])))
	# about one in seven of the other stalls is a water refilling station (drinks only)
	for list: Array in _stalls_by_chunk.values():
		for s: Dictionary in list:
			var pos := Vector3(float(s["x"]), 0, float(s["z"]))
			if not s.get("seven", false) and posmod(hash(Vector2i(roundi(pos.z), roundi(pos.x))), 7) == 3:
				s["water"] = true
				water_stations.append(pos)


# --- Materials & shared meshes --------------------------------------------------------

func _make_materials() -> void:
	# buildings: plain painted parts (vertex colors) and window glass that lights up at night
	_mat_wall = StandardMaterial3D.new()
	_mat_wall.vertex_color_use_as_albedo = true
	_mat_wall.vertex_color_is_srgb = true
	_mat_wall.roughness = 0.88
	_mat_glass = ShaderMaterial.new()
	_mat_glass.shader = load("res://scenes/world/window_glass.gdshader")
	_mat_glass.set_meta("max_energy", 1.4)
	glow_materials.append(_mat_glass)
	match Settings.graphics:
		"low":
			_detail_range = 110.0
			_full_detail = false
		"high":
			_detail_range = 260.0
	_mat_road = TextureFactory.material(TextureFactory.asphalt(), false)
	_mat_sidewalk = TextureFactory.material(TextureFactory.sidewalk(), false)
	_mat_ground = TextureFactory.material(TextureFactory.grass())
	_mat_water = TextureFactory.material(TextureFactory.water(), true, 0.2)
	_mat_paint = StandardMaterial3D.new()
	_mat_paint.albedo_color = Color("#e8e6d9")
	_mat_paint.vertex_color_use_as_albedo = true
	_mat_flat = StandardMaterial3D.new()
	_mat_flat.vertex_color_use_as_albedo = true
	_mat_flat.roughness = 0.9
	_mat_lamp = StandardMaterial3D.new()
	_mat_lamp.albedo_color = Color("#fff3c4")
	_mat_lamp.emission_enabled = true
	_mat_lamp.emission = Color("#ffe9a8")
	_mat_lamp.emission_energy_multiplier = 0.0
	_mat_lamp.set_meta("max_energy", 4.0)
	glow_materials.append(_mat_lamp)

	var pole := CylinderMesh.new()
	pole.top_radius = 0.11
	pole.bottom_radius = 0.14
	pole.height = 7.5
	pole.radial_segments = 6
	pole.rings = 0
	pole.material = LowPoly.mat(Color("#8a8a80"))
	_pole_mesh = pole
	var lamp := BoxMesh.new()
	lamp.size = Vector3(0.4, 0.14, 0.9)
	lamp.material = _mat_lamp
	_lamp_mesh = lamp
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.15
	trunk.bottom_radius = 0.2
	trunk.height = 2.4
	trunk.radial_segments = 6
	trunk.rings = 0
	trunk.material = LowPoly.mat(Color("#7a5230"))
	_trunk_mesh = trunk
	var leaves := CylinderMesh.new()
	leaves.top_radius = 0.0
	leaves.bottom_radius = 1.6
	leaves.height = 3.6
	leaves.radial_segments = 7
	leaves.rings = 0
	leaves.material = LowPoly.mat(Color("#3f8f3a"))
	_leaves_mesh = leaves
	var wire := BoxMesh.new()
	wire.size = Vector3(0.03, 0.03, 1.0)
	wire.material = LowPoly.mat(Color("#1a1a1a"))
	_wire_mesh = wire


# --- Always-loaded parts --------------------------------------------------------------

func _build_ground() -> void:
	var r := _map_rect.grow(2500.0)
	var mb := MeshBuilder.new()
	var a := Vector2(r.position.x, r.position.y)
	var c := r.end
	var col := Color("#9a9d80")   # dusty city ground (parks are greener)
	mb.add_flat_tri(a, Vector2(c.x, a.y), c, 0.0, col, 0.25)
	mb.add_flat_tri(a, c, Vector2(a.x, c.y), 0.0, col, 0.25)
	var mi := MeshInstance3D.new()
	mi.mesh = mb.commit(_mat_ground)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(r.size.x, 1.0, r.size.y)
	cs.shape = shape
	cs.position = Vector3(r.get_center().x, -0.5, r.get_center().y)
	body.add_child(cs)
	add_child(body)


func _build_sea() -> void:
	if _sea.size() < 3:
		return
	var tris := Geometry2D.triangulate_polygon(_sea)
	var mb := MeshBuilder.new()
	if tris.is_empty():
		# Coastline too messy to fill: just cover everything west of the coast.
		var min_x := INF
		for p in _sea:
			min_x = minf(min_x, p.x)
		var r := Rect2(min_x - 4000.0, _map_rect.position.y - 3000.0, 4000.0, _map_rect.size.y + 6000.0)
		mb.add_flat_tri(r.position, Vector2(r.end.x, r.position.y), r.end, 0.06, Color.WHITE, 0.1)
		mb.add_flat_tri(r.position, r.end, Vector2(r.position.x, r.end.y), 0.06, Color.WHITE, 0.1)
	else:
		for i in range(0, tris.size(), 3):
			mb.add_flat_tri(_sea[tris[i]], _sea[tris[i + 1]], _sea[tris[i + 2]], 0.06, Color.WHITE, 0.1)
	var mi := MeshInstance3D.new()
	mi.mesh = mb.commit(_mat_water)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_big_areas() -> void:
	var mb := MeshBuilder.new()
	for a: Dictionary in meta.get("big_areas", []):
		_add_area(mb, a)
	if not mb.is_empty():
		var mi := MeshInstance3D.new()
		mi.mesh = mb.commit(_mat_ground)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


func _add_area(mb: MeshBuilder, a: Dictionary) -> PackedVector2Array:
	var poly := PackedVector2Array()
	for p: Array in a["p"]:
		poly.append(Vector2(float(p[0]), float(p[1])))
	if poly.size() < 3:
		return poly
	var tris := Geometry2D.triangulate_polygon(poly)
	var kind: String = a["k"]
	var col: Color = AREA_COLORS.get(kind, Color("#86b96a"))
	var y := 0.025 if kind != "water" else 0.035
	for i in range(0, tris.size(), 3):
		mb.add_flat_tri(poly[tris[i]], poly[tris[i + 1]], poly[tris[i + 2]], y, col, 0.25)
	return poly


func _build_backdrop() -> void:
	# Distant mountains (Mt. Kanlaon to the east) and Guimaras island (west), not drivable.
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#7d9aa8")
	mat.disable_fog = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var specs := [
		[Vector3(_map_rect.end.x + 9000, 0, -2000), 9000.0, 2400.0],
		[Vector3(_map_rect.end.x + 7000, 0, 4000), 6000.0, 1100.0],
		[Vector3(_map_rect.position.x - 9000, 0, 1500), 7000.0, 350.0],
	]
	for s: Array in specs:
		var m := CylinderMesh.new()
		m.top_radius = 0.0
		m.bottom_radius = float(s[1]) * 0.5
		m.height = float(s[2])
		m.radial_segments = 10
		m.rings = 0
		var mi := MeshInstance3D.new()
		mi.mesh = m
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = (s[0] as Vector3) + Vector3(0, float(s[2]) * 0.5 - 20.0, 0)
		add_child(mi)


# --- Chunks ---------------------------------------------------------------------------

## Heavy part, safe to run on a background thread: read the chunk file and compute all
## geometry (no scene nodes are touched here).
func _prepare_chunk(key: String) -> Dictionary:
	var data := _read_json(MAP_DIR + "chunks/" + key + ".json")
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var out := {
		"side": MeshBuilder.new(), "road": MeshBuilder.new(), "paint": MeshBuilder.new(),
		"area": MeshBuilder.new(), "wall": MeshBuilder.new(), "detail": MeshBuilder.new(), "glass": MeshBuilder.new(),
		"faces": PackedVector3Array(), "posts": [] as Array[Transform3D], "lamps": [] as Array[Transform3D],
		"wires": [] as Array[Transform3D], "trees": [] as Array[Transform3D], "billboards": [] as Array[Dictionary],
	}
	# Roads: sidewalk band underneath, asphalt on top, dashed center lines on big roads
	for r: Dictionary in data.get("roads", []):
		var pts := _pts(r["pts"])
		var w := float(r["w"])
		var k: String = r["k"]
		var lift := 0.005 if MAJOR_CLASSES.has(k) else 0.0
		if k != "service":
			_strip(out["side"], pts, w * 0.5 + 1.8, 0.02, 4.0)
		_strip(out["road"], pts, w * 0.5, 0.04 + lift, 5.0)
		_lane_paint(out["paint"], pts, w, 0.06 + lift)
		if w >= 6.0 and k != "service":
			_street_posts(pts, w, out["posts"], out["lamps"], out["wires"])
	# Small parks / water areas + trees in parks
	for a: Dictionary in data.get("areas", []):
		var poly := _add_area(out["area"], a)
		if a["k"] in ["park", "grass", "cemetery"] and poly.size() >= 3:
			_scatter_trees(poly, rng, out["trees"])
	for rv: Dictionary in data.get("rivers", []):
		_strip(out["area"], _pts(rv["pts"]), float(rv["w"]) * 0.5, 0.03, 6.0, Color("#3f87b5"))
	# Buildings
	var faces := PackedVector3Array()
	var kit := BuildingKit.Out.new()
	kit.wall = out["wall"]
	kit.detail = out["detail"]
	kit.glass = out["glass"]
	kit.full = _full_detail
	var streets := BuildingKit.street_index(data.get("roads", []))
	var doors: Array = []
	for bd: Dictionary in data.get("buildings", []):
		_add_building(bd, kit, streets, faces)
		var door := _npc_door(bd, streets, key, doors.size())
		if not door.is_empty():
			doors.append(door)
	out["faces"] = faces
	out["doors"] = doors
	for cr: Dictionary in _crossings_by_chunk.get(key, []):
		_zebra(out["paint"], cr)
	out["billboards"] = Billboards.plan(self, key, data)
	return out


## Quick part, on the main thread: turn prepared data into meshes, collision and props.
func _finish_chunk(key: String, d: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = "Chunk_" + key
	for pair: Array in [["side", _mat_sidewalk, false], ["road", _mat_road, false], ["paint", _mat_paint, false],
			["area", _mat_ground, false], ["wall", _mat_wall, true], ["detail", _mat_wall, false],
			["glass", _mat_glass, false]]:
		var mb: MeshBuilder = d[pair[0]]
		if mb.is_empty():
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mb.commit(pair[1])
		if not pair[2]:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# the small parts only near you (they're too small to see further away)
		if pair[0] == "detail":
			mi.visibility_range_end = _detail_range
			mi.visibility_range_end_margin = 20.0
		elif pair[0] == "glass":
			mi.visibility_range_end = _detail_range * 1.6
			mi.visibility_range_end_margin = 20.0
		root.add_child(mi)

	var posts: Array[Transform3D] = d["posts"]
	var faces: PackedVector3Array = d["faces"]
	if not faces.is_empty() or not posts.is_empty():
		var body := StaticBody3D.new()
		if not faces.is_empty():
			var cs := CollisionShape3D.new()
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(faces)
			cs.shape = shape
			body.add_child(cs)
		# Street posts are solid too
		var post_box := BoxShape3D.new()
		post_box.size = Vector3(0.3, 7.5, 0.3)
		for t in posts:
			var pcs := CollisionShape3D.new()
			pcs.shape = post_box
			pcs.transform = t
			body.add_child(pcs)
		root.add_child(body)

	_add_multimesh(root, _pole_mesh, posts, true)
	_add_multimesh(root, _lamp_mesh, d["lamps"], false)
	_add_multimesh(root, _wire_mesh, d["wires"], false)
	var trees: Array[Transform3D] = d["trees"]
	var leaves: Array[Transform3D] = []
	for t in trees:
		leaves.append(t.translated_local(Vector3(0, 2.9, 0)))
	_add_multimesh(root, _trunk_mesh, trees, true)
	_add_multimesh(root, _leaves_mesh, leaves, true)

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key) + 1
	for st: Dictionary in _stalls_by_chunk.get(key, []):
		_add_stall_prop(root, st, rng)
	for bb: Dictionary in d["billboards"]:
		_billboards.build(root, bb)
	return root


func _pts(arr: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in arr:
		out.append(Vector2(float(p[0]), float(p[1])))
	return out


## A flat band along a polyline (roads, sidewalks, rivers), with mitered corners.
func _strip(mb: MeshBuilder, pts: PackedVector2Array, half_w: float, y: float, uv_len: float,
		color: Color = Color.WHITE) -> void:
	var n := pts.size()
	if n < 2:
		return
	var lefts := PackedVector2Array()
	var rights := PackedVector2Array()
	for i in n:
		var d_prev := Vector2.ZERO
		var d_next := Vector2.ZERO
		if i > 0:
			d_prev = (pts[i] - pts[i - 1]).normalized()
		if i < n - 1:
			d_next = (pts[i + 1] - pts[i]).normalized()
		var d := d_prev + d_next
		d = d.normalized() if d.length() > 0.001 else (d_next if i < n - 1 else d_prev)
		var nrm := Vector2(-d.y, d.x)
		var miter := 1.0
		if i > 0 and i < n - 1:
			miter = clampf(1.0 / maxf(nrm.dot(Vector2(-d_next.y, d_next.x)), 0.4), 1.0, 2.5)
		lefts.append(pts[i] + nrm * half_w * miter)
		rights.append(pts[i] - nrm * half_w * miter)
	var along := 0.0
	var across := half_w * 2.0 / uv_len
	for i in n - 1:
		var seg := pts[i].distance_to(pts[i + 1])
		var v0 := along / uv_len
		var v1 := (along + seg) / uv_len
		mb.add_flat_quad_uv(lefts[i], rights[i], rights[i + 1], lefts[i + 1], y, color,
			Vector2(0, v0), Vector2(across, v0), Vector2(across, v1), Vector2(0, v1))
		along += seg


## Dashed line: 3 m paint, 4 m gap (`gap` 0 = a solid line), `offset` meters to the left of
## the road's middle.
func _dashes(mb: MeshBuilder, pts: PackedVector2Array, y: float, offset: float = 0.0,
		gap: float = 4.0, color: Color = Color.WHITE, half: float = 0.11) -> void:
	var phase := 0.0
	var dash := 3.0 if gap > 0.0 else 1.0e9
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var seg := a.distance_to(b)
		if seg < 0.5:
			continue
		var dir := (b - a) / seg
		var side := Vector2(-dir.y, dir.x)
		var nrm := side * half
		var shift := side * offset
		var t := phase
		while t < seg:
			var t1 := minf(t + dash, seg)
			var p0 := a + dir * t + shift
			var p1 := a + dir * t1 + shift
			mb.add_flat_quad_uv(p0 + nrm, p0 - nrm, p1 - nrm, p1 + nrm, y, color,
				Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN)
			t += dash + gap
		phase = t - seg if gap > 0.0 else 0.0


## Lane markings (RoadRules lanes per side): one lane each way = dashed middle line on wider
## streets; two or three = a double yellow line in the middle and dashed white lines between lanes.
func _lane_paint(mb: MeshBuilder, pts: PackedVector2Array, w: float, y: float) -> void:
	if pts.size() < 2:
		return
	var lanes := _lanes_for(pts, w)
	if lanes <= 1:
		if w >= 9.0:
			_dashes(mb, pts, y)
		return
	var yellow := Color("#f2c230")
	_dashes(mb, pts, y, 0.17, 0.0, yellow, 0.08)
	_dashes(mb, pts, y, -0.17, 0.0, yellow, 0.08)
	var lane_w := RoadRules.lane_width(w, lanes)
	for k in range(1, lanes):
		_dashes(mb, pts, y, lane_w * k, 6.0, Color.WHITE, 0.07)
		_dashes(mb, pts, y, -lane_w * k, 6.0, Color.WHITE, 0.07)


## Lanes of a chunk's road piece: the same number traffic uses (from the road graph).
func _lanes_for(pts: PackedVector2Array, w: float) -> int:
	var mid := pts[pts.size() / 2] if pts.size() > 2 else (pts[0] + pts[1]) * 0.5
	var near := road_graph.segments_near(Vector3(mid.x, 0, mid.y), 30.0)
	var best := -1
	var best_d := 9.0
	for idx in near:
		var seg: Dictionary = road_graph.segments[idx]
		if absf(float(seg["width"]) - w) > 0.5:
			continue
		var ends := road_graph.segment_ends(seg)
		var d := Geometry2D.get_closest_point_to_segment(mid, Vector2(ends[0].x, ends[0].z),
			Vector2(ends[1].x, ends[1].z)).distance_to(mid)
		if d < best_d:
			best_d = d
			best = int(seg["lanes"])
	return best if best > 0 else RoadRules.lanes_per_side("", w)


## A zebra crossing: white bars across the road, 0.5 m wide with 0.5 m gaps, 3 m long.
func _zebra(mb: MeshBuilder, cr: Dictionary) -> void:
	var c: Vector3 = cr["pos"]
	var along: Vector3 = cr["along"]
	var a := Vector2(along.x, along.z)
	var across := Vector2(-a.y, a.x)
	var half := float(cr["half"]) - 0.3
	var center := Vector2(c.x, c.z)
	var s := -half + 0.25
	while s < half - 0.2:
		var p := center + across * s
		var q := center + across * minf(s + 0.5, half)
		mb.add_flat_quad_uv(p - a * 1.5, q - a * 1.5, q + a * 1.5, p + a * 1.5, 0.068, Color.WHITE,
			Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN)
		s += 1.0


## Zebra crossings at every intersection and by schools, malls, markets and the plaza.
func _build_crossings() -> void:
	var keys: Array = []
	for lm in landmarks:
		keys.append(Vector3(float(lm["x"]), 0, float(lm["z"])))
	for p in places:
		if str(p["type"]) in ["mall", "driving_school", "karinderya", "sari_sari", "clinic", "motor_shop"]:
			keys.append(p["door"])
	road_graph.build_crossings(keys)
	for cr in road_graph.crossings:
		var pos: Vector3 = cr["pos"]
		var key := "%d_%d" % [floori(pos.x / _chunk_size), floori(pos.z / _chunk_size)]
		if not _crossings_by_chunk.has(key):
			_crossings_by_chunk[key] = []
		(_crossings_by_chunk[key] as Array).append(cr)


## The front door of a home (a person lives behind it): the middle of the wall that faces the
## nearest street, a step outside. Small and medium buildings only (not churches, malls...).
func _npc_door(bd: Dictionary, streets: Dictionary, key: String, index: int) -> Dictionary:
	var raw := _pts(bd["p"])
	if raw.size() < 4 or str(bd.get("t", "")) in ["church", "cathedral", "religious", "school", "hospital"]:
		return {}
	var poly := raw.duplicate()
	if BuildingKit._area(poly) < 0.0:
		poly.reverse()
	var area := BuildingKit._area(poly)
	if area < 30.0 or area > 900.0:
		return {}
	var centre := BuildingKit._centroid(poly)
	var street := BuildingKit.nearest_street(streets, centre)
	if street.x == INF:
		return {}
	var front := BuildingKit._front_wall(poly, street)
	var p0 := poly[front]
	var p1 := poly[(front + 1) % poly.size()]
	var length := p0.distance_to(p1)
	var mid := (p0 + p1) * 0.5
	if length < 3.0 or mid.distance_to(street) > 25.0:
		return {}
	var u := (p1 - p0) / length
	var n := Vector2(u.y, -u.x)
	return {"id": hash("%s#%d" % [key, index]), "pos": Vector3(mid.x + n.x * 0.9, 0, mid.y + n.y * 0.9),
		"front": Vector3(n.x, 0, n.y), "wall": Vector3(mid.x, 0, mid.y), "key": key}


## Electric posts every ~40 m on one side, with a lamp over the road and sagging wires.
func _street_posts(pts: PackedVector2Array, w: float, posts: Array[Transform3D],
		lamps: Array[Transform3D], wires: Array[Transform3D]) -> void:
	var acc := 20.0
	var prev_top := Vector3.INF
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var seg := a.distance_to(b)
		if seg < 0.5:
			continue
		var dir := (b - a) / seg
		var nrm := Vector2(-dir.y, dir.x)
		var t := 0.0
		while t < seg:
			var step := minf(40.0 - acc, seg - t)
			t += step
			acc += step
			if acc >= 40.0:
				acc = 0.0
				var p := a + dir * t + nrm * (w * 0.5 + 0.9)
				if not _post_clear_of_roads(p):
					continue
				var base := Vector3(p.x, 3.75, p.y)
				posts.append(Transform3D(Basis.IDENTITY, base))
				var yaw := atan2(nrm.x, nrm.y)
				var lamp_pos := Vector3(p.x - nrm.x * 1.3, 6.8, p.y - nrm.y * 1.3)
				lamps.append(Transform3D(Basis(Vector3.UP, yaw), lamp_pos))
				var top := Vector3(p.x, 7.0, p.y)
				if prev_top != Vector3.INF and prev_top.distance_to(top) < 60.0:
					_wire(prev_top, top, wires)
				prev_top = top


func _wire(a: Vector3, b: Vector3, out: Array[Transform3D]) -> void:
	var mid := (a + b) * 0.5 - Vector3(0, 0.5, 0)
	for pair: Array in [[a, mid], [mid, b]]:
		var p0: Vector3 = pair[0]
		var p1: Vector3 = pair[1]
		var basis := Basis.looking_at(p1 - p0, Vector3.UP).scaled_local(Vector3(1, 1, p0.distance_to(p1)))
		out.append(Transform3D(basis, (p0 + p1) * 0.5))


func _scatter_trees(poly: PackedVector2Array, rng: RandomNumberGenerator, out: Array[Transform3D]) -> void:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	var count := mini(int(r.get_area() / 300.0), 25)
	for i in count * 3:
		if count <= 0:
			break
		var p := Vector2(rng.randf_range(r.position.x, r.end.x), rng.randf_range(r.position.y, r.end.y))
		if Geometry2D.is_point_in_polygon(p, poly) and _post_clear_of_roads(p):
			var s := rng.randf_range(0.8, 1.3)
			out.append(Transform3D(Basis.from_scale(Vector3(s, s, s)), Vector3(p.x, 1.2 * s, p.y)))
			count -= 1


func _add_multimesh(parent: Node3D, mesh: Mesh, xforms: Array[Transform3D], shadows: bool) -> void:
	if xforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	if not shadows:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mmi)


## A city building (see BuildingKit), plus collision triangles for its walls.
func _add_building(bd: Dictionary, kit: BuildingKit.Out, streets: Dictionary, faces: PackedVector3Array) -> void:
	var poly := _pts(bd["p"])
	var n := poly.size()
	if n < 3:
		return
	var h := float(bd["h"])
	var centre := Vector2.ZERO
	for p in poly:
		centre += p / n
	var opts: Dictionary = _shop_doors.get(_building_key(poly), {})
	BuildingKit.add(poly, h, int(bd["c"]), str(bd.get("t", "")), BuildingKit.nearest_street(streets, centre), kit,
		opts.duplicate())
	for i in n:
		var p0 := poly[i]
		var p1 := poly[(i + 1) % n]
		if p0.distance_to(p1) < 0.05:
			continue
		var a := Vector3(p0.x, 0, p0.y)
		var b := Vector3(p1.x, 0, p1.y)
		faces.append_array(PackedVector3Array([a, b, Vector3(p1.x, h, p1.y), a, Vector3(p1.x, h, p1.y), Vector3(p0.x, h, p0.y)]))


## Generated sari-sari store: little stall with an awning facing the road.
func _add_stall_prop(root: Node3D, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var pos := Vector3(float(s["x"]), 0, float(s["z"]))
	var front := Vector3(float(s.get("fx", 0.0)), 0, float(s.get("fz", 1.0))).normalized()
	var lot := Node3D.new()
	lot.transform = _lot_transform(pos - front * 1.0, front)
	root.add_child(lot)
	if s.get("seven", false):
		_build_seven(lot)
		_solid_box(lot, Vector3(0, 1.45, 0.9), Vector3(3.4, 2.9, 1.2))
		return
	var water := bool(s.get("water", false))
	var awning := Color("#3a86ff") if water else Color(["#e63946", "#2a9d8f", "#f4a261", "#3a86ff", "#ffbe0b"][rng.randi() % 5])
	LowPoly.box(lot, Vector3(2.4, 1.0, 0.9), Color("#5a4632"), Vector3(0, 0.5, 0.6))        # counter
	var aw := LowPoly.box(lot, Vector3(2.8, 0.08, 1.4), awning, Vector3(0, 2.4, 0.1))       # awning
	aw.rotation.x = 0.22
	LowPoly.box(lot, Vector3(0.1, 2.4, 0.1), Color("#6b5b4b"), Vector3(-1.3, 1.2, -0.5))
	LowPoly.box(lot, Vector3(0.1, 2.4, 0.1), Color("#6b5b4b"), Vector3(1.3, 1.2, -0.5))
	LowPoly.box(lot, Vector3(1.8, 0.5, 0.06), Color("#1d6fd6") if water else Color("#d62828"), Vector3(0, 2.85, -0.3))
	if water:   # blue water jugs on the counter
		for i in 3:
			LowPoly.box(lot, Vector3(0.3, 0.42, 0.3), Color("#7fc8f8"), Vector3(-0.6 + i * 0.6, 1.21, 0.6))
	var sign := LowPoly.label(lot, "WATER REFILLING\nMalimpyo nga tubig" if water else "SARI-SARI STORE\nBuy here",
		Vector3(0, 3.45, -0.3), 0.3)
	sign.modulate = Color("#bde0fe") if water else Color("#ffe066")
	sign.visibility_range_end = 60.0
	MeshMerger.merge(lot, [], 250.0)
	# solid: the counter and the two posts (people and you walk around it, not through it)
	_solid_box(lot, Vector3(0, 0.5, 0.6), Vector3(2.4, 1.0, 0.9))
	_solid_box(lot, Vector3(-1.3, 1.2, -0.5), Vector3(0.14, 2.4, 0.14))
	_solid_box(lot, Vector3(1.3, 1.2, -0.5), Vector3(0.14, 2.4, 0.14))


## A solid box (collision only) inside a lot, in the lot's own coordinates.
func _solid_box(lot: Node3D, center: Vector3, size: Vector3) -> void:
	var body: StaticBody3D = lot.get_node_or_null("Solid")
	if body == null:
		body = StaticBody3D.new()
		body.name = "Solid"
		lot.add_child(body)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = center
	body.add_child(cs)


## A 6/Seven convenience store (a made-up brand in its own purple and yellow): glass front,
## lit sign, shelves inside. You buy from it like from any sari-sari store.
func _build_seven(lot: Node3D) -> void:
	var purple := Color("#4b2a8a")
	var yellow := Color("#ffd23f")
	var white := Color("#f4f1ea")
	LowPoly.box(lot, Vector3(3.4, 2.9, 1.2), white, Vector3(0, 1.45, 0.9))            # the shop
	LowPoly.box(lot, Vector3(3.55, 0.12, 1.45), purple, Vector3(0, 2.96, 0.85))       # roof
	LowPoly.box(lot, Vector3(3.45, 0.68, 0.14), purple, Vector3(0, 2.5, 0.26))        # sign band
	LowPoly.box(lot, Vector3(3.45, 0.09, 0.16), yellow, Vector3(0, 2.13, 0.25))
	LowPoly.box(lot, Vector3(2.0, 1.8, 0.06), Color("#9fd4e8"), Vector3(-0.55, 1.1, 0.29))   # window
	for row in 3:   # goods on the shelves behind the glass
		for i in 8:
			var item := Color(["#e63946", "#2a9d8f", "#ffbe0b", "#3a86ff", "#f4f1de"][(row * 3 + i) % 5])
			LowPoly.box(lot, Vector3(0.16, 0.24, 0.04), item, Vector3(-1.38 + i * 0.23, 0.62 + row * 0.46, 0.25))
		LowPoly.box(lot, Vector3(1.95, 0.05, 0.1), Color("#6b6f76"), Vector3(-0.55, 0.47 + row * 0.46, 0.24))
	LowPoly.box(lot, Vector3(0.9, 1.95, 0.08), Color("#2f3a46"), Vector3(1.05, 0.98, 0.28))   # door
	LowPoly.box(lot, Vector3(0.07, 0.5, 0.06), yellow, Vector3(0.72, 1.0, 0.22))
	for sign_text: Array in [["6/SEVEN", Vector3(0, 2.55, 0.17), 0.52, yellow], ["Bukas 24 oras", Vector3(0, 3.28, 0.2), 0.24, white]]:
		var l := LowPoly.label(lot, sign_text[0], sign_text[1], sign_text[2])
		l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		l.rotation.y = PI   # the front of a lot faces -Z
		l.modulate = sign_text[3]
		l.visibility_range_end = 90.0
	MeshMerger.merge(lot, [], 250.0)


## Transform for building things at a place: origin at `door`,
## local -Z points to the road (front), local +Z goes back into the lot.
func _lot_transform(door: Vector3, front: Vector3) -> Transform3D:
	var side := Vector3(-front.z, 0, front.x)
	return Transform3D(Basis(side, Vector3.UP, -front), door)


# --- Game places (home, shop, school, gas, clinics) -------------------------------------

func _build_places() -> void:
	var body := StaticBody3D.new()
	add_child(body)
	for p in places:
		var lot := Node3D.new()
		lot.transform = _lot_transform(p["door"], p["front"])
		add_child(lot)
		match str(p["type"]):
			"home":
				_kit_place(lot, body, Vector3(8.5, 5.6, 7.0), 5.0, {"style": "house", "roof": "hip",
					"wall": Color("#ffd6a5"), "roof_color": Color("#b5652b")})
				for sx: float in [-1.0, 1.0]:
					var fence_pos := Vector3(sx * 3.4, 0.5, 0.6)
					LowPoly.box(lot, Vector3(4.6, 1.0, 0.15), Color("#e9e4d8"), fence_pos)
					_add_box_collider(body, lot, fence_pos, Vector3(4.6, 1.0, 0.15))
				_facade_sign(lot, p["name"], Vector3(0, 2.55, 1.5), Vector2(2.0, 0.42), Color("#6b4226"), 0.2)
			"repair_shop":
				_kit_place(lot, body, Vector3(7.0, 3.4, 4.0), 5.0, {"style": "garage", "roof": "flat",
					"wall": Color("#176960")})
				LowPoly.box(lot, Vector3(7.4, 0.25, 2.5), Color("#e9ad42"), Vector3(0, 3.0, 2.2))
				_facade_sign(lot, p["name"], Vector3(0, 3.35, 1.0), Vector2(5.0, 0.6), Color("#25323a"), 0.3)
			"motor_shop":
				_kit_place(lot, body, Vector3(11.0, 4.5, 9.0), 5.5, {"style": "showroom", "roof": "flat",
					"wall": Color("#3d8bd9")})
				_facade_sign(lot, p["name"], Vector3(0, 3.75, 1.0), Vector2(9.0, 0.9), Color("#ffd166"), 0.5)
			"driving_school":
				_place_box(lot, body, Vector3(10.0, 4.0, 6.0), Vector3(-12.0, 0, 4.0), Color("#7bc96f"), Color("#3d6fa0"))
				var pave := MeshInstance3D.new()
				var disc := CylinderMesh.new()
				disc.top_radius = 21.0
				disc.bottom_radius = 21.0
				disc.height = 0.1
				disc.radial_segments = 24
				disc.rings = 0
				pave.mesh = disc
				pave.material_override = LowPoly.mat(Color("#8d9399"))
				pave.position = Vector3(0, 0.05, 22.0)
				lot.add_child(pave)
				LowPoly.label(lot, p["name"], Vector3(-12.0, 6.5, 4.0), 1.1)
				_build_cones(get_school_yard_center())
			"gas_station":
				_build_gas_station(lot, body)
				LowPoly.label(lot, "Gas Station", Vector3(0, 7.2, 3.0), 0.9)
			"sari_sari", "karinderya":
				# the building is part of the city chunk: only its name on the signboard here
				var l := LowPoly.label(lot, str(p["name"]).to_upper(), Vector3(0, 3.27, 1.24), 0.34)
				l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
				l.rotation.y = PI
				l.modulate = Color("#25323a")
				l.visibility_range_end = 120.0
			"clinic":
				LowPoly.box(lot, Vector3(0.2, 3.0, 0.2), Color("#dddddd"), Vector3(1.5, 1.5, 0.3))
				LowPoly.box(lot, Vector3(1.0, 0.3, 0.1), Color("#e63946"), Vector3(1.5, 3.1, 0.3))
				LowPoly.box(lot, Vector3(0.3, 1.0, 0.1), Color("#e63946"), Vector3(1.5, 3.1, 0.3))
				LowPoly.label(lot, p["name"], Vector3(1.5, 4.4, 0.3), 0.6)
		MeshMerger.merge(lot, [lot.get_node_or_null("Kit")], 600.0)   # performance: one mesh per place


## A game place built with the same low-poly kit as the city, its front wall facing the road
## (local -Z) and its door at the place's door point (local x = 0).
## size = width, height, depth; mid_z = how far back the middle of the house sits.
func _kit_place(lot: Node3D, body: StaticBody3D, size: Vector3, mid_z: float, opts: Dictionary) -> void:
	var z0 := mid_z - size.z * 0.5
	var z1 := mid_z + size.z * 0.5
	var hw := size.x * 0.5
	var poly := PackedVector2Array([Vector2(-hw, z0), Vector2(hw, z0), Vector2(hw, z1), Vector2(-hw, z1)])
	var out := BuildingKit.Out.new()
	opts["front"] = 0
	opts["door_at"] = hw
	BuildingKit.add(poly, size.y, 0, "", Vector2(INF, INF), out, opts)
	var kit := Node3D.new()
	kit.name = "Kit"
	lot.add_child(kit)
	for pair: Array in [[out.wall, _mat_wall, true], [out.detail, _mat_wall, false], [out.glass, _mat_glass, false]]:
		var mb: MeshBuilder = pair[0]
		if mb.is_empty():
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mb.commit(pair[1])
		if not pair[2]:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 600.0
		kit.add_child(mi)
	_add_box_collider(body, lot, Vector3(0, size.y * 0.5, mid_z), size)


## A name board fixed on a wall (instead of a name floating in the sky).
func _facade_sign(lot: Node3D, text: String, at: Vector3, board: Vector2, color: Color, font: float) -> void:
	LowPoly.box(lot, Vector3(board.x, board.y, 0.1), color, at + Vector3(0, 0, -0.08))
	var l := LowPoly.label(lot, text, at + Vector3(0, 0, -0.15), font)
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	l.rotation.y = PI   # the front of a lot faces -Z
	l.modulate = Color("#25323a") if color.get_luminance() > 0.6 else Color("#fff6e0")
	l.visibility_range_end = 120.0


func _place_box(lot: Node3D, body: StaticBody3D, size: Vector3, pos: Vector3, wall: Color, roof: Color) -> void:
	var center := pos + Vector3(0, size.y * 0.5, 0)
	LowPoly.box(lot, size, wall, center)
	LowPoly.box(lot, Vector3(size.x + 0.6, 0.2, size.z + 0.6), roof, pos + Vector3(0, size.y + 0.1, 0))
	_add_box_collider(body, lot, center, size)


func _add_box_collider(body: StaticBody3D, lot: Node3D, local_pos: Vector3, size: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.transform = lot.transform * Transform3D(Basis.IDENTITY, local_pos)
	body.add_child(cs)


func _build_gas_station(lot: Node3D, body: StaticBody3D) -> void:
	for px: float in [-4.0, 4.0]:
		for pz: float in [-2.6, 2.6]:
			var pc := Vector3(px, 2.3, pz)
			LowPoly.box(lot, Vector3(0.4, 4.6, 0.4), Color("#f5f5f5"), pc)
			_add_box_collider(body, lot, pc, Vector3(0.4, 4.6, 0.4))
	LowPoly.box(lot, Vector3(10.5, 0.6, 7.5), Color("#f5f5f5"), Vector3(0, 4.9, 0))
	LowPoly.box(lot, Vector3(10.6, 0.25, 7.6), Color("#e63946"), Vector3(0, 4.6, 0))
	for px: float in [-1.8, 1.8]:
		var pump := Vector3(px, 0.75, 0)
		LowPoly.box(lot, Vector3(0.7, 1.5, 0.5), Color("#e63946"), pump)
		_add_box_collider(body, lot, pump, Vector3(0.7, 1.5, 0.5))
	LowPoly.box(lot, Vector3(11.0, 0.08, 9.0), Color("#a9adb1"), Vector3(0, 0.04, 0))


func _build_cones(c: Vector3) -> void:
	var mm_x: Array[Transform3D] = []
	for ring: float in [1.0, 0.55]:
		var count := 22 if ring > 0.9 else 12
		for i in count:
			var a := TAU * i / count
			mm_x.append(Transform3D(Basis.IDENTITY, c + Vector3(cos(a) * 15.0 * ring, 0.35, sin(a) * 9.0 * ring)))
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.22
	cone.height = 0.7
	cone.radial_segments = 7
	cone.rings = 0
	cone.material = LowPoly.mat(Color("#ff7b1c"))
	_add_multimesh(self, cone, mm_x, false)


# --- Landmarks (hand-made, stylized) ---------------------------------------------------------

func _build_landmarks() -> void:
	var body := StaticBody3D.new()
	add_child(body)
	for lm in landmarks:
		var pos := Vector3(float(lm["x"]), 0, float(lm["z"]))
		var node := Node3D.new()
		node.position = pos
		add_child(node)
		match str(lm["id"]):
			"cathedral":
				_cathedral(node, body)
			"plaza":
				_plaza(node)
			"capitol":
				_capitol(node, body)
			_:
				pass
		MeshMerger.merge(node)   # performance: one mesh per landmark
		LowPoly.label(node, str(lm["name"]), Vector3(0, _landmark_label_height(str(lm["id"])), 0), 2.0)


func _landmark_label_height(id: String) -> float:
	match id:
		"cathedral":
			return 36.0
		"capitol":
			return 30.0
		"sm", "ayala":
			return 26.0
	return 12.0


## San Sebastian Cathedral: coral-stone nave with twin bell towers, facing east (the plaza).
func _cathedral(node: Node3D, body: StaticBody3D) -> void:
	node.rotation.y = -PI * 0.5   # front (-Z) faces east (+X)
	var stone := Color("#c9b79c")
	_solid(node, body, Vector3(16, 14, 38), Vector3(0, 7, 6), stone)                 # nave
	var roof := LowPoly.box(node, Vector3(17, 1.0, 39), Color("#8c3b2f"), Vector3(0, 14.5, 6))
	roof.scale = Vector3(1, 1, 1)
	for sx: float in [-6.0, 6.0]:
		_solid(node, body, Vector3(6, 26, 6), Vector3(sx, 13, -14), stone.darkened(0.08))   # towers
		var spire := LowPoly.cylinder(node, 3.6, 6.0, Color("#6e6a63"), Vector3(sx, 29, -14), 4)
		spire.rotation.y = PI * 0.25
		(spire.mesh as CylinderMesh).top_radius = 0.0
		LowPoly.box(node, Vector3(0.3, 2.2, 0.3), Color("#d9c27a"), Vector3(sx, 33, -14))      # cross
		LowPoly.box(node, Vector3(1.2, 0.3, 0.3), Color("#d9c27a"), Vector3(sx, 33.4, -14))
	LowPoly.box(node, Vector3(4, 7, 0.3), Color("#5a3e2b"), Vector3(0, 3.5, -13.1))          # main door
	LowPoly.cylinder(node, 1.6, 0.3, Color("#e8dcc4"), Vector3(0, 11, -13.2), 12).rotation.x = PI * 0.5   # rose window


## Public Plaza: bandstand (kiosk) with a dome and some trees.
func _plaza(node: Node3D) -> void:
	LowPoly.cylinder(node, 7.0, 0.6, Color("#d9d4c7"), Vector3(0, 0.3, 0), 8)
	for i in 8:
		var a := TAU * i / 8.0
		LowPoly.box(node, Vector3(0.4, 4.5, 0.4), Color("#f4f1de"), Vector3(cos(a) * 5.5, 2.8, sin(a) * 5.5))
	var dome := LowPoly.cylinder(node, 6.4, 3.0, Color("#4f7a4a"), Vector3(0, 6.6, 0), 8)
	(dome.mesh as CylinderMesh).top_radius = 1.0
	LowPoly.cylinder(node, 0.8, 1.6, Color("#f4f1de"), Vector3(0, 8.9, 0), 8)


## Provincial Capitol: neoclassical building with columns and a dome, facing the lagoon (north).
func _capitol(node: Node3D, body: StaticBody3D) -> void:
	var cream := Color("#efe6d2")
	_solid(node, body, Vector3(64, 16, 22), Vector3(0, 8, 0), cream)
	LowPoly.box(node, Vector3(66, 1.2, 24), Color("#d8ccb2"), Vector3(0, 16.6, 0))
	_solid(node, body, Vector3(20, 6, 22), Vector3(0, 20, 0), cream)
	LowPoly.cylinder(node, 7.5, 6.0, Color("#d8ccb2"), Vector3(0, 26, 0), 12)
	var dome := LowPoly.cylinder(node, 7.0, 5.0, Color("#b9c4c9"), Vector3(0, 31.5, 0), 12)
	(dome.mesh as CylinderMesh).top_radius = 2.0
	for i in 8:
		LowPoly.cylinder(node, 0.7, 14.0, Color.WHITE, Vector3(-10.5 + i * 3.0, 7.5, -12.5), 8)
	var pediment := LowPoly.box(node, Vector3(26, 3.0, 2.0), cream, Vector3(0, 16.5, -12.5))
	pediment.scale = Vector3(1, 1, 1)
	LowPoly.box(node, Vector3(24, 1.2, 6), Color("#d8ccb2"), Vector3(0, 0.6, -15.5))   # front steps


func _solid(node: Node3D, body: StaticBody3D, size: Vector3, pos: Vector3, color: Color) -> void:
	LowPoly.box(node, size, color, pos)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.transform = node.transform * Transform3D(Basis.IDENTITY, pos)
	body.add_child(cs)
