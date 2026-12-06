class_name Traffic
extends Node3D
## Keeps AI vehicles and pedestrians around the player, and runs traffic lights.
## - Vehicles spawn 55-220 m away on random roads and are removed past 280 m.
## - How many depends on the graphics setting, rush hour (more) and late night (fewer).
## - Traffic lights at the junctions of main roads (a main road meeting any other road),
##   never closer than LIGHT_SPACING to each other (the busiest junctions win).
##   The two crossing directions take turns: 10 s green, 3 s yellow, 1 s all-red, so a red
##   light is a 15-second wait (right turn on red is still allowed).

signal vehicle_cut_off(vehicle: TrafficVehicle)
signal vehicles_crashed(a: TrafficVehicle, b: TrafficVehicle)
signal npc_red_light_violation(vehicle: TrafficVehicle, signal_id: int, position: Vector3)

const LAYER_TRAFFIC := 8
const SPAWN_MIN := 55.0
const SPAWN_MAX := 220.0
const DESPAWN := 280.0
const LIGHT_RADIUS := 220.0
const LIGHT_SPACING := 90.0    # meters between traffic lights (at least)
const GREEN := 10.0            # seconds of green per direction
const YELLOW := 3.0
const ALL_RED := 1.0           # both directions red for a moment
const CYCLE := (GREEN + YELLOW + ALL_RED) * 2.0   # 28 s

var world: GameWorld
var player: Player
var motor: Motorcycle
var pedestrians: Pedestrians
var enabled := true
var speed_scale := 1.0                    # rain (set by CityDay)
var count_scale := 1.0                    # heavy traffic / festival
var slow_zones: Array[Dictionary] = []    # {"pos", "radius"}: NPCs crawl inside
## A moving car reaching you counts as an accident (careless drivers don't brake for you).
var can_hit_player := true
var _hit_cooldown := 0.0
signal player_hit(car: TrafficVehicle)

var vehicles: Array[TrafficVehicle] = []
var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _tick := 0.0
var _crash_tick := 0.0
var _crash_sfx: AudioStreamPlayer3D
var _signals := {}           # point id -> true for every traffic light (picked once at the start)
var _light_nodes := {}       # point id -> {"node": Node3D, "heads": Array}
var _mat_off: StandardMaterial3D
var _mats_on: Array[StandardMaterial3D] = []


func setup(p_world: GameWorld, p_player: Player, p_motor: Motorcycle) -> void:
	world = p_world
	player = p_player
	motor = p_motor
	_rng.randomize()
	VehicleModels.prewarm()                    # build vehicle templates now (not while riding)
	CharacterModel.prewarm(16, 90.0, false)    # and people templates
	_mat_off = LowPoly.mat(Color("#2a2a2a"))
	_crash_sfx = AudioStreamPlayer3D.new()
	_crash_sfx.bus = "SFX"
	_crash_sfx.unit_size = 15.0
	add_child(_crash_sfx)
	for c: String in ["#ff3b30", "#ffcc00", "#34c759"]:
		_mats_on.append(LowPoly.glow(Color(c), 3.0))
	_pick_signals()


## Choose the traffic light crossings for the whole city (once).
## A junction qualifies if a main road runs through it (2+ main pieces) and 3+ roads meet.
## Then the busiest ones are kept, skipping any closer than LIGHT_SPACING to one already kept.
func _pick_signals() -> void:
	var g := world.road_graph
	var major_ends := {}   # point id -> how many main-road pieces meet there
	for seg: Dictionary in g.segments:
		if seg.get("major", false):
			for k: String in ["a", "b"]:
				var id := int(seg[k])
				major_ends[id] = int(major_ends.get(id, 0)) + 1
	var candidates: Array = []
	for id: int in major_ends:
		if int(major_ends[id]) >= 2 and g.degree(id) >= 3:
			var widest := 0.0
			for n in g.neighbors(id):
				widest = maxf(widest, g.road_width(id, n))
			candidates.append([int(major_ends[id]) * 100.0 + g.degree(id) * 10.0 + widest, id])
	candidates.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var grid := {}   # Vector2i cell -> Array of kept positions
	for c: Array in candidates:
		var id: int = c[1]
		var p := g.get_point(id)
		var cell := Vector2i(floori(p.x / LIGHT_SPACING), floori(p.z / LIGHT_SPACING))
		var too_close := false
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				for q: Vector3 in grid.get(cell + Vector2i(dx, dz), []):
					if q.distance_to(p) < LIGHT_SPACING:
						too_close = true
						break
				if too_close:
					break
			if too_close:
				break
		if too_close:
			continue
		_signals[id] = true
		if not grid.has(cell):
			grid[cell] = []
		(grid[cell] as Array).append(p)


