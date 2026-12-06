class_name TrafficVehicle
extends AnimatableBody3D
## An AI vehicle that drives along the road graph on the right side (PH drives on the right), in
## one of the road's lanes (1-3 per side, see RoadRules). It keeps its lane, moves to the right
## lane before a right turn and to the inside lane before a left turn, and changes lanes to pass
## a stopped vehicle. It slows for vehicles / you / people in front, stops for people on (or
## waiting at) a zebra crossing, stops at red lights, and slows down to turn.
## Moved by code each physics frame; the body still blocks you (you can crash into it).

signal cut_off   # had to slam the brakes because of the player
signal crashed_into(other: TrafficVehicle)   # this vehicle hit another one

const ACCEL := 3.0
const BRAKE := 8.0
const STOP_GAP := 4.5          # meters to keep behind whatever is in front
const LOOKAHEAD := 16.0
const LIGHT_STOP_DIST := 7.0   # stop this far before the intersection point

var traffic: Traffic
var graph: RoadGraph
var kind := "car"
var length := 4.0
var box := Vector3(2, 1.5, 4)   # collision box size
var max_speed := 12.0
var speed := 0.0
var from_id := -1
var to_id := -1
var progress := 0.0            # meters along the current road piece
var seg_len := 1.0
var _lane_start := Vector3.ZERO     # start of this road piece (on the middle of the road)
var _lane_direction := Vector3.FORWARD
var lane := 0                        # 0 = the curb lane (rightmost), up to lanes-1 (next to the middle)
var _lat := INF                      # how far right of the road's middle we are now (meters)
var _lane_cooldown := 0.0
## Who owns it and whether it's locked (see BreakIn). Moving vehicles are driven by their owner.
var owner_id := 0
var locked := true
var parked := false                  # standing by a house (no driver, doesn't drive off)
var heading := 0.0
var stopped_for_rage := false
var abandoned := false         # the rider ran away from a fight
var _body_mesh: MeshInstance3D
var honk_cooldown := 0.0
var careless := false          # ~1 in 10 drivers don't watch crossing traffic (crashes happen)
var runs_red_lights := false   # rare rule-breakers can be ticketed by an enforcer
var _running_red_signal := false
var _npc_ticket_time := 0.0
var crash_time := 0.0          # > 0 while recovering from a crash (stopped, knocked sideways)
var _crash_offset := Vector3.ZERO
var _crash_vel := Vector3.ZERO
var _crash_yaw := 0.0
var _crash_spin := 0.0

var _horn: AudioStreamPlayer3D
var _blocked_time := 0.0


func setup(p_traffic: Traffic, rng: RandomNumberGenerator, a: int, b: int, fraction: float = -1.0) -> void:
	traffic = p_traffic
	graph = traffic.world.road_graph
	var v := VehicleModels.random_vehicle(rng)
	_build_body(v, rng)
	_horn = AudioStreamPlayer3D.new()
	_horn.bus = "SFX"
	_horn.unit_size = 8.0
	add_child(_horn)
	_start_segment(a, b, rng.randf_range(0.0, 0.6) if fraction < 0.0 else fraction)
	speed = max_speed * 0.6
	careless = rng.randf() < 0.1
	runs_red_lights = rng.randf() < 0.025


## A vehicle standing by a house (nobody on it, locked). Not driven by traffic.
func setup_parked(p_kind: String, rng: RandomNumberGenerator, pos: Vector3, yaw: float, p_owner: int) -> void:
	parked = true
	owner_id = p_owner
	_build_body(VehicleModels.of_kind(p_kind, rng), rng)
	set_rider(false)
	heading = yaw
	global_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, 0, pos.z))


var bike_model := ""   # motorbikes: which bike model it is (scooter, sport...)


func _build_body(v: Dictionary, rng: RandomNumberGenerator) -> void:
	kind = v["kind"]
	bike_model = str(v.get("bike_model", ""))
	max_speed = float(v["speed"]) * rng.randf_range(0.85, 1.1)
	var size: Vector3 = v["size"]
	box = size
	length = size.z
	_body_mesh = v["node"]
	add_child(_body_mesh)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.position = Vector3(0, size.y * 0.5, 0)
	add_child(cs)
	collision_layer = Traffic.LAYER_TRAFFIC
	collision_mask = 0
	sync_to_physics = false


