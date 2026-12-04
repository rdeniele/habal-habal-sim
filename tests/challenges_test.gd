extends Node
## Riding challenges: smooth / efficient / streak on a real trip, overtakes, rewards, saving,
## and stunt points never touching the rating.
##   godot --headless --path . res://tests/challenges_test.tscn

var _fails := 0
var game: Node3D


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.traffic.can_hit_player = false
	game.traffic.enabled = false
	GameState.time_hours = 10.0
	await _wait(1.0)
	var c: Challenges = game.challenges
	var booking: BookingSystem = game.booking
	var motor: Motorcycle = game.motor
	booking.regulars.chance = 0.0
	game.player.teleport(motor.global_position + Vector3(-1.5, 0.2, 0))
	game._toggle_ride()
	booking.go_online_now()

	for round in 2:
		booking._next_request_in = 0.1
		await _wait(0.6)
		booking.accept()
		_park(booking._request["pickup"]["pos"])
		await _wait(8.0)
		_check(booking.stage == BookingSystem.Stage.TO_DROPOFF and c._planned > 0.0, "trip measured (%d m)" % int(c._planned))
		if round == 1:
			game.police.violation("red_light", motor.global_position, -1)
		_park(booking._request["dropoff"]["pos"])
		c._ridden = c._planned   # the test teleports instead of riding
		await _wait(1.0)
		var d := c.data()
		if round == 0:
			_check(d["smooth"] == 1 and d["efficient"] == 1 and d["streak"] == 1, "clean trip counts")
		else:
			_check(d["smooth"] == 1 and d["streak"] == 0 and d["best_streak"] == 1, "red light ends the streak")
			_check(d["efficient"] == 2, "route still counted")
	booking.go_offline()
	await _wait(0.5)

	# overtakes: a pretend vehicle in front, ridden past
	var size := Vector3(1.8, 1.5, 4.0)
	_check(_pass(1, -2.0, size) == 1, "left-side pass with room = clean")
	_check(_pass(2, 2.0, size) == 0, "passing on the right doesn't count")
	_check(_pass(3, -1.0, size) == 0, "squeezing past doesn't count")
	_check(_pass(1, -2.0, size) == 0, "same vehicle only counts once")

	# stunt points: rewards, but never the rating
	var rating := GameState.rating
	var ratings := GameState.ratings.duplicate()
	var money := GameState.money
	GameState.style_points = 250
	await _wait(0.3)
	_check(GameState.money == money + int(Economy.CHALLENGE_REWARDS[0]), "stunt Bronze pays once")
	_check(GameState.rating == rating and GameState.ratings == ratings, "stunts don't change ratings")
	await _wait(0.3)
	_check(GameState.money == money + int(Economy.CHALLENGE_REWARDS[0]), "not paid twice")

	var saved: Variant = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	GameState.from_dict(saved)
	_check(c.data()["efficient"] == 2 and c.data()["tier_stunt"] == 1, "progress survives save / load")

	game.hud.phone.open(true)
	c.show_list()
	await _wait(0.6)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("user://screenshots/challenges.png")
	print("challenges test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


## Ride from behind to ahead of a vehicle, `side` meters to its right (negative = left).
## Returns how many overtakes were counted.
func _pass(id: int, side: float, size: Vector3) -> int:
	var c: Challenges = game.challenges
	var motor: Motorcycle = game.motor
	var before: int = c.data()["overtake"]
	var at := motor.global_position
	var heading := motor.heading
	var forward := motor.get_forward()
	var right := Vector3(-forward.z, 0, forward.x)
	var vehicle := at + forward * 8.0 - right * side
	motor.speed = 12.0
	var along := -8.0
	while along <= 8.0:
		motor.global_position = vehicle + forward * along + right * side
		c.watch_overtake(id, vehicle, forward, 5.0, size)
		along += 0.5
	motor.place(at, heading)
	return int(c.data()["overtake"]) - before


func _park(pos: Vector3) -> void:
	game.world.update_streaming(pos, true)
	game.motor.place(pos + Vector3(0, 0.3, 0), 0.0)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1