## Target number of vehicles right now.
func target_count() -> int:
	var base := {"low": 20, "medium": 40, "high": 60}.get(Settings.graphics, 40) as int
	var h := GameState.hour_of_day()
	var mult := 1.0
	if Economy.is_surge(h):
		mult = 1.4
	elif h >= 21.0 or h < 5.0:
		mult = 0.45
	return int(base * mult * count_scale)


## How fast NPC drivers go here (1.0 = normal).
func speed_scale_at(p: Vector3) -> float:
	for z in slow_zones:
		var c: Vector3 = z["pos"]
		if Vector2(p.x - c.x, p.z - c.z).length() < float(z["radius"]):
			return speed_scale * Economy.JAM_TRAFFIC_SPEED
	return speed_scale


func player_pos() -> Vector3:
	return motor.global_position if player.state == Player.State.RIDING else player.global_position


func _physics_process(delta: float) -> void:
	if world == null:
		return
	_clock += delta
	_crash_tick -= delta
	if _crash_tick <= 0.0:
		_crash_tick = 0.1
		_check_vehicle_crashes()
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 0.25
	var center := player_pos()
	# remove far vehicles
	for v in vehicles.duplicate():
		if not is_instance_valid(v):
			vehicles.erase(v)
		elif v.global_position.distance_to(center) > DESPAWN and not v.stopped_for_rage:
			vehicles.erase(v)
			v.queue_free()
	# spawn new ones
	if enabled:
		var want := target_count()
		for i in 3:
			if vehicles.size() >= want:
				break
			_spawn_one(center)
	_update_lights(center)


func _spawn_one(center: Vector3) -> void:
	var g := world.road_graph
	var ids := g.point_ids_near(center, SPAWN_MAX)
	if ids.is_empty():
		return
	for attempt in 6:
		var a: int = ids[_rng.randi() % ids.size()]
		var nb := g.neighbors(a)
		if nb.is_empty():
			continue
		var b: int = nb[_rng.randi() % nb.size()]
		var fraction := _rng.randf_range(0.0, 0.85)
		var lane := _rng.randi() % g.lanes(a, b)
		var spawn_pos := TrafficVehicle.lane_position(g, a, b, fraction, lane)
		var distance := spawn_pos.distance_to(Vector3(center.x, 0, center.z))
		if distance < SPAWN_MIN or distance > SPAWN_MAX or _occupied(spawn_pos, 14.0):
			continue
		var v := TrafficVehicle.new()
		v.lane = lane
		v.owner_id = _rng.randi() | 1   # the driver: the one with the key
		add_child(v)
		v.setup(self, _rng, a, b, fraction)
		v.cut_off.connect(func() -> void: vehicle_cut_off.emit(v))
		vehicles.append(v)
		return


## NPC vehicles that overlap while moving crash into each other.
func _check_vehicle_crashes() -> void:
	var n := vehicles.size()
	for i in n:
		var a := vehicles[i]
		if not is_instance_valid(a) or a.crash_time > 0.0:
			continue
		for j in range(i + 1, n):
			var b := vehicles[j]
			if not is_instance_valid(b) or b.crash_time > 0.0:
				continue
			var rel := b.global_position - a.global_position
			if rel.length() > (a.length + b.length) * 0.5:
				continue
			# overlapping boxes? check along both vehicles' sides (rough but cheap)
			var fa := a.forward()
			var ra := Vector3(-fa.z, 0, fa.x)
			if absf(rel.dot(fa)) > (a.length + b.box.x) * 0.45 or absf(rel.dot(ra)) > (a.box.x + b.length) * 0.45:
				continue
			var closing := (a.forward() * a.speed - b.forward() * b.speed).length()
			if closing < 2.0:
				continue
			var dir := rel.normalized()
			a.crash(-dir * closing * 0.35, randf_range(-1.5, 1.5))
			b.crash(dir * closing * 0.35, randf_range(-1.5, 1.5))
			vehicles_crashed.emit(a, b)


func play_crash(where: Vector3) -> void:
	_crash_sfx.global_position = where
	_crash_sfx.stream = Sfx.crash()
	_crash_sfx.play()