func _start_segment(a: int, b: int, frac: float = 0.0) -> void:
	from_id = a
	to_id = b
	var segment := graph.get_point(b) - graph.get_point(a)
	seg_len = maxf(0.5, segment.length())
	_lane_direction = segment / seg_len
	_lane_start = graph.get_point(a)
	lane = clampi(lane, 0, graph.lanes(a, b) - 1)
	if _lat == INF:
		_lat = lane_offset(graph, a, b, lane)
	progress = seg_len * frac
	_place()


## How far right of the road's middle the middle of lane `l` is.
static func lane_offset(g: RoadGraph, from: int, to: int, l: int) -> float:
	var lanes := g.lanes(from, to)
	var w := g.road_width(from, to)
	if lanes <= 1:
		return clampf(w * 0.25, 1.2, 3.2)
	var lane_w := RoadRules.lane_width(w, lanes)
	return w * 0.5 - (clampi(l, 0, lanes - 1) + 0.5) * lane_w


## How the person riding this looks ({} for cars: you can't see their drivers).
func rider_look() -> Dictionary:
	return _body_mesh.get_meta("rider_look", {}) if _body_mesh != null else {}


## Show or hide the rider (they get off to fight, and get back on).
func set_rider(on: bool) -> void:
	if _body_mesh == null or not _body_mesh.has_meta("bare_mesh"):
		return
	_body_mesh.mesh = _body_mesh.get_meta("full_mesh" if on else "bare_mesh")


func forward() -> Vector3:
	return Vector3(-sin(heading), 0, -cos(heading))


func _physics_process(delta: float) -> void:
	if traffic == null:
		return
	honk_cooldown = maxf(0.0, honk_cooldown - delta)
	if crash_time > 0.0:
		_crash_step(delta)
		return
	if _npc_ticket_time > 0.0:
		_npc_ticket_time -= delta
		speed = move_toward(speed, 0.0, BRAKE * delta)
		_place()
		return
	if parked:
		return
	_lane_cooldown = maxf(0.0, _lane_cooldown - delta)
	_lat = move_toward(_lat, lane_offset(graph, from_id, to_id, lane), 2.0 * delta)
	var desired := 0.0 if stopped_for_rage or abandoned else _desired_speed()
	var rate := ACCEL if desired > speed else BRAKE
	var before := speed
	speed = move_toward(speed, desired, rate * delta)
	if before - speed > BRAKE * delta * 0.9 and before > 5.0 and traffic.player_in_front_of(self, 7.0):
		cut_off.emit()
	progress += speed * delta
	while progress >= seg_len:
		progress -= seg_len
		_pick_next()
	_place()
	traffic.check_hit_player(self)


## How fast we want to go right now (obstacles, lights, turns).
func _desired_speed() -> float:
	var want := max_speed * traffic.speed_scale_at(global_position)
	# Something in front of us (another vehicle, the player, a pedestrian)?
	var gap := traffic.gap_ahead(self, LOOKAHEAD)
	if gap < LOOKAHEAD:
		want = minf(want, maxf(0.0, (gap - STOP_GAP) * 1.3))
		if gap < STOP_GAP + 1.0:
			_blocked_time += get_physics_process_delta_time()
			if _blocked_time > 2.5 and honk_cooldown <= 0.0 and traffic.player_in_front_of(self, 10.0):
				honk()
			if _blocked_time > 3.0:
				_try_pass()
		else:
			_blocked_time = 0.0
	# Someone on (or waiting at) a zebra crossing ahead: stop before the stripes.
	var cross := traffic.crossing_gap(self, LOOKAHEAD + 8.0)
	if cross < LOOKAHEAD + 8.0:
		want = minf(want, maxf(0.0, (cross - length * 0.5 - 2.0) * 1.1))
	# Red / yellow light at the end of this road piece?
	var remaining := seg_len - progress
	if remaining < 20.0 and remaining > 2.0 and traffic.must_stop_at(to_id, from_id):
		if runs_red_lights:
			_running_red_signal = true
		else:
			want = minf(want, maxf(0.0, (remaining - LIGHT_STOP_DIST) * 1.1))
	# Slow down before a sharp turn
	if remaining < 12.0 and _next_turn_sharp:
		want = minf(want, 5.0)
	return want


var _next_id := -1
var _next_turn_sharp := false


