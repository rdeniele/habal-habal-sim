class_name Pedestrian
extends AnimatableBody3D
## Someone walking around the city. They walk on the sidewalks along the road graph and cross a
## road only at a zebra crossing (waiting at the curb until the cars stop for them). They live
## behind a front door (see Pedestrians): they step out of it, go about their day (eat, drink,
## party...) and walk back in to sleep. They never walk through walls: every step is checked
## (NpcMover) and they slide along anything in the way.
## Hit them and they fall, get up and shout.

const WALK_SPEED := 1.3
const SHOUTS := ["Hoy! Bulag ka?!", "Aray ko!", "Hinay-hinay bala!", "Ano ka?!"]
const SIDEWALK := 1.6          # meters from the road edge to where people walk
const ARRIVE := 0.35
const BODY_SECONDS := 25.0

var graph: RoadGraph
var traffic: Traffic
var model: CharacterModel
var from_id := -1
var to_id := -1
var side := 1.0               # which sidewalk (+1 right, -1 left of travel direction)
var progress := 0.0
var seg_len := 1.0
var is_billionaire := false
var knocked := 0.0            # > 0 while lying on the ground
var dead := false             # died in an accident: stays down, then is cleared away
var injury := 0.0
var chatting := false         # stopped to talk with you (see Chat)

# --- Their life (set by Pedestrians) ---
var resident := {}            # {"id", "home" (door id), "home_pos", "job"}
var hunger := 70.0
var thirst := 70.0
var sleep := 80.0
var goal := ""                # "" wander, "eat", "drink", "home", "party", "visit"
var entered := false          # walked in through a door: Pedestrians removes them
var idle_kind := ""           # what they're doing standing still: "eat", "drink", "hang"

var _phase := 0.0
var _bubble: Label3D
var _bubble_time := 0.0
var _chat_target := Vector3.ZERO
var _waypoints: Array[Dictionary] = []   # {"p": Vector3, optional "wait"/"leave": crossing, "arrive": true}
var _crossing := {}           # the crossing we stand on (or wait at): its "users" counts us
var _wait := 0.0
var _idle := 0.0
var _idle_face := Vector3.ZERO
var _goal_pos := Vector3.INF
var _route := PackedInt64Array()
var _route_i := 0
var _final := {}              # {"a", "b", "t", "side"}: the last road piece, where to leave it
var _mid_done := {}           # mid-block crossings already passed on this piece
var _squeeze := false         # something is on the sidewalk: walk along the curb instead
var _stuck := 0.0
var _last_pos := Vector3.ZERO


func setup(p_graph: RoadGraph, rng: RandomNumberGenerator, a: int, b: int, billionaire: bool = false) -> void:
	graph = p_graph
	is_billionaire = billionaire
	if billionaire:
		model = CharacterModel.make_look("billionaire", CharacterModel.billionaire_look(), 90.0, false)
	else:
		model = CharacterModel.make(rng, rng.randf() < 0.5, "", 90.0, false)   # copied from a template
	add_child(model)
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.7
	cs.shape = cap
	cs.position.y = 0.85
	add_child(cs)
	collision_layer = Traffic.LAYER_TRAFFIC
	collision_mask = 0
	sync_to_physics = false
	side = 1.0 if rng.randf() < 0.5 else -1.0
	_bubble = Label3D.new()
	_bubble.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bubble.position.y = 2.3
	_bubble.font_size = 40
	_bubble.pixel_size = 0.006
	_bubble.outline_size = 10
	_bubble.modulate = Color("#ffe066")
	_bubble.visible = false
	add_child(_bubble)
	_start(a, b, rng.randf())
	global_position = _spot(progress)
	_last_pos = global_position