func _occupied(p: Vector3, r: float) -> bool:
	for v in vehicles:
		if is_instance_valid(v) and v.global_position.distance_to(p) < r:
			return true
	return false


## Distance to the nearest thing in front of `v` in its lane (vehicles, you, people).
func gap_ahead(v: TrafficVehicle, max_d: float) -> float:
	var f := v.forward()
	var right := Vector3(-f.z, 0, f.x)
	var p := v.global_position
	var best := max_d
	for o in vehicles:
		if o == v or not is_instance_valid(o):
			continue
		var rel := o.global_position - p
		var along := rel.dot(f)
		if along <= 0.0 or along > max_d + o.length:
			continue
		if absf(rel.dot(right)) > 1.8:
			continue
		if v.careless and absf(o.forward().dot(f)) < 0.5:
			continue   # careless driver doesn't see crossing traffic...
		best = minf(best, along - (v.length + o.length) * 0.5)
	var pp := player_pos() - p
	var pa := pp.dot(f)
	if pa > 0.0 and pa < max_d + 2.0 and absf(pp.dot(right)) < 1.7 and not (v.careless and can_hit_player):
		best = minf(best, pa - v.length * 0.5 - 1.0)
	if pedestrians != null:
		best = minf(best, pedestrians.gap_ahead(p, f, right, v.length, max_d))
	return best


## Is lane `shift` meters to the side of `v` free to move into (nothing beside or just ahead)?
func lane_free(v: TrafficVehicle, shift: float) -> bool:
	var f := v.forward()
	var right := Vector3(-f.z, 0, f.x)
	var p := v.global_position + right * shift
	for o in vehicles:
		if o == v or not is_instance_valid(o):
			continue
		var rel := o.global_position - p
		if absf(rel.dot(right)) > 1.6:
			continue
		var along := rel.dot(f)
		if along > -(v.length + 4.0) and along < v.length + 10.0:
			return false
	var pp := player_pos() - p
	return absf(pp.dot(right)) > 1.6 or absf(pp.dot(f)) > v.length + 6.0


## Distance to the nearest zebra crossing ahead of `v` that someone is on (or waiting at),
## on this road piece or the next one. `max_d` = nothing there.
func crossing_gap(v: TrafficVehicle, max_d: float) -> float:
	var g := world.road_graph
	if g.crossings.is_empty():
		return max_d
	var best := max_d
	var f := v.forward()
	for cr in g.crossings_near(v.global_position, max_d + 4.0):
		if int(cr["users"]) <= 0:
			continue
		var rel: Vector3 = cr["pos"] - v.global_position
		var along := rel.dot(f)
		if along < v.length * 0.5 + 0.3 or along > max_d:
			continue   # (already rolling over it: keep going and clear it)
		# on our road (the crossing runs across our way), not a side street
		var cross_dir: Vector3 = cr["along"]
		if absf(cross_dir.dot(f)) < 0.7:
			continue
		if absf(rel.dot(Vector3(-f.z, 0, f.x))) > float(cr["half"]) + 1.0:
			continue
		best = minf(best, along - 1.6)
	return best


## Called by each car after it moves: did its front reach you?
func check_hit_player(v: TrafficVehicle) -> void:
	if not can_hit_player or v.speed < 2.5 or Time.get_ticks_msec() < _hit_cooldown:
		return
	var f := v.forward()
	var rel := player_pos() - v.global_position
	var along := rel.dot(f)
	if absf(rel.y) > 1.5 or along <= 0.0 or along > v.length * 0.5 + 0.55:
		return
	if absf(rel.dot(Vector3(-f.z, 0, f.x))) > v.box.x * 0.5 + 0.35:
		return
	_hit_cooldown = Time.get_ticks_msec() + 4000.0
	player_hit.emit(v)


func report_red_light_violation(v: TrafficVehicle, signal_id: int, pos: Vector3) -> void:
	npc_red_light_violation.emit(v, signal_id, pos)


func player_in_front_of(v: TrafficVehicle, dist: float) -> bool:
	var f := v.forward()
	var rel := player_pos() - v.global_position
	var along := rel.dot(f)
	return along > 0.0 and along < dist + v.length * 0.5 and absf(rel.dot(Vector3(-f.z, 0, f.x))) < 2.0


# --- Traffic lights -----------------------------------------------------------------

func is_signal(id: int) -> bool:
	return _signals.has(id)


## How many traffic lights the city has (for tests / debugging).
func signal_count() -> int:
	return _signals.size()