func _pick_next() -> void:
	var nxt := _next_id if _next_id != -1 else _choose_next(from_id, to_id)
	if _running_red_signal and traffic.must_stop_at(to_id, from_id):
		var incoming := (graph.get_point(to_id) - graph.get_point(from_id)).normalized()
		var outgoing := (graph.get_point(nxt) - graph.get_point(to_id)).normalized()
		var cross_y := incoming.z * outgoing.x - incoming.x * outgoing.z
		var right_turn := cross_y < -0.5 and incoming.dot(outgoing) < 0.6
		if not right_turn:
			traffic.report_red_light_violation(self, to_id, global_position)
	_running_red_signal = false
	_next_id = -1
	var before := _lat
	_start_segment(to_id, nxt)
	_lat = before
	_next_id = _choose_next(from_id, to_id)
	var d1 := (graph.get_point(to_id) - graph.get_point(from_id)).normalized()
	var d2 := (graph.get_point(_next_id) - graph.get_point(to_id)).normalized()
	_next_turn_sharp = d1.dot(d2) < 0.6
	# get in lane for the next turn: right turn = curb lane, left turn = inside lane
	var lanes := graph.lanes(from_id, to_id)
	if lanes > 1 and d1.dot(d2) < 0.7:
		var cross_y := d1.z * d2.x - d1.x * d2.z
		lane = 0 if cross_y < 0.0 else lanes - 1


## Stuck behind something: move to the next lane if it's free.
func _try_pass() -> void:
	var lanes := graph.lanes(from_id, to_id)
	if lanes <= 1 or _lane_cooldown > 0.0 or _next_turn_sharp:
		return
	_lane_cooldown = 4.0
	for l: int in [lane + 1, lane - 1]:
		if l < 0 or l >= lanes:
			continue
		var shift := lane_offset(graph, from_id, to_id, l) - _lat
		if traffic.lane_free(self, shift):
			lane = l
			_blocked_time = 0.0
			return


## Prefer going roughly straight; sometimes turn; U-turn only at dead ends.
func _choose_next(a: int, b: int) -> int:
	var options := graph.neighbors(b)
	var dir := (graph.get_point(b) - graph.get_point(a)).normalized()
	var best := a
	var best_score := -INF
	for n in options:
		if n == a and options.size() > 1:
			continue
		var d := (graph.get_point(n) - graph.get_point(b)).normalized()
		var score := dir.dot(d) + randf() * 1.2
		if score > best_score:
			best_score = score
			best = n
	return best


static func lane_position(g: RoadGraph, from: int, to: int, fraction: float, l: int = 0) -> Vector3:
	var a := g.get_point(from)
	var b := g.get_point(to)
	var dir := a.direction_to(b)
	var right := Vector3(-dir.z, 0, dir.x)
	return a.lerp(b, fraction) + right * lane_offset(g, from, to, l)


## Position on the road, offset into the right-hand lane.
func _place() -> void:
	var right := Vector3(-_lane_direction.z, 0, _lane_direction.x)
	var lat := _lat if _lat != INF else lane_offset(graph, from_id, to_id, lane)
	var pos := _lane_start + _lane_direction * progress + right * lat + _crash_offset
	var target_heading := atan2(-_lane_direction.x, -_lane_direction.z)
	heading = lerp_angle(heading, target_heading, 0.25) if speed > 0.1 else target_heading
	global_transform = Transform3D(Basis(Vector3.UP, heading + _crash_yaw), Vector3(pos.x, 0.0, pos.z))


## Hit by something: get shoved (`push` m/s) and spin (`spin` rad/s), stop for a few seconds,
## then straighten out and carry on.
func crash(push: Vector3, spin: float, seconds: float = 4.0) -> void:
	speed = 0.0
	crash_time = seconds
	_crash_vel = push
	_crash_spin = spin
	traffic.play_crash(global_position)


func _crash_step(delta: float) -> void:
	crash_time -= delta
	# slide and spin, slowing down quickly
	_crash_offset += _crash_vel * delta
	_crash_vel *= exp(-3.5 * delta)
	_crash_yaw += _crash_spin * delta
	_crash_spin *= exp(-3.0 * delta)
	# last 1.5 s: drive back into the lane
	if crash_time < 1.5:
		var k := 1.0 - exp(-3.0 * delta)
		_crash_offset = _crash_offset.lerp(Vector3.ZERO, k)
		_crash_yaw = lerpf(_crash_yaw, 0.0, k)
	if crash_time <= 0.0:
		_crash_offset = Vector3.ZERO
		_crash_yaw = 0.0
	_place()


func honk() -> void:
	if _horn == null:
		return   # (parked: nobody to honk)
	honk_cooldown = 6.0
	_horn.stream = Sfx.horn(kind)
	_horn.play()


func stop_for_npc_ticket() -> void:
	_npc_ticket_time = 3.5
