class_name Pedestrians
extends Node3D
## The people of the city. Each one lives behind a front door (a home in the loaded part of the
## city) and has a job that decides when they are out: day workers, students, vendors, night
## shifters, party-goers, homebodies (config/world_rules.gd). They also get hungry, thirsty and
## sleepy, and walk to a stall to eat or drink, or home to sleep.
##  - They step OUT of their door when their day starts and walk back IN when it ends: nobody
##    pops up or vanishes in front of you. (Only far away AND out of the camera's view are people
##    tidied away, for speed.)
##  - At night the streets are quiet: only night shifters (going to / from work) and party-goers
##    (hanging out at stores, karinderyas and the plaza) are around.
## A city without doors (the small test city) falls back to people walking out of view.

var world: GameWorld
var traffic: Traffic   # (also: who stops for people at crossings)
var people: Array[Pedestrian] = []
var enabled := true
var combat: Combat
var _rng := RandomNumberGenerator.new()
var _tick := 0.0
var _think := 0
var _street_fight_timer := 60.0
var _out := {}           # resident id -> Pedestrian on the street now (one of each person)
var _went_in := {}       # resident id -> game hour they walked in (stay in a while)


func setup(p_world: GameWorld, p_traffic: Traffic) -> void:
	world = p_world
	traffic = p_traffic
	traffic.pedestrians = self
	_rng.randomize()


## How many people should be out right now (quality setting x how busy this hour is).
func target_count() -> int:
	var base := {"low": 8, "medium": 16, "high": 26}.get(Settings.graphics, 16) as int
	return maxi(2, int(round(base * WorldRules.street_life(GameState.hour_of_day()))))


func _physics_process(delta: float) -> void:
	if world == null:
		return
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 0.5
	var hours := 0.5 * Settings.game_minutes_per_second() / 60.0
	var center := traffic.player_pos()
	var cam := get_viewport().get_camera_3d()
	_think = (_think + 1) % 4
	for i in range(people.size() - 1, -1, -1):
		var p := people[i]
		if not is_instance_valid(p):
			people.remove_at(i)
			continue
		var d := p.global_position.distance_to(center)
		var seen := cam != null and d < 260.0 and cam.is_position_in_frustum(p.global_position + Vector3.UP)
		if p.entered or d > WorldRules.NPC_DESPAWN_HARD or (d > WorldRules.NPC_DESPAWN_FAR and not seen):
			_remove(p)
			continue
		_needs(p, hours)
		if i % 4 == _think:
			_decide(p)
	if not enabled:
		return
	_maybe_street_fight(center)
	for i in 2:
		if people.size() >= target_count():
			break
		_spawn_one(center, cam)


func _remove(p: Pedestrian) -> void:
	people.erase(p)
	var id := int(p.resident.get("id", 0))
	if id != 0:
		_out.erase(id)
		if p.entered and p.goal == "home":
			_went_in[id] = GameState.time_hours
	p.queue_free()


# --- Who lives here --------------------------------------------------------------