## Which of the two directions an approach (coming from `from_id`) belongs to.
func _group(id: int, from_id: int) -> int:
	var g := world.road_graph
	var nb := g.neighbors(id)
	var ref := g.get_point(nb[0]) - g.get_point(id)
	var app := g.get_point(from_id) - g.get_point(id)
	var c := absf(ref.normalized().dot(app.normalized()))
	return 0 if c > 0.707 else 1


## Where this crossing is in its cycle (crossings don't all switch at the same moment).
func _cycle_time(id: int) -> float:
	return fmod(_clock + float(id % 97) / 97.0 * CYCLE, CYCLE)


## When each direction's light changes within the 28 s cycle:
##   direction 0: green 0-10, yellow 10-13, red 13-28
##   direction 1: red 0-14, green 14-24, yellow 24-27, red 27-28
func _changes(group: int) -> Array:
	var half := GREEN + YELLOW + ALL_RED
	if group == 0:
		return [[GREEN, 0], [GREEN + YELLOW, 1], [CYCLE, 2]]
	return [[half, 2], [half + GREEN, 0], [half + GREEN + YELLOW, 1], [CYCLE, 2]]


## 0 = green, 1 = yellow, 2 = red, for traffic coming into `id` from `from_id`.
func light_state(id: int, from_id: int) -> int:
	var t := _cycle_time(id)
	for c: Array in _changes(_group(id, from_id)):
		if t < float(c[0]):
			return int(c[1])
	return 2


## Seconds until this approach's light changes color (for the countdown timers).
func light_time_left(id: int, from_id: int) -> float:
	var t := _cycle_time(id)
	var list := _changes(_group(id, from_id))
	for i in list.size():
		if t < float(list[i][0]):
			# red at the end of the cycle continues into the next cycle's red (group 1)
			if i == list.size() - 1 and int(list[i][1]) == int(list[0][1]):
				return float(list[i][0]) - t + float(list[0][0])
			return float(list[i][0]) - t
	return 0.0


## The traffic light you're riding toward (within 60 m ahead), for the HUD.
## Returns {} or {"state": 0/1/2, "secs": float, "dist": float}.
func upcoming_light(pos: Vector3, forward: Vector3) -> Dictionary:
	var g := world.road_graph
	var best := {}
	var best_d := 60.0
	for id in g.point_ids_near(pos, 60.0):
		if not is_signal(id):
			continue
		var rel := g.get_point(id) - Vector3(pos.x, 0, pos.z)
		var along := rel.dot(forward)
		if along < 2.0 or along > best_d or absf(rel.dot(Vector3(-forward.z, 0, forward.x))) > 10.0:
			continue
		# which road are we coming in on? the neighbor most behind us
		var from := -1
		var best_dot := -2.0
		for n in g.neighbors(id):
			var dot := (g.get_point(id) - g.get_point(n)).normalized().dot(forward)
			if dot > best_dot:
				best_dot = dot
				from = n
		if from == -1:
			continue
		best_d = along
		best = {"state": light_state(id, from), "secs": light_time_left(id, from), "dist": along}
	return best


func must_stop_at(id: int, from_id: int) -> bool:
	# Player enforcement treats yellow as caution and permits right turns on red.
	return is_signal(id) and light_state(id, from_id) == 2


## Build light posts near you, remove far ones, and update their colors.
func _update_lights(center: Vector3) -> void:
	var g := world.road_graph
	var near := {}
	for id in g.point_ids_near(center, LIGHT_RADIUS):
		if is_signal(id):
			near[id] = true
			if not _light_nodes.has(id):
				_light_nodes[id] = _build_light(id)
	for id: int in _light_nodes.keys():
		if not near.has(id):
			(_light_nodes[id]["node"] as Node3D).queue_free()
			_light_nodes.erase(id)
	for id: int in _light_nodes:
		for head: Dictionary in _light_nodes[id]["heads"]:
			var state := light_state(id, int(head["from"]))
			var lamps: Array = head["lamps"]
			for i in 3:
				(lamps[i] as MeshInstance3D).material_override = _mats_on[i] if i == [2, 1, 0][state] else _mat_off
			# countdown timer above the light
			var timer: Label3D = head["timer"]
			timer.text = str(ceili(light_time_left(id, int(head["from"]))))
			timer.modulate = [Color("#34c759"), Color("#ffcc00"), Color("#ff3b30")][state]