## Start walking out of a front door (`door` = the spot just outside it).
func step_out_of(door: Vector3) -> void:
	var piece := graph.nearest_piece(door)
	if piece.is_empty():
		return
	var a := int(piece["a"])
	var b := int(piece["b"])
	if randf() < 0.5:
		var t := a
		a = b
		b = t
	_start(a, b)
	var pa := graph.get_point(a)
	var dir := (graph.get_point(b) - pa) / seg_len
	var right := Vector3(-dir.z, 0, dir.x)
	side = 1.0 if (door - pa).dot(right) >= 0.0 else -1.0
	progress = clampf((door - pa).dot(dir), 0.0, seg_len)
	global_position = Vector3(door.x, 0, door.z)
	_last_pos = global_position
	_waypoints = [{"p": _spot(progress)}]


func _start(a: int, b: int, frac: float = 0.0) -> void:
	from_id = a
	to_id = b
	seg_len = maxf(0.5, graph.get_point(a).distance_to(graph.get_point(b)))
	progress = seg_len * frac
	_mid_done.clear()
	_squeeze = false


func _exit_tree() -> void:
	_leave_crossing()


func _physics_process(delta: float) -> void:
	if graph == null:
		return
	if _bubble_time > 0.0:
		_bubble_time -= delta
		_bubble.visible = _bubble_time > 0.0
	if knocked > 0.0:
		_knocked_step(delta)
		return
	if chatting:
		# stand still and face the one you are talking to
		_face(_chat_target, delta)
		model.walk(_phase, 0.0)
		return
	if _idle > 0.0:
		_idle_step(delta)
		return
	if not _waypoints.is_empty():
		_follow_waypoints(delta)
	else:
		_walk_sidewalk(delta)


# --- Walking ---------------------------------------------------------------------------

## Where on the sidewalk we should be at `t` meters along this road piece.
func _spot(t: float) -> Vector3:
	var a := graph.get_point(from_id)
	var b := graph.get_point(to_id)
	var dir := (b - a) / seg_len
	var right := Vector3(-dir.z, 0, dir.x)
	var off := graph.road_width(from_id, to_id) * 0.5 + (0.55 if _squeeze else SIDEWALK)
	var pos := a + dir * clampf(t, 0.0, seg_len) + right * off * side
	return Vector3(pos.x, 0, pos.z)


## One step toward `target` (sliding along walls). Returns true when there.
func _walk_to(target: Vector3, speed: float, delta: float) -> bool:
	var to := Vector3(target.x - global_position.x, 0, target.z - global_position.z)
	if to.length() <= ARRIVE:
		return true
	var next := NpcMover.step(self, target, speed * delta, NpcMover.MASK_SOLID)
	var moved := next - global_position
	if moved.length() > 0.001:
		var yaw := atan2(-moved.x, -moved.z)
		global_transform = Transform3D(Basis(Vector3.UP, lerp_angle(global_rotation.y, yaw, 1.0 - exp(-10.0 * delta))),
			Vector3(next.x, 0, next.z))
	_phase += delta * speed * 2.6
	model.walk(_phase, 0.5 if moved.length() > speed * delta * 0.3 else 0.1)
	# blocked for a while (a parked bike, someone standing still...): squeeze past at the curb
	if moved.length() < speed * delta * 0.2:
		_stuck += delta
	else:
		_stuck = maxf(0.0, _stuck - delta)
	return false