## The person living behind `door` (always the same for the same door).
static func resident_for(door: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(door["id"])
	var r := rng.randf()
	var job := "day_worker"
	for k: String in WorldRules.OCCUPATIONS:
		r -= float(WorldRules.OCCUPATIONS[k]["weight"])
		if r <= 0.0:
			job = k
			break
	return {"id": int(door["id"]), "home": int(door["id"]), "home_pos": door["pos"], "job": job,
		"female": rng.randf() < 0.5, "seed": rng.randi()}


static func is_out_time(job: String, hour: float) -> bool:
	for w: Array in WorldRules.OCCUPATIONS.get(job, {}).get("out", []):
		if WorldRules.in_window(hour, w):
			return true
	return false


static func is_sleep_time(job: String, hour: float) -> bool:
	var w: Array = WorldRules.OCCUPATIONS.get(job, {}).get("sleep", [22.0, 5.5])
	return WorldRules.in_window(hour, w)


# --- Spawning ----------------------------------------------------------------------

func _spawn_one(center: Vector3, cam: Camera3D) -> void:
	var g := world.road_graph
	if g.point_count() == 0:
		return
	var h := GameState.hour_of_day()
	var doors := world.doors_near(center, WorldRules.NPC_SPAWN_MAX)
	var rich_out := people.any(func(o: Pedestrian) -> bool: return is_instance_valid(o) and o.is_billionaire)
	if doors.is_empty() or (not rich_out and _rng.randf() < Economy.BILLIONAIRE_WALKING_CHANCE):
		_spawn_on_sidewalk(center, cam)
		return
	for attempt in 8:
		var door: Dictionary = doors[_rng.randi() % doors.size()]
		var at: Vector3 = door["pos"]
		if at.distance_to(Vector3(center.x, 0, center.z)) < WorldRules.NPC_SPAWN_MIN:
			continue
		var res := resident_for(door)
		var id := int(res["id"])
		if _out.has(id) or not is_out_time(str(res["job"]), h):
			continue
		if _went_in.has(id) and GameState.time_hours - float(_went_in[id]) < 2.0:
			continue
		var p := _make_person(res)
		p.step_out_of(at)
		return


## The person comes out with full-ish needs that depend on the hour (just ate breakfast...).
func _make_person(res: Dictionary) -> Pedestrian:
	var p := Pedestrian.new()
	p.resident = res
	p.traffic = traffic
	add_child(p)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(res["seed"])   # the same face and clothes every time they come out
	var g := world.road_graph
	var piece := g.nearest_piece(res["home_pos"])
	p.setup(g, rng, int(piece["a"]), int(piece["b"]))
	p.hunger = _rng.randf_range(40.0, 95.0)
	p.thirst = _rng.randf_range(35.0, 95.0)
	p.sleep = _rng.randf_range(45.0, 100.0)
	people.append(p)
	_out[int(res["id"])] = p
	return p


## No doors here (test city) or the rich man's walk: someone appears on a sidewalk out of view.
func _spawn_on_sidewalk(center: Vector3, cam: Camera3D) -> void:
	var g := world.road_graph
	var ids := g.point_ids_near(center, WorldRules.NPC_SPAWN_MAX)
	if ids.is_empty():
		return
	for attempt in 5:
		var a: int = ids[_rng.randi() % ids.size()]
		var pa := g.get_point(a)
		if pa.distance_to(Vector3(center.x, 0, center.z)) < WorldRules.NPC_SPAWN_MIN:
			continue
		if cam != null and cam.is_position_in_frustum(pa + Vector3.UP) and pa.distance_to(center) < 120.0:
			continue   # never pop up in front of you
		var nb := g.neighbors(a)
		if nb.is_empty():
			continue
		var p := Pedestrian.new()
		p.traffic = traffic
		p.resident = {"id": 0, "job": ["day_worker", "vendor", "student"][_rng.randi() % 3]}
		add_child(p)
		# now and then the billionaire is out for a walk (never two of him)
		var rich := _rng.randf() < Economy.BILLIONAIRE_WALKING_CHANCE \
				and not people.any(func(o: Pedestrian) -> bool: return is_instance_valid(o) and o.is_billionaire)
		p.setup(g, _rng, a, nb[_rng.randi() % nb.size()], rich)
		people.append(p)
		return


# --- Their day -------------------------------------------------------------------------

func _needs(p: Pedestrian, hours: float) -> void:
	if p.idle_kind == "":
		p.hunger = maxf(0.0, p.hunger - WorldRules.NPC_HUNGER_PER_HOUR * hours)
		p.thirst = maxf(0.0, p.thirst - WorldRules.NPC_THIRST_PER_HOUR * hours)
	p.sleep = maxf(0.0, p.sleep - WorldRules.NPC_SLEEP_PER_HOUR * hours)


## What to do next: go home when their time out is over (or they're sleepy), otherwise eat,
## drink, hang out (party-goers at night) or drop by somewhere.
func _decide(p: Pedestrian) -> void:
	if p.knocked > 0.0 or p.chatting or p.entered or p.is_billionaire or p.resident.is_empty():
		return
	if p.goal == "home" or p.goal == "leave":
		return
	var job := str(p.resident.get("job", "day_worker"))
	var h := GameState.hour_of_day()
	var home_pos: Variant = p.resident.get("home_pos", null)
	if not is_out_time(job, h) or is_sleep_time(job, h) or p.sleep < WorldRules.NPC_SLEEPY_AT:
		if p.idle_kind == "eat" or p.idle_kind == "drink":
			return   # finish the meal first
		p.clear_goal()
		if home_pos == null or not p.go_to(home_pos, "home"):
			p.goal = "leave"   # lives far away: just walks off (tidied away out of view)
		return
	if p.is_busy():
		return
	var here := p.global_position
	if p.hunger < WorldRules.NPC_HUNGRY_AT:
		var spot := _nearest(food_spots(), here, WorldRules.NPC_SEARCH_RADIUS)
		if spot != Vector3.INF and p.go_to(spot, "eat"):
			return
	if p.thirst < WorldRules.NPC_THIRSTY_AT:
		var spot := _nearest(drink_spots(), here, WorldRules.NPC_SEARCH_RADIUS)
		if spot != Vector3.INF and p.go_to(spot, "drink"):
			return
	if job == "party_goer" and (h >= 19.5 or h < 3.0):
		var spots := hangouts().filter(func(s: Vector3) -> bool: return s.distance_to(here) < 400.0)
		if not spots.is_empty() and p.go_to(spots[_rng.randi() % spots.size()], "party"):
			return
	if _rng.randf() < 0.08:
		var doors := world.doors_near(here, 120.0)
		if not doors.is_empty():
			var d: Dictionary = doors[_rng.randi() % doors.size()]
			if int(d["id"]) != int(p.resident.get("id", 0)):
				p.go_to(d["pos"], "visit")   # drops by a friend's / an office (walks in)


## Where people buy food: sari-sari stores and karinderyas.
func food_spots() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for s in world.food_stalls:
		if not world.water_stations.has(s):
			out.append(s)
	for p in world.places:
		if str(p["type"]) in ["karinderya", "sari_sari"]:
			out.append(p["door"])
	return out


## Where people get a drink: water refilling stations, 6/Seven stores and sari-sari stores.
func drink_spots() -> Array[Vector3]:
	var out: Array[Vector3] = []
	out.append_array(world.water_stations)
	out.append_array(world.food_stalls)
	return out


## Night hangouts: 6/Seven, karinderyas, the plaza.
func hangouts() -> Array[Vector3]:
	var out: Array[Vector3] = []
	out.append_array(world.seven_stores)
	for p in world.places:
		if str(p["type"]) in ["karinderya", "mall"]:
			out.append(p["door"])
	var lms: Variant = world.get("landmarks")
	if lms is Array:
		for lm: Dictionary in lms:
			if str(lm.get("id", "")) in ["plaza", "lagoon"]:
				out.append(world.road_graph.nearest_road_point(Vector3(float(lm["x"]), 0, float(lm["z"]))))
	if out.is_empty():
		out.append_array(world.food_stalls)
	return out


static func _nearest(spots: Array[Vector3], p: Vector3, radius: float) -> Vector3:
	var best := Vector3.INF
	var best_d := radius
	for s in spots:
		var d := Vector2(s.x - p.x, s.z - p.z).length()
		if d < best_d:
			best_d = d
			best = s
	return best


## Someone (an owner) is out on the street right now? (or null)
func person(resident_id: int) -> Pedestrian:
	var p: Variant = _out.get(resident_id, null)
	return p if p != null and is_instance_valid(p) else null


## Every minute or two, two people near you (but not right next to you) start a fight.
func _maybe_street_fight(center: Vector3) -> void:
	_street_fight_timer -= 0.5
	if _street_fight_timer > 0.0 or combat == null or not GameState.story_done:
		return
	_street_fight_timer = _rng.randf_range(60.0, 140.0)
	for a in people:
		if not is_instance_valid(a) or a.dead or a.entered or a.global_position.distance_to(center) > 80.0:
			continue
		for b in people:
			if b != a and is_instance_valid(b) and not b.dead and not b.entered \
					and b.global_position.distance_to(a.global_position) < 15.0:
				combat.start_street_fight(a, b)
				return


## For vehicles: distance to the nearest person standing in front of them in their lane.
func gap_ahead(p: Vector3, f: Vector3, right: Vector3, length: float, max_d: float) -> float:
	var best := max_d
	for person_ in people:
		if not is_instance_valid(person_) or person_.entered:
			continue
		var rel := person_.global_position - p
		var along := rel.dot(f)
		if along <= 0.0 or along > max_d:
			continue
		if absf(rel.dot(right)) > 1.5:
			continue
		best = minf(best, along - length * 0.5 - 0.8)
	return best
