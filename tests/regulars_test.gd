extends Node
## Regular passengers: booking, trust, tips, story moment, personal request, save data.
##   godot --headless --path . res://tests/regulars_test.tscn

var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	GameState.debug_skip_story()
	var game := (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.traffic.can_hit_player = false
	GameState.time_hours = 10.0
	await _wait(1.0)
	var booking: BookingSystem = game.booking
	var motor: Motorcycle = game.motor
	var player: Player = game.player
	booking.regulars.chance = 1.0
	player.teleport(motor.global_position + Vector3(-1.5, 0.2, 0))
	game._toggle_ride()
	booking.go_online_now()
	GameState.regulars = {"lorna": {"trust": 10, "rides": 1, "last_day": 0, "story": 0},
		"kristoff": {"trust": 0, "rides": 0, "last_day": 1, "story": 0}}
	booking._next_request_in = 0.1
	await _wait(0.5)
	_check(str(booking._request.get("regular", "")) == "lorna", "a regular books")
	var route: Vector3 = booking._request["pickup"]["pos"]
	booking.accept()
	_park(game, booking._request["pickup"]["pos"])
	await _wait(8.0)
	_check(booking.stage == BookingSystem.Stage.TO_DROPOFF, "she gets on")
	_park(game, booking._request["dropoff"]["pos"])
	await _wait(1.0)
	var s: Dictionary = GameState.regulars["lorna"]
	_check(int(s["trust"]) > 10 and int(s["rides"]) == 2, "trust went up (%d)" % int(s["trust"]))
	await _wait(2.0)
	_check(game.hud.dialog_box.is_open, "story moment shows")
	for i in 3:
		await _wait(0.4)
		game.hud.dialog_box._finish()
		game.hud.dialog_box.advanced.emit()
	await _wait(0.3)
	_check(not booking._story_pending and int(s["story"]) == 1, "story finished and remembered")
	_check(booking.regulars.pick(motor.global_position).is_empty(), "only once a day")
	GameState.day = 2
	s["trust"] = 50
	var again := booking.regulars.pick(motor.global_position)
	while not again.is_empty() and again["id"] != "lorna":
		again = booking.regulars.pick(motor.global_position)
	_check(not again.is_empty() and bool(again["personal"]), "suki sends a personal request")
	_check((again["pickup"]["pos"] as Vector3).is_equal_approx(route), "same pickup place")
	booking._offer_regular(again)
	_check(booking.has_request() and bool(booking._request["personal"]), "personal request on the phone")
	booking.decline()
	booking.show_regulars()
	print(booking.regulars.summary())
	var saved: Variant = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	GameState.from_dict(saved)
	_check(int(GameState.regulars["lorna"]["trust"]) == 50, "trust survives save / load")
	print("regulars test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _park(game: Node, pos: Vector3) -> void:
	game.world.update_streaming(pos, true)
	game.motor.place(pos + Vector3(0, 0.3, 0), 0.0)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1