func _walk_sidewalk(delta: float) -> void:
	var a := graph.get_point(from_id)
	var dir := (graph.get_point(to_id) - a) / seg_len
	progress = clampf((global_position - a).dot(dir), progress - 0.5, seg_len)
	# leaving the road here: walk to the door / stall
	if not _final.is_empty() and int(_final["a"]) == from_id and int(_final["b"]) == to_id \
			and progress >= float(_final["t"]) - 0.6:
		_final = {}
		_waypoints.append({"p": _goal_pos, "arrive": true})
		return
	# a zebra crossing in the middle of the block: sometimes cross over
	if goal == "":
		for cr in graph.crossings_on(from_id, to_id):
			var at := (Vector3(cr["pos"]) - a).dot(dir)
			if absf(at - progress) < 0.8 and not _mid_done.has(cr["idx"]) and graph.degree(int(cr["a"])) < 3:
				_mid_done[cr["idx"]] = true
				if randf() < WorldRules.MIDBLOCK_CROSS_CHANCE:
					_cross(cr, dir, side)
					side = -side
					return
	var end_back := graph.corner_setback(to_id)
	if progress >= seg_len - end_back - 0.3:
		_reach_corner()
		return
	if _stuck > 2.0 and not _squeeze:
		_squeeze = true
		_stuck = 0.0
	elif _stuck > 6.0:
		_stuck = 0.0
		_start(to_id, from_id, 1.0 - clampf(progress / seg_len, 0.0, 1.0))   # give up: turn around
		side = -side
		return
	_walk_to(_spot(progress + 1.2), WALK_SPEED, delta)


func _follow_waypoints(delta: float) -> void:
	var wp: Dictionary = _waypoints[0]
	if wp.has("wait") and _waiting_at(wp, delta):
		model.walk(_phase, 0.0)
		return
	var speed := WALK_SPEED * (1.35 if not _crossing.is_empty() else 1.0)   # hurry across the road
	if _walk_to(wp["p"], speed, delta) or (_stuck > 3.0 and not wp.has("leave")):
		_stuck = 0.0
		_waypoints.pop_front()
		if wp.has("leave"):
			_leave_crossing()
		if wp.get("arrive", false):
			_arrived()


## Standing at the curb: step onto the crossing once the cars have stopped (or are far).
func _waiting_at(wp: Dictionary, delta: float) -> bool:
	var cr: Dictionary = wp["wait"]
	var at: Vector3 = wp["p"]
	if Vector2(at.x - global_position.x, at.z - global_position.z).length() > ARRIVE + 0.2:
		return false   # still walking to the curb
	if _crossing.is_empty():
		_crossing = cr
		cr["users"] = int(cr["users"]) + 1   # cars see us waiting and slow down
		_wait = 0.0
	_wait += delta
	if _waypoints.size() > 1:
		_face(_waypoints[1]["p"], delta)
	if _wait < WorldRules.CROSS_WAIT_MAX and not _road_clear(cr):
		return true
	wp.erase("wait")
	return false


## No car is about to drive over the crossing.
func _road_clear(cr: Dictionary) -> bool:
	if traffic == null:
		return true
	var c: Vector3 = cr["pos"]
	for v in traffic.vehicles:
		if not is_instance_valid(v) or v.speed < 1.2:
			continue
		var rel := c - v.global_position
		if rel.length() > 22.0:
			continue
		var f := v.forward()
		var ahead := rel.dot(f)
		if ahead > -1.0 and ahead < 4.0 + v.speed * 1.2 and absf(rel.dot(Vector3(-f.z, 0, f.x))) < float(cr["half"]) + 2.0:
			return false
	return true


func _leave_crossing() -> void:
	if not _crossing.is_empty():
		_crossing["users"] = maxi(0, int(_crossing["users"]) - 1)
		_crossing = {}


## Waypoints across a crossing `cr` from our side `from_side` (relative to road direction `dir`).
func _cross(cr: Dictionary, dir: Vector3, from_side: float) -> void:
	var c: Vector3 = cr["pos"]
	var across := Vector3(-dir.z, 0, dir.x)
	var reach := float(cr["half"]) + 0.5
	_waypoints.append({"p": c + across * reach * from_side, "wait": cr})
	_waypoints.append({"p": c - across * reach * from_side, "leave": cr})


# --- Intersections -----------------------------------------------------------------------

## At the end of the road piece: pick where to go next and walk around the corner, crossing
## roads only at their zebra crossings.
func _reach_corner() -> void:
	var n := to_id
	var next := _pick_next(n)
	var new_side := _pick_side(n, from_id, next)
	_corner_path(n, from_id, side, next, new_side)
	var came := from_id
	_start(n, next)
	side = new_side
	progress = graph.corner_setback(n)
	if next == came and graph.degree(n) <= 1:
		progress = 0.0


