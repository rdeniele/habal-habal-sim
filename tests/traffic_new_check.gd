extends Node
## Quick checks without a window:  godot --headless --path . res://tests/traffic_new_check.tscn
## Traffic riders sit (no T-pose), every vehicle kind builds, lights are 15 s red and plentiful,
## and the new bookings and passengers load.

var _fails := 0


func _ready() -> void:
	var rng := RandomNumberGenerator.new()
	var built := {}
	for i in 400:
		rng.seed = i
		var v := VehicleModels.random_vehicle(rng)
		built[v["kind"]] = (v["node"] as MeshInstance3D).mesh
		(v["node"] as Node).free()
		if built.size() == VehicleModels.MIX.size():
			break
	_check(built.size() == VehicleModels.MIX.size(), "every vehicle kind builds (%s)" % ", ".join(built.keys()))
	var bike: Mesh = built.get("motorbike")
	var box := bike.get_aabb()
	# arms stretched out sideways would make the bike and rider about 1.4 m wide or more
	_check(bike.get_surface_count() >= 2 and box.size.x < 1.0 and box.end.y > 1.4,
		"the traffic rider sits with arms in (%.2f m wide, %.2f m tall)" % [box.size.x, box.end.y])

	GameState.reset_new_game()
	GameState.debug_skip_story()
	var game := (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	await get_tree().create_timer(2.0).timeout
	var traffic: Traffic = game.traffic
	_check(traffic.signal_count() > 100, "traffic lights are back (%d in the city)" % traffic.signal_count())
	var g: RoadGraph = game.world.road_graph
	var longest := 0.0
	for id: int in traffic._signals.keys().slice(0, 5):
		var from: int = g.neighbors(id)[0]
		for step in 120:
			traffic._clock = step * 0.5
			if traffic.light_state(id, from) == 2:
				longest = maxf(longest, traffic.light_time_left(id, from))
	_check(longest > 13.0 and longest <= 15.5, "a red light counts down from 15 s (%.1f)" % longest)
	_check(traffic.target_count() >= 28, "more traffic (%d vehicles)" % traffic.target_count())
	var booking: BookingSystem = game.booking
	_check(booking._personalities.size() == 15, "15 passenger types (%d)" % booking._personalities.size())
	var jobs := {}
	for i in 600:
		jobs[booking._pick_job()["id"]] = true
	_check(jobs.size() == BookingSystem.JOBS.size(), "all %d booking kinds come up" % jobs.size())
	booking.go_online_now()
	booking._make_request()
	_check(booking._request.has("job"), "a booking request carries its kind")
	print("traffic check done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
