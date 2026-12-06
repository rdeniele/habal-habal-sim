class_name RoadGraph
extends RefCounted
## The road network as points (intersections / bends) connected by road segments.
## Used by the GPS (shortest route) and the minimap (drawing roads).
## The test city builds a grid; the real Bacolod map (Milestone 6) will build it from OSM.

const CELL := 100.0   # spatial grid cell (meters) for fast "what's near me" lookups

var _astar := AStar3D.new()
var _points: Array[Vector3] = []
## Each segment: {"a": id, "b": id, "width": meters, "major": bool, "lanes": lanes per side}
var segments: Array[Dictionary] = []
var _seg_grid: Dictionary = {}     # Vector2i cell -> Array[int] segment indexes
var _point_grid: Dictionary = {}   # Vector2i cell -> Array[int] point ids
var _width := {}                   # "a_b" (smaller id first) -> road width
var _major_points := {}            # point id -> true if a major road touches it
var _penalized: Array[int] = []    # points the GPS currently tries to avoid
var _lanes := {}                   # "a_b" -> lanes per side (see RoadRules)
## Zebra crossings (see build_crossings): {"pos", "along" (road direction), "half" (half the road
## width), "a", "b" (the road piece it is on), "users" (people on it or about to step on)}
var crossings: Array[Dictionary] = []
var _crossing_grid := {}           # Vector2i cell -> Array[int] crossing indexes
var _piece_crossings := {}         # "a_b" -> Array[int] crossing indexes on that road piece


func add_point(pos: Vector3) -> int:
	var id := _points.size()
	_points.append(Vector3(pos.x, 0, pos.z))
	_astar.add_point(id, _points[id])
	var cell := _cell_of(_points[id])
	if not _point_grid.has(cell):
		_point_grid[cell] = []
	(_point_grid[cell] as Array).append(id)
	return id


func add_road(a: int, b: int, width: float, major: bool = false, lanes: int = -1) -> void:
	_astar.connect_points(a, b, true)
	if lanes < 1:
		lanes = RoadRules.lanes_per_side("", width)
	var idx := segments.size()
	segments.append({"a": a, "b": b, "width": width, "major": major, "lanes": lanes})
	_width[_key(a, b)] = width
	_lanes[_key(a, b)] = lanes
	if major:
		_major_points[a] = true
		_major_points[b] = true
	# register the segment in every grid cell it passes through
	var pa := _points[a]
	var pb := _points[b]
	var steps := maxi(1, int(pa.distance_to(pb) / (CELL * 0.5)))
	var seen := {}
	for i in steps + 1:
		var cell := _cell_of(pa.lerp(pb, float(i) / steps))
		if seen.has(cell):
			continue
		seen[cell] = true
		if not _seg_grid.has(cell):
			_seg_grid[cell] = []
		(_seg_grid[cell] as Array).append(idx)


func _cell_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.z / CELL))


## Indexes of road segments within about `radius` of `center`.
func segments_near(center: Vector3, radius: float) -> Array[int]:
	var out: Array[int] = []
	var seen := {}
	var c := _cell_of(center)
	var r := ceili(radius / CELL)
	for x in range(c.x - r, c.x + r + 1):
		for z in range(c.y - r, c.y + r + 1):
			for idx: int in _seg_grid.get(Vector2i(x, z), []):
				if not seen.has(idx):
					seen[idx] = true
					out.append(idx)
	return out