func _pick_next(n: int) -> int:
	if not _final.is_empty() and int(_final["a"]) == n:
		_route = PackedInt64Array()
		return int(_final["b"])
	if not _route.is_empty() and _route_i < _route.size() and _route[_route_i] == n:
		_route_i += 1
		if _route_i < _route.size():
			return int(_route[_route_i])
	_route = PackedInt64Array()
	var nb := graph.neighbors(n)
	if nb.size() <= 1:
		return from_id
	var nxt := int(nb[randi() % nb.size()])
	if nxt == from_id:
		nxt = int(nb[(Array(nb).find(nxt) + 1) % nb.size()])
	return nxt


## Roads around point `n`, sorted by angle.
func _arms(n: int) -> Array:
	var p := graph.get_point(n)
	var arms := Array(graph.neighbors(n))
	arms.sort_custom(func(x: int, y: int) -> bool:
		var dx := graph.get_point(x) - p
		var dy := graph.get_point(y) - p
		return atan2(dx.z, dx.x) < atan2(dy.z, dy.x))
	return arms


## Which sidewalk to take on the next road: usually the one that needs no crossing.
func _pick_side(n: int, came: int, next: int) -> float:
	if not _final.is_empty() and int(_final["a"]) == n and int(_final["b"]) == next:
		return float(_final["side"])
	var arms := _arms(n)
	var cost_r := _crossings_between(arms, arms.find(came), -side, arms.find(next), 1.0)
	var cost_l := _crossings_between(arms, arms.find(came), -side, arms.find(next), -1.0)
	if randf() < WorldRules.JAYWALK_CHANCE:
		return 1.0 if randf() < 0.5 else -1.0
	if cost_r == cost_l:
		return 1.0 if randf() < 0.5 else -1.0
	if graph.degree(n) >= 3 and randf() < 0.25:
		return 1.0 if cost_r > cost_l else -1.0   # sometimes cross to the other side anyway
	return 1.0 if cost_r < cost_l else -1.0


## Corners around a point: each road k has two sidewalk slots, (k, -1) and (k, +1) ("+1" is on
## the side toward road k+1). Going around: slot (k,-1) -> (k,+1) crosses road k (crossing);
## (k,+1) -> (k+1,-1) is just walking around the corner.
static func _slot(i: int, lat: float) -> int:
	return 2 * i + (1 if lat > 0.0 else 0)


static func _crossings_between(arms: Array, i: int, lat_i: float, j: int, lat_j: float) -> int:
	var count := arms.size() * 2
	if i < 0 or j < 0:
		return 0
	var a := _slot(i, lat_i)
	var b := _slot(j, lat_j)
	var up := 0
	var s := a
	while s != b:
		if s % 2 == 0:
			up += 1
		s = (s + 1) % count
	var down := 0
	s = a
	while s != b:
		var prev := (s - 1 + count) % count
		if prev % 2 == 0:
			down += 1
		s = prev
	return mini(up, down)


func _corner_path(n: int, came: int, cur_side: float, next: int, new_side: float) -> void:
	var arms := _arms(n)
	var i := arms.find(came)
	var j := arms.find(next)
	if i < 0 or j < 0:
		return
	var count := arms.size() * 2
	var a := _slot(i, -cur_side)          # walking in toward n, our right is the arm's left
	var b := _slot(j, new_side)
	if a == b:
		return
	# go the way around with fewer crossings
	var up := 0
	var s := a
	while s != b:
		up += 1 if s % 2 == 0 else 0
		s = (s + 1) % count
	var down := 0
	s = a
	while s != b:
		s = (s - 1 + count) % count
		down += 1 if s % 2 == 0 else 0
	var step := 1 if up <= down else -1
	s = a
	while s != b:
		var t := (s + step + count) % count
		var k := (s if step > 0 else t) / 2   # the road between slot s and t
		if (step > 0 and s % 2 == 0) or (step < 0 and t % 2 == 0):
			_cross_arm(n, int(arms[k]), 1.0 if s % 2 == 1 else -1.0)
		_waypoints.append({"p": _corner(n, int(arms[t / 2]), 1.0 if t % 2 == 1 else -1.0)})
		s = t


