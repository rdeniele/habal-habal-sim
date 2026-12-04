class_name Challenges
extends Node
## Optional riding goals: smooth rides, clean overtakes, route efficiency, safe-riding streak and
## stunt style. Reaching a tier pays a one-time peso reward. Nothing here touches passenger
## ratings: it only watches the ride. Progress is saved in GameState.challenges.

const IDS := ["smooth", "overtake", "efficient", "streak", "stunt"]
const NAMES := {"smooth": "Smooth rides", "overtake": "Clean overtakes", "efficient": "Efficient routes",
	"streak": "Safe-riding streak", "stunt": "Stunt style"}
const HINTS := {
	"smooth": "Drop off with a calm passenger and no bumps.",
	"overtake": "Pass a moving vehicle on its left with room to spare, under 70 km/h.",
	"efficient": "Don't ride much farther than the GPS route.",
	"streak": "Rides in a row with no crash, bump or red light.",
	"stunt": "Points from the ramp truck. Never affects ratings.",
}
const TIER_NAMES := ["Bronze", "Silver", "Gold"]

var game: Node3D

var _tracking := false          # a passenger is on board and we're measuring
var _planned := 0.0             # GPS route length for this trip (m)
var _ridden := 0.0
var _incident := false          # something unsafe happened during this trip
var _last_pos := Vector3.ZERO
var _passing := {}              # vehicle id -> closest side gap while alongside
var _done := {}                 # vehicle ids already counted (or spoiled)


func setup(p_game: Node3D) -> void:
	game = p_game
	game.booking.trip_completed.connect(_on_trip_completed)
	game.police.rule_broken.connect(func(reason: String) -> void:
		if reason != "fighting":
			incident())
	var motor: Motorcycle = game.motor
	motor.crashed.connect(func(_impact: float, _normal: Vector3) -> void: incident())
	motor.hit_vehicle.connect(func(_v: Node) -> void: incident())
	motor.hit_person.connect(func(_p: Node, _impact: float) -> void: incident())
	motor.bumped.connect(func(impact: float) -> void:
		if impact >= Economy.CHALLENGE_BUMP_IMPACT:
			incident())
	game.hud.phone.challenges_pressed.connect(show_list)


## Saved numbers (made on first use).
func data() -> Dictionary:
	var d: Dictionary = GameState.challenges
	for key: String in ["smooth", "overtake", "efficient", "streak", "best_streak"]:
		if not d.has(key):
			d[key] = 0
	for id: String in IDS:
		if not d.has("tier_" + id):
			d["tier_" + id] = 0
	return d


func value(id: String) -> int:
	match id:
		"stunt":
			return GameState.style_points
		"streak":
			return int(data()["best_streak"])
	return int(data()[id])


## Something unsafe happened: the streak ends and this trip no longer counts as smooth.
func incident() -> void:
	if GameState.story_done:
		data()["streak"] = 0
	_incident = true
	for id: int in _passing:
		_done[id] = true
	_passing.clear()


func _physics_process(_delta: float) -> void:
	if game == null or not GameState.story_done:
		return
	var motor: Motorcycle = game.motor
	var on_trip: bool = game.booking.stage == BookingSystem.Stage.TO_DROPOFF
	if on_trip and not _tracking:
		start_trip(motor.global_position, game.booking.get_target()["pos"])
	elif on_trip:
		var step := Vector2(motor.global_position.x - _last_pos.x, motor.global_position.z - _last_pos.z).length()
		if step < 5.0:   # bigger jumps are teleports (clinic, respawn), not riding
			_ridden += step
	_tracking = on_trip
	_last_pos = motor.global_position

	if game.player.state == Player.State.RIDING:
		for v: TrafficVehicle in game.traffic.vehicles:
			if is_instance_valid(v) and v.crash_time <= 0.0:
				watch_overtake(v.get_instance_id(), v.global_position, v.forward(), v.speed, v.box)
	_check_tiers()


func start_trip(from: Vector3, to: Vector3) -> void:
	_planned = RoadGraph.path_length(game.world.road_graph.route(from, to))
	_ridden = 0.0
	_incident = false


