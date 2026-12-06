class_name DebugView
extends Node3D
## F3: see the city's hidden helpers around you.
##   green   = where people walk (the sidewalk network)
##   yellow  = zebra crossings (orange while someone is on it)
##   magenta = front doors people go in and out of
##   cyan    = where each person is walking next
##   red     = colliders (walls, stalls, cars, people) within RANGE meters

const RANGE := 60.0
const MAX_LINES := 12000       # stop adding lines past this (keeps it fast)
const REFRESH := 0.25

var game: Node
var _mesh := ImmediateMesh.new()
var _inst: MeshInstance3D
var _t := 0.0
var _lines := 0
var _query := PhysicsShapeQueryParameters3D.new()
var _shape_lines := {}         # Shape3D -> PackedVector3Array (pairs), cached


func setup(p_game: Node) -> void:
	game = p_game
	_inst = MeshInstance3D.new()
	_inst.mesh = _mesh
	_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_inst.material_override = mat
	add_child(_inst)
	var sphere := SphereShape3D.new()
	sphere.radius = RANGE
	_query.shape = sphere
	_query.collide_with_areas = false
	_query.collision_mask = 0xFFFFFFFF
	visible = false


func toggle() -> void:
	visible = not visible
	_mesh.clear_surfaces()
	_t = 0.0
	if game != null and game.get("hud") != null:
		game.hud.show_toast("Debug view %s  (F3)" % ("ON: green walkways, yellow crossings, cyan paths, red colliders" if visible else "OFF"), 2.5)


func _process(delta: float) -> void:
	if not visible or game == null:
		return
	_t -= delta
	if _t > 0.0:
		return
	_t = REFRESH
	_rebuild()


func _rebuild() -> void:
	_mesh.clear_surfaces()
	_lines = 0
	var me: Vector3 = game.call("_player_pos")
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var world: GameWorld = game.get("world")
	if world != null:
		_walkways(world, me)
		_crossings(world, me)
		_doors(world, me)
	_paths(me)
	_colliders(me)
	if _lines == 0:   # an empty surface is an error: add one invisible line
		_line(me, me, Color(0, 0, 0, 0))
	_mesh.surface_end()


func _line(a: Vector3, b: Vector3, c: Color) -> void:
	if _lines >= MAX_LINES:
		return
	_lines += 1
	_mesh.surface_set_color(c)
	_mesh.surface_add_vertex(a)
	_mesh.surface_set_color(c)
	_mesh.surface_add_vertex(b)


func _walkways(world: GameWorld, me: Vector3) -> void:
	var rg := world.road_graph
	var up := Vector3(0, 0.12, 0)
	for idx: int in rg.segments_near(me, RANGE):
		var seg: Dictionary = rg.segments[idx]
		var ends := rg.segment_ends(seg)
		var d := ends[1] - ends[0]
		if d.length() < 0.01:
			continue
		var right := Vector3(-d.z, 0, d.x).normalized()
		var off := float(seg["width"]) * 0.5 + Pedestrian.SIDEWALK
		for s: float in [-1.0, 1.0]:
			_line(ends[0] + right * off * s + up, ends[1] + right * off * s + up, Color(0.3, 1.0, 0.4, 0.9))


func _crossings(world: GameWorld, me: Vector3) -> void:
	var up := Vector3(0, 0.15, 0)
	for cr: Dictionary in world.road_graph.crossings_near(me, RANGE):
		var along: Vector3 = cr["along"]
		var across := Vector3(-along.z, 0, along.x).normalized()
		var half := float(cr["half"]) + Pedestrian.SIDEWALK
		var p: Vector3 = cr["pos"]
		var c := Color(1.0, 0.55, 0.1) if int(cr["users"]) > 0 else Color(1.0, 0.95, 0.2)
		var w := along.normalized() * 1.2
		_line(p - across * half + up - w, p + across * half + up - w, c)
		_line(p - across * half + up + w, p + across * half + up + w, c)


func _doors(world: GameWorld, me: Vector3) -> void:
	for d: Dictionary in world.doors_near(me, RANGE):
		var p: Vector3 = d["pos"]
		_line(p, p + Vector3(0, 2.4, 0), Color(1.0, 0.3, 1.0))


func _paths(me: Vector3) -> void:
	var peds: Variant = game.get("pedestrians")
	if peds == null:
		return
	for person: Pedestrian in (peds as Pedestrians).people:
		if not is_instance_valid(person) or person.global_position.distance_to(me) > RANGE * 1.4:
			continue
		var path := person.debug_path()
		for i in range(1, path.size()):
			_line(path[i - 1] + Vector3(0, 0.3, 0), path[i] + Vector3(0, 0.3, 0), Color(0.2, 0.9, 1.0))


func _colliders(me: Vector3) -> void:
	var space := get_world_3d().direct_space_state
	_query.transform = Transform3D(Basis(), me)
	var hits := space.intersect_shape(_query, 256)
	var seen := {}
	for hit: Dictionary in hits:
		var body := hit["collider"] as CollisionObject3D
		if body == null or seen.has(body):
			continue
		seen[body] = true
		var c := Color(1.0, 0.25, 0.25, 0.85) if body is StaticBody3D else Color(1.0, 0.6, 0.6, 0.85)
		for owner_id: int in body.get_shape_owners():
			if body.is_shape_owner_disabled(owner_id):
				continue
			var xf := body.global_transform * body.shape_owner_get_transform(owner_id)
			for i in body.shape_owner_get_shape_count(owner_id):
				_shape(body.shape_owner_get_shape(owner_id, i), xf, me, c)


func _shape(shape: Shape3D, xf: Transform3D, me: Vector3, c: Color) -> void:
	if shape == null:
		return
	if _shape_lines.size() > 600:
		_shape_lines.clear()   # (city chunks come and go)
	if not _shape_lines.has(shape):
		var pts := PackedVector3Array()
		var dm := shape.get_debug_mesh()
		if dm != null:
			for s in dm.get_surface_count():
				var arr := dm.surface_get_arrays(s)
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var index: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
				if index.is_empty():
					pts.append_array(verts)
				else:
					for k in index:
						pts.append(verts[k])
		_shape_lines[shape] = pts
	var lines: PackedVector3Array = _shape_lines[shape]
	var r2 := RANGE * RANGE
	for i in range(0, lines.size() - 1, 2):
		var a := xf * lines[i]
		if Vector2(a.x - me.x, a.z - me.z).length_squared() > r2:
			continue
		_line(a, xf * lines[i + 1], c)
		if _lines >= MAX_LINES:
			return