## The corner spot on road `arm` at point `n`, on side `lat` of that road.
func _corner(n: int, arm: int, lat: float) -> Vector3:
	var p := graph.get_point(n)
	var u := (graph.get_point(arm) - p).normalized()
	var right := Vector3(-u.z, 0, u.x)
	var back := minf(graph.corner_setback(n), p.distance_to(graph.get_point(arm)) * 0.6)
	return p + u * back + right * lat * (graph.road_width(n, arm) * 0.5 + SIDEWALK)


## Walk across road `arm` at point `n`, from side `from_lat`: over its zebra crossing.
func _cross_arm(n: int, arm: int, from_lat: float) -> void:
	var p := graph.get_point(n)
	var u := (graph.get_point(arm) - p).normalized()
	var cr := graph.crossing_at(n, arm)
	if cr.is_empty():   # no paint here (dead end, tiny lane): cross where the corner is
		cr = {"pos": p + u * maxf(graph.corner_setback(n), 1.0), "half": graph.road_width(n, arm) * 0.5,
			"users": 0, "idx": -1}
	_waypoints.append({"p": _corner(n, arm, from_lat)})
	_cross(cr, u, from_lat)


# --- Going somewhere ------------------------------------------------------------------

## Walk to `target` (a door, a stall...) along the sidewalks. `kind` = what for.
func go_to(target: Vector3, kind: String) -> bool:
	var piece := graph.nearest_piece(target)
	if piece.is_empty():
		return false
	var a := int(piece["a"])
	var b := int(piece["b"])
	var spot0: Vector3 = piece["pos"]
	# already walking along that road piece, on the right side, before the spot: just keep going
	if (from_id == a and to_id == b) or (from_id == b and to_id == a):
		var pf := graph.get_point(from_id)
		var d := (graph.get_point(to_id) - pf) / seg_len
		var t_here := (spot0 - pf).dot(d)
		var target_side := 1.0 if (target - spot0).dot(Vector3(-d.z, 0, d.x)) >= 0.0 else -1.0
		if t_here > progress + 1.0 and target_side == side:
			_final = {"a": from_id, "b": to_id, "t": t_here, "side": side}
			_route = PackedInt64Array()
			_goal_pos = Vector3(target.x, 0, target.z)
			goal = kind
			return true
	var best := PackedInt64Array()
	var best_end := -1
	for end: int in [a, b]:
		var path := graph.id_path(to_id, end)
		if path.is_empty():
			continue
		if best_end == -1 or path.size() < best.size():
			best = path
			best_end = end
	if best_end == -1 or best.size() > 70:
		return false
	var other := b if best_end == a else a
	var pe := graph.get_point(best_end)
	var dir := (graph.get_point(other) - pe).normalized()
	var spot: Vector3 = piece["pos"]
	var right := Vector3(-dir.z, 0, dir.x)
	_final = {"a": best_end, "b": other, "t": pe.distance_to(spot),
		"side": 1.0 if (target - spot).dot(right) >= 0.0 else -1.0}
	_route = best
	_route_i = 0
	_goal_pos = Vector3(target.x, 0, target.z)
	goal = kind
	return true


## Reached the door / stall at the end of the trip.
func _arrived() -> void:
	match goal:
		"home", "visit":
			entered = true     # inside (Pedestrians removes us)
			visible = false
			collision_layer = 0
		"eat", "drink":
			idle_kind = goal
			_idle = randf_range(WorldRules.NPC_EAT_SECONDS.x, WorldRules.NPC_EAT_SECONDS.y)
			_idle_face = _goal_pos + (_goal_pos - global_position).normalized()
		"party":
			idle_kind = "hang"
			_idle = randf_range(60.0, 180.0)
			_idle_face = _goal_pos
	if not entered:
		_waypoints.append({"p": _spot(progress)})   # back to the sidewalk afterwards