## Follow one vehicle: behind it -> alongside on its left -> ahead of it = one clean overtake.
func watch_overtake(id: int, pos: Vector3, forward: Vector3, speed: float, size: Vector3) -> void:
	if _done.has(id):
		return
	var motor: Motorcycle = game.motor
	var rel := motor.global_position - pos
	var along := rel.dot(forward)
	var side := rel.dot(Vector3(-forward.z, 0, forward.x))   # + = the vehicle's right
	if not _passing.has(id):
		var behind := along < -(size.z * 0.5 + 0.5) and along > -14.0
		if behind and absf(side) < 4.5 and speed > 2.0 and motor.speed > speed + 1.0 \
				and motor.get_forward().dot(forward) > 0.8:
			_passing[id] = INF
		return
	if along < -18.0 or absf(side) > 6.0 or motor.get_forward().dot(forward) < 0.5:
		_passing.erase(id)   # gave up or turned away
		return
	if absf(along) < size.z * 0.5 + 0.9:
		# alongside: passing on the right, too close or too fast spoils it
		if side > 0.0 or -side < size.x * 0.5 + Economy.OVERTAKE_GAP or motor.get_speed_kmh() > Economy.OVERTAKE_MAX_KMH:
			_done[id] = true
			_passing.erase(id)
		else:
			_passing[id] = minf(_passing[id], -side)
	elif along > size.z * 0.5 + 2.0:
		var was_alongside: bool = _passing[id] != INF
		_passing.erase(id)
		if was_alongside:
			_done[id] = true
			data()["overtake"] = int(data()["overtake"]) + 1
			game.hud.show_toast("Clean overtake!  (%d)" % int(data()["overtake"]), 1.5)


func _on_trip_completed(_fare: int, _tip: int, _stars: int) -> void:
	if not GameState.story_done:
		return
	var d := data()
	var earned: Array[String] = []
	if not _incident:
		d["streak"] = int(d["streak"]) + 1
		d["best_streak"] = maxi(int(d["best_streak"]), int(d["streak"]))
		earned.append("safe %d in a row" % int(d["streak"]))
		if game.booking._comfort >= Economy.SMOOTH_COMFORT:
			d["smooth"] = int(d["smooth"]) + 1
			earned.append("smooth ride")
	if _planned > 0.0 and _ridden >= _planned * 0.6 and _ridden <= _planned * Economy.EFFICIENT_ROUTE_RATIO:
		d["efficient"] = int(d["efficient"]) + 1
		earned.append("efficient route")
	_planned = 0.0
	_incident = false
	if not earned.is_empty():
		game.hud.show_style_note("Challenges: " + ", ".join(earned))


## Pay each newly reached tier once.
func _check_tiers() -> void:
	var d := data()
	for id: String in IDS:
		var tier := int(d["tier_" + id])
		var goals: Array = Economy.CHALLENGE_GOALS[id]
		if tier >= goals.size() or value(id) < int(goals[tier]):
			continue
		var reward := int(Economy.CHALLENGE_REWARDS[tier])
		d["tier_" + id] = tier + 1
		GameState.add_money(reward)
		game.hud.show_toast("CHALLENGE COMPLETE\n%s · %s  +%s" % [NAMES[id], TIER_NAMES[tier], Economy.format_peso(reward)], 4.0)


func summary() -> String:
	var rows: Array[String] = []
	for id: String in IDS:
		var tier := int(data()["tier_" + id])
		var goals: Array = Economy.CHALLENGE_GOALS[id]
		var head: String = NAMES[id] + ("" if tier == 0 else "  (%s)" % TIER_NAMES[tier - 1])
		var progress := "All tiers done! %d" % value(id)
		if tier < goals.size():
			progress = "%d / %d  ·  %s reward %s" % [value(id), int(goals[tier]), TIER_NAMES[tier], Economy.format_peso(int(Economy.CHALLENGE_REWARDS[tier]))]
		if id == "streak":
			progress += "\nCurrent streak: %d" % int(data()["streak"])
		rows.append("%s\n%s\n%s" % [head, progress, HINTS[id]])
	return "\n\n".join(rows)


## Phone button "CHALLENGES".
func show_list() -> void:
	game.hud.phone.show_app("Challenges", Color("#8338ec"), "Riding challenges (optional)", summary())