func _signal_post_position(id: int, from_id: int, occupied: Array[Vector3]) -> Vector3:
	var preferred := _curb_position(id, from_id, occupied, 1.0)
	if preferred.is_finite():
		return preferred
	# Divided and skewed junctions can surround the near corner with asphalt. Use the
	# closest clear adjoining curb and keep the head facing its original approach.
	var best := Vector3.INF
	var best_distance := INF
	var junction := world.road_graph.get_point(id)
	for arm in world.road_graph.neighbors(id):
		for side: float in [-1.0, 1.0]:
			var candidate := _curb_position(id, arm, occupied, side)
			if candidate.is_finite() and candidate.distance_squared_to(junction) < best_distance:
				best_distance = candidate.distance_squared_to(junction)
				best = candidate
	return best


## Follow the curb across short links so a bend near the intersection is handled correctly.
func _curb_position(id: int, from_id: int, occupied: Array[Vector3], side: float) -> Vector3:
	var g := world.road_graph
	var remaining := 32.0
	var setback := 2.0
	while remaining > 0.0:
		var start := g.get_point(id)
		var segment := g.get_point(from_id) - start
		var length := segment.length()
		if length < 0.01:
			break
		var back := segment / length
		var right := Vector3(back.z, 0.0, -back.x)
		var half_width := g.road_width(id, from_id) * 0.5
		while setback <= minf(remaining, length):
			for inset: float in [0.95, 1.5]:
				var pos := start + back * setback + right * side * (half_width + inset)
				if world._post_clear_of_roads(Vector2(pos.x, pos.z)):
					var spaced := true
					for other in occupied:
						if pos.distance_squared_to(other) < 1.5 * 1.5:
							spaced = false
							break
					if spaced:
						return pos
			setback += 1.0
		var next := g.neighbors(from_id)
		if next.size() != 2:
			break
		var previous := id
		id = from_id
		from_id = next[0] if next[1] == previous else next[1]
		remaining -= length
		setback = maxf(0.0, setback - length)
	return Vector3.INF


## Place each signal on its approach's curb, facing the incoming drivers.
func _build_light(id: int) -> Dictionary:
	var g := world.road_graph
	var node := Node3D.new()
	add_child(node)
	var heads: Array = []
	var occupied: Array[Vector3] = []
	var p := g.get_point(id)
	for from_id in g.neighbors(id):
		var d := (p - g.get_point(from_id)).normalized()   # direction traffic travels
		var pos := _signal_post_position(id, from_id, occupied)
		if not pos.is_finite():
			continue
		occupied.append(pos)
		var pole := Node3D.new()
		node.add_child(pole)
		# pole's -Z (where the lamps are) points back at the drivers coming in
		pole.transform = Transform3D(Basis(Vector3.UP, atan2(d.x, d.z)), pos)
		LowPoly.box(pole, Vector3(0.14, 4.2, 0.14), Color("#3b3b3b"), Vector3(0, 2.1, 0))
		LowPoly.box(pole, Vector3(0.4, 1.1, 0.3), Color("#1f1f1f"), Vector3(0, 4.5, 0.1))
		var lamps: Array = []
		for i in 3:
			lamps.append(LowPoly.box(pole, Vector3(0.24, 0.24, 0.06), Color.BLACK, Vector3(0, 4.85 - i * 0.34, -0.06)))
		MeshMerger.merge(pole, lamps)   # performance: pole + housing in one mesh
		# countdown seconds above the light, readable ONLY by the lane it controls
		# (no billboard, one-sided: other directions don't see a confusing second number)
		var timer := Label3D.new()
		timer.position = Vector3(0, 5.45, -0.05)
		timer.rotation.y = PI           # Turn the label's front toward the incoming approach
		timer.double_sided = false
		timer.font_size = 64
		timer.pixel_size = 0.008
		timer.outline_size = 14
		timer.outline_modulate = Color(0, 0, 0, 0.9)
		pole.add_child(timer)
		# small sign under the light: you may turn right even on red (with care)
		var sign := Label3D.new()
		sign.position = Vector3(0, 3.6, -0.1)
		sign.rotation.y = PI
		sign.double_sided = false
		sign.text = "RIGHT TURN
ANYTIME"
		sign.font_size = 28
		sign.pixel_size = 0.006
		sign.outline_size = 8
		sign.modulate = Color("#f4f1de")
		sign.outline_modulate = Color("#1d3557")
		pole.add_child(sign)
		heads.append({"from": from_id, "lamps": lamps, "timer": timer})
	return {"node": node, "heads": heads}