func _idle_step(delta: float) -> void:
	_idle -= delta
	_face(_idle_face, delta)
	_phase += delta
	match idle_kind:
		"eat", "drink":
			model.pose_eat(fmod(_phase * 0.35, 1.0), idle_kind == "drink")
		_:
			model.walk(_phase, 0.0)
	if _idle <= 0.0:
		if idle_kind == "eat":
			hunger = randf_range(85.0, 100.0)
			thirst = minf(100.0, thirst + 15.0)
		elif idle_kind == "drink":
			thirst = randf_range(85.0, 100.0)
		idle_kind = ""
		goal = ""
		model.pose_stand()


## Stop what you're doing (a fight broke out, you need the sidewalk...).
func clear_goal() -> void:
	goal = ""
	_final = {}
	_route = PackedInt64Array()
	_idle = 0.0
	idle_kind = ""


func is_busy() -> bool:
	return goal != "" or _idle > 0.0


func _face(point: Vector3, delta: float) -> void:
	var to := point - global_position
	if Vector2(to.x, to.z).length() < 0.05:
		return
	var yaw := atan2(-to.x, -to.z)
	global_transform = Transform3D(Basis(Vector3.UP, lerp_angle(global_rotation.y, yaw, 1.0 - exp(-8.0 * delta))), global_position)


# --- Getting hit ------------------------------------------------------------------------

func _knocked_step(delta: float) -> void:
	knocked -= delta
	if dead:
		if knocked <= 0.0:
			queue_free()
		return
	if model.is_ragdoll():
		if knocked <= 0.7:   # get up where the body ended up
			var at := model.ragdoll_ground_position()
			global_position = Vector3(at.x, 0, at.z)
			model.stop_ragdoll()
			model.rotation.x = -1.45
			model.position.y = 0.18
			_waypoints = [{"p": _spot(progress)}]   # walk back to the sidewalk
		return
	var lying := knocked > 0.7
	model.rotation.x = lerpf(model.rotation.x, -1.45 if lying else 0.0, 1.0 - exp(-10.0 * delta))
	model.position.y = lerpf(model.position.y, 0.18 if lying else 0.0, 1.0 - exp(-10.0 * delta))
	if knocked <= 0.0:
		model.rotation.x = 0.0
		model.position.y = 0.0


## Hit by the motor. `push` = the motor's velocity. `lethal` = they don't get up again.
func knock(impact: float, push: Vector3 = Vector3.ZERO, lethal: bool = false) -> void:
	if knocked > 0.0:
		return
	_leave_crossing()
	_idle = 0.0
	injury = clampf(injury + impact * 18.0, 0.0, 100.0)
	model.start_ragdoll(push * 0.8 + Vector3.UP * minf(1.0 + impact * 0.25, 3.5), push * 0.25)
	if lethal:
		dead = true
		knocked = BODY_SECONDS
		collision_layer = 0   # you can't hit them again
		_bubble_time = 0.0
		_bubble.visible = false
		return
	knocked = 2.2 + minf(impact * 0.15, 1.5)
	shout(SHOUTS[randi() % SHOUTS.size()])


## Stop and turn to `toward` (a place on the map) to talk.
func start_chat(toward: Vector3) -> void:
	chatting = true
	_chat_target = toward


func end_chat() -> void:
	chatting = false


func shout(text: String) -> void:
	_bubble.text = text
	_bubble.visible = true
	_bubble_time = 3.0


## Debug view: where they are heading.
func debug_path() -> PackedVector3Array:
	var out := PackedVector3Array([global_position])
	for wp in _waypoints:
		out.append(wp["p"])
	if _waypoints.is_empty() and from_id >= 0:
		out.append(_spot(progress + 6.0))
	return out