## Road points within `radius` of `center`.
func points_near(center: Vector3, radius: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var c := _cell_of(center)
	var r := ceili(radius / CELL)
	for x in range(c.x - r, c.x + r + 1):
		for z in range(c.y - r, c.y + r + 1):
			for id: int in _point_grid.get(Vector2i(x, z), []):
				if _points[id].distance_to(Vector3(center.x, 0, center.z)) <= radius:
					out.append(_points[id])
	return out


func point_count() -> int:
	return _points.size()


# --- Helpers for traffic and pedestrians ------------------------------------------

static func _key(a: int, b: int) -> String:
	return "%d_%d" % [mini(a, b), maxi(a, b)]


## Points connected to `id` by a road.
func neighbors(id: int) -> PackedInt64Array:
	return _astar.get_point_connections(id)


func degree(id: int) -> int:
	return _astar.get_point_connections(id).size()


func road_width(a: int, b: int) -> float:
	return float(_width.get(_key(a, b), 6.0))


## Lanes per side on the road piece a-b.
func lanes(a: int, b: int) -> int:
	return int(_lanes.get(_key(a, b), 1))


## Road point ids from `a` to `b` along the roads (empty if there's no way).
func id_path(a: int, b: int) -> PackedInt64Array:
	return _astar.get_id_path(a, b)


## The road point nearest to `p` (or -1).
func nearest_point_id(p: Vector3) -> int:
	if _points.is_empty():
		return -1
	return _astar.get_closest_point(Vector3(p.x, 0, p.z))


func is_major_point(id: int) -> bool:
	return _major_points.has(id)


## Ids of road points within `radius` of `center`.
func point_ids_near(center: Vector3, radius: float) -> Array[int]:
	var out: Array[int] = []
	var c := _cell_of(center)
	var r := ceili(radius / CELL)
	var flat := Vector3(center.x, 0, center.z)
	for x in range(c.x - r, c.x + r + 1):
		for z in range(c.y - r, c.y + r + 1):
			for id: int in _point_grid.get(Vector2i(x, z), []):
				if _points[id].distance_to(flat) <= radius:
					out.append(id)
	return out


func get_point(id: int) -> Vector3:
	return _points[id]


func segment_ends(seg: Dictionary) -> Array[Vector3]:
	return [_points[int(seg["a"])], _points[int(seg["b"])]]


## Make the GPS avoid roads near `center` (flood, roadworks...). 1.0 = normal.
func add_penalty(center: Vector3, radius: float, weight: float) -> void:
	for id in point_ids_near(center, radius):
		_astar.set_point_weight_scale(id, maxf(weight, 1.0))
		_penalized.append(id)


func clear_penalties() -> void:
	for id in _penalized:
		_astar.set_point_weight_scale(id, 1.0)
	_penalized.clear()


## Route length where penalized roads count as longer.
func _cost(path: PackedVector3Array, ids: PackedInt64Array) -> float:
	var total := _length(path)
	for i in range(1, ids.size()):
		var extra := _astar.get_point_weight_scale(ids[i]) - 1.0
		total += _points[ids[i - 1]].distance_to(_points[ids[i]]) * extra
	return total


## Shortest route along roads from `from` to `to` (both any world positions).
## Returns the list of points to follow, starting at `from` and ending at `to`.
func route(from: Vector3, to: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	if segments.is_empty():
		out.append(from)
		out.append(to)
		return out
	var s_seg := _nearest_segment(from)
	var e_seg := _nearest_segment(to)
	var best_len := INF
	var best_path := PackedVector3Array()
	# Try both ends of the start road and both ends of the end road; keep the shortest.
	for sa: int in [int(s_seg["a"]), int(s_seg["b"])]:
		for eb: int in [int(e_seg["a"]), int(e_seg["b"])]:
			var ids := _astar.get_id_path(sa, eb)
			if ids.is_empty():
				continue
			var path := PackedVector3Array()
			path.append(_project(from, s_seg))
			for id in ids:
				path.append(_points[id])
			path.append(_project(to, e_seg))
			# Skip a first/last point that would make us double back along the same road.
			path = _trim_backtrack(path)
			var length := _cost(path, ids)
			if length < best_len:
				best_len = length
				best_path = path
	out.append(from)
	out.append_array(best_path)
	out.append(to)
	return out


static func path_length(path: PackedVector3Array) -> float:
	return _length(path)


func _nearest_segment(p: Vector3) -> Dictionary:
	var best: Dictionary = segments[0]
	var best_d := INF
	var candidates := segments_near(p, CELL)
	if candidates.is_empty():
		candidates = segments_near(p, CELL * 6.0)
	for idx in candidates:
		var seg: Dictionary = segments[idx]
		var d := p.distance_squared_to(_project(p, seg))
		if d < best_d:
			best_d = d
			best = seg
	return best


## The road piece nearest to `p`: {"a", "b", "t" (meters from a), "pos" (closest spot)} or {}.
func nearest_piece(p: Vector3) -> Dictionary:
	if segments.is_empty():
		return {}
	var seg := _nearest_segment(p)
	var spot := _project(p, seg)
	var a := int(seg["a"])
	return {"a": a, "b": int(seg["b"]), "t": _points[a].distance_to(spot), "pos": spot}


## The closest spot on any road to `p` (e.g. where a map pin should go).
func nearest_road_point(p: Vector3) -> Vector3:
	if segments.is_empty():
		return Vector3(p.x, 0, p.z)
	return _project(p, _nearest_segment(p))


## Closest point on a road segment to `p` (on the ground).
func _project(p: Vector3, seg: Dictionary) -> Vector3:
	var a := _points[int(seg["a"])]
	var b := _points[int(seg["b"])]
	var flat := Vector3(p.x, 0, p.z)
	var ab := b - a
	var t := clampf((flat - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	return a + ab * t


static func _trim_backtrack(path: PackedVector3Array) -> PackedVector3Array:
	# If start -> node1 -> node2 goes back the way it came, drop node1 (same for the end).
	if path.size() >= 3 and _is_backtrack(path[0], path[1], path[2]):
		path.remove_at(1)
	var n := path.size()
	if n >= 3 and _is_backtrack(path[n - 1], path[n - 2], path[n - 3]):
		path.remove_at(n - 2)
	return path


static func _is_backtrack(p0: Vector3, p1: Vector3, p2: Vector3) -> bool:
	var d1 := (p1 - p0)
	var d2 := (p2 - p1)
	if d1.length() < 0.5 or d2.length() < 0.5:
		return false
	return d1.normalized().dot(d2.normalized()) < -0.9


static func _length(path: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		total += path[i - 1].distance_to(path[i])
	return total


# --- Zebra crossings ------------------------------------------------------------

## How far from an intersection point its corners (and crossings) are: past the widest road.
func corner_setback(id: int) -> float:
	var nb := neighbors(id)
	if nb.size() < 3:
		return 0.0
	var widest := 0.0
	for n in nb:
		widest = maxf(widest, road_width(id, n))
	return widest * 0.5 + 1.6


## Paint a zebra crossing on every road at every intersection (3+ roads meet), a little back
## from the middle, and one in the middle of the block next to each `key_points` spot (schools,
## malls, markets, plazas). Pedestrians cross roads only at these.
func build_crossings(key_points: Array = []) -> void:
	crossings.clear()
	_crossing_grid.clear()
	_piece_crossings.clear()
	for id in _points.size():
		var nb := neighbors(id)
		if nb.size() < 3:
			continue
		var back := corner_setback(id) + 0.6
		for n in nb:
			var w := road_width(id, n)
			if w < 5.0:
				continue   # driveways / tiny service roads: no paint
			var p := _points[id]
			var q := _points[n]
			var length := p.distance_to(q)
			if length < 2.5:
				continue
			var dir := (q - p) / length
			_add_crossing(p + dir * minf(back, length * 0.6), dir, w, id, n)
	for kp: Vector3 in key_points:
		if segments.is_empty():
			break
		var seg := _nearest_segment(kp)
		if seg.is_empty():
			continue
		var a := int(seg["a"])
		var b := int(seg["b"])
		var spot := _project(kp, seg)
		var pa := _points[a]
		var pb := _points[b]
		var length := pa.distance_to(pb)
		if length < 12.0 or float(seg["width"]) < 5.0:
			continue
		var t := clampf((spot - pa).length(), 6.0, length - 6.0)
		var dir := (pb - pa) / length
		var mid := pa + dir * t
		if not crossings_near(mid, 10.0).is_empty():
			continue
		_add_crossing(mid, dir, float(seg["width"]), a, b)


func _add_crossing(pos: Vector3, along: Vector3, width: float, a: int, b: int) -> void:
	var idx := crossings.size()
	crossings.append({"pos": pos, "along": along, "half": width * 0.5, "a": a, "b": b, "users": 0, "idx": idx})
	var cell := _cell_of(pos)
	if not _crossing_grid.has(cell):
		_crossing_grid[cell] = []
	(_crossing_grid[cell] as Array).append(idx)
	var key := _key(a, b)
	if not _piece_crossings.has(key):
		_piece_crossings[key] = []
	(_piece_crossings[key] as Array).append(idx)


## Crossings within `radius` of `p`.
func crossings_near(p: Vector3, radius: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var c := _cell_of(p)
	var r := ceili(radius / CELL)
	for x in range(c.x - r, c.x + r + 1):
		for z in range(c.y - r, c.y + r + 1):
			for idx: int in _crossing_grid.get(Vector2i(x, z), []):
				var cr: Dictionary = crossings[idx]
				if (cr["pos"] as Vector3).distance_to(Vector3(p.x, 0, p.z)) <= radius:
					out.append(cr)
	return out


## Crossings on the road piece a-b.
func crossings_on(a: int, b: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for idx: int in _piece_crossings.get(_key(a, b), []):
		out.append(crossings[idx])
	return out


## The crossing on the road from intersection `id` toward `n` (or {}).
func crossing_at(id: int, n: int) -> Dictionary:
	for cr in crossings_on(id, n):
		var p := _points[id]
		if (cr["pos"] as Vector3).distance_to(p) < (cr["pos"] as Vector3).distance_to(_points[n]):
			return cr
	return {}
