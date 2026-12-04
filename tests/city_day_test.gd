extends Node
## City days: forecast, zones, GPS penalty, grip / speed cap, traffic, fares, notifications.
##   godot --headless --path . res://tests/city_day_test.tscn
## Without --headless it also saves screenshots city_*.png

var _fails := 0
var game: Node3D


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.time_hours = 10.0
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.traffic.can_hit_player = false
	GameState.time_hours = 10.0
	await _wait(1.0)
	var city: CityDay = game.city_day
	var motor: Motorcycle = game.motor
	_check(city.kind == "normal" and city.zones.is_empty(), "day 1 is calm")
	var seen := {}
	for d in range(1, 120):
		seen[CityDay.kind_for(d)] = true
	_check(seen.size() == 6, "all six conditions happen (%d)" % seen.size())
	await _wait(6.0)
	_check(city.notice.contains("BUWAS: " + city.title(CityDay.kind_for(2))), "morning forecast names tomorrow")

	var home: Vector3 = game.world.get_place("home")["door"]
	var calm_count: int = game.traffic.target_count()
	for k: String in ["rain", "flood", "roadworks", "traffic", "festival"]:
		city.forced = k
		city.apply()
		await _wait(0.5)
		print("  --- ", k, ": ", city.zones.size(), " area(s)")
		if k != "rain":
			_check(not city.zones.is_empty(), k + " has areas")
		_check(game.booking.fare_multiplier >= 1.0, "fare multiplier set")
		if city.zones.is_empty():
			_check(motor.grip < 1.0, "wet roads are slippery")
			await _shot("city_rain")
			continue
		var spot: Vector3 = city.zones[0]["pos"]
		game.world.update_streaming(spot, true)
		motor.place(spot + Vector3(0, 0.4, 0), 0.0)
		await _wait(1.0)
		spot = motor.global_position
		if Economy.ZONE_SPEED_CAP_KMH.has(k):
			_check(motor.speed_cap < 10.0, k + " slows you down")
		if k in ["traffic", "festival"]:
			_check(game.traffic.target_count() > calm_count, "more vehicles")
		var route: PackedVector3Array = game.world.road_graph.route(home, spot + Vector3(300, 0, 300))
		_check(route.size() > 2, "GPS still finds a route")
		game.player.teleport(spot + Vector3(2.0, 0.4, 2.0))
		await _wait(1.0)
		await _shot("city_" + k)
		# a rider's view along the nearest road in the area
		var road := _road_view(city.zones[0]["pos"])
		motor.place(road[0] + Vector3(0, 0.4, 0), road[1])
		game.player.teleport(motor.global_position + Vector3(-1.2, 0.2, 0))
		await _wait(0.3)
		game._toggle_ride()
		await _wait(1.5)
		await _shot("city_%s_road" % k)
		game._toggle_ride()
		await _wait(0.3)

	# rain: raincoats, fewer bookings, scrollable phone
	city.forced = "rain"
	city.apply()
	await _wait(0.5)
	var booking: BookingSystem = game.booking
	_check(booking.wait_multiplier > 1.0, "fewer bookings in the rain")
	_check(game.player.get_model().has_raincoat() and motor._rider.has_raincoat(), "you wear a raincoat")
	var road := _road_view(home)
	motor.place(road[0] + Vector3(0, 0.4, 0), road[1])
	game.player.teleport(motor.global_position + Vector3(-1.2, 0.2, 0))
	await _wait(0.3)
	game._toggle_ride()
	booking.go_online_now()
	booking._next_request_in = 0.1
	await _wait(0.8)
	game.hud.phone.open(false)
	await _wait(0.5)
	await _shot("rain_request")
	var scroll: ScrollContainer = game.hud.phone._scroll
	var before := scroll.scroll_vertical
	game.hud.phone.scroll_by(-2000)
	await _wait(0.2)
	_check(before > 0 and scroll.scroll_vertical == 0, "tall booking card scrolls (%d px)" % before)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	Input.parse_input_event(wheel)
	await _wait(0.2)
	_check(scroll.scroll_vertical > 0, "mouse wheel scrolls the peeking phone")
	booking.accept()
	motor.speed = 0.0
	motor.place(booking._request["pickup"]["pos"] + Vector3(0, 0.4, 0), 0.0)
	game.world.update_streaming(motor.global_position, true)
	await _wait(8.0)
	var rider: Node3D = motor.passenger
	_check(rider != null and (rider as Passenger).model.has_raincoat(), "passenger gets a raincoat")
	game.hud.phone.close()
	var view := Camera3D.new()
	game.add_child(view)
	view.global_position = motor.global_position + motor.global_transform.basis * Vector3(2.4, 1.6, 1.2)
	view.look_at(motor.global_position + Vector3(0, 1.0, 0))
	view.current = true
	motor.set_fp_hidden(false)
	await _wait(0.5)
	await _shot("rain_coats")
	view.queue_free()
	booking.abort_trip()
	booking.go_offline()
	motor.place(road[0] + Vector3(0, 0.4, 0), road[1])
	await _wait(0.3)
	game._toggle_ride()

	city.forced = "normal"
	city.apply()
	await _wait(0.5)
	_check(not game.player.get_model().has_raincoat(), "raincoat off after the rain")
	_check(motor.grip == 1.0 and motor.speed_cap == INF and game.traffic.slow_zones.is_empty(), "back to normal")

	# GPS goes around a penalized spot
	var graph: RoadGraph = game.world.road_graph
	var tried := 0
	var rerouted := 0
	var restored := true
	for offset: Vector3 in [Vector3(500, 0, 400), Vector3(-600, 0, 300), Vector3(-400, 0, -500), Vector3(600, 0, -300),
			Vector3(0, 0, 700), Vector3(-700, 0, 0), Vector3(700, 0, 0), Vector3(0, 0, -700)]:
		var plain := graph.route(home, home + offset)
		var middle := plain[plain.size() / 2]
		graph.add_penalty(middle, 70.0, 8.0)
		tried += 1
		if graph.route(home, home + offset) != plain:
			rerouted += 1
		graph.clear_penalties()
		restored = restored and graph.route(home, home + offset) == plain
	_check(rerouted > 0, "GPS reroutes around a bad area (%d of %d trips)" % [rerouted, tried])
	_check(restored, "route restored")

	city.forced = ""
	GameState.time_hours = 18.5
	city._morning_wait = 0.0
	city.notice = ""
	await _wait(0.3)
	_check(city.notice.begins_with("BUWAS:"), "evening warning")
	game.hud.phone.open(true)
	city.show_news()
	await _wait(0.6)
	await _shot("city_phone")
	print("city day test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


## [position, heading] looking along the road nearest to `center`.
func _road_view(center: Vector3) -> Array:
	var graph: RoadGraph = game.world.road_graph
	var best: Array = [center, 0.0]
	var best_d := INF
	for idx in graph.segments_near(center, 100.0):
		var ends := graph.segment_ends(graph.segments[idx])
		var p := Geometry3D.get_closest_point_to_segment(center, ends[0], ends[1])
		if p.distance_to(center) < best_d and ends[0].distance_to(ends[1]) > 15.0:
			best_d = p.distance_to(center)
			var dir := (ends[1] - ends[0]).normalized()
			best = [p, atan2(-dir.x, -dir.z)]
	return best


func _shot(shot_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % shot_name)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1
