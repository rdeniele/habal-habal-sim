extends Node
## What throws you off (and what doesn't), getting up beside the bike, the passenger fee.

var game: Node3D
var _fails := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.time_hours = 9.5
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.traffic.can_hit_player = false
	await _wait(3.0)
	var player: Player = game.player
	var motor: Motorcycle = game.motor
	game.call("_mount")
	await _wait(0.5)
	var crashes: Array = []
	motor.crashed.connect(func(i: float, _n: Vector3) -> void: crashes.append(i))

	_check(motor.hop(), "hop")
	await _wait(1.2)
	_check(crashes.is_empty() and player.state == Player.State.RIDING, "a normal hop lands safely")

	# a big jump, then gas pressed in the air: the bike flips
	motor.launch_from_stunt_ramp(11.0)
	await _wait(0.55)
	Input.action_press("accelerate")
	await _wait(0.3)
	Input.action_release("accelerate")
	await _wait(0.9)
	_check(crashes.size() == 1 and player.state == Player.State.KNOCKED_DOWN, "landing mid-flip throws you off")
	_check(player.get_model().is_ragdoll(), "rider is a ragdoll")
	_check(motor.is_fallen, "the bike tips over")
	await _wait(0.3)
	_check(player.can_skip_knockdown(), "can press Space to get up")
	Input.action_press("jump")
	await _wait(0.05)
	Input.action_release("jump")
	await _wait(1.0)
	var gap := player.global_position.distance_to(motor.global_position)
	_check(player.state == Player.State.ON_FOOT and gap < 2.2, "back up beside the bike (%.1f m)" % gap)

	# passenger fee
	var booking: BookingSystem = game.booking
	game.call("_mount")
	await _wait(0.5)
	booking.go_online_now()
	booking._next_request_in = 0.1
	await _wait(1.0)
	booking.accept()
	await _wait(0.3)
	booking._start_boarding()
	booking._on_passenger_reached_motor()
	await _wait(0.4)
	var money := GameState.money
	var hours := GameState.time_hours
	game.call("_on_motor_crashed", 12.0, motor.global_transform.basis.z)
	_check(money - GameState.money == Tuning.CRASH_PASSENGER_FEE, "paid for the passenger")
	_check(GameState.time_hours - hours >= Tuning.CRASH_PASSENGER_HOURS, "lost time")
	await _wait(3.2)
	_check(player.state == Player.State.ON_FOOT, "gets up by itself too")
	print("crash test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
