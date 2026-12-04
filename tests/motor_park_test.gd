extends Node
## Cars can knock a parked motor away (on purpose: it's realistic), and the Tracker app
## (MotorTag) must still lead you to wherever it ended up.  godot --path . res://tests/motor_park_test.tscn

var _fails := 0
var game: Node3D
var motor: Motorcycle
var player: Player


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.traffic.can_hit_player = false
	game.traffic.enabled = false
	motor = game.motor
	player = game.player
	GameState.time_hours = 10.0
	await _wait(2.0)

	# drive "cars" (like traffic: solid bodies moved by code) into the parked motor
	var parked_at := motor.global_position
	for pass_i in 3:
		var start := motor.global_position
		var car := AnimatableBody3D.new()
		car.sync_to_physics = false
		car.collision_layer = Traffic.LAYER_TRAFFIC
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(2.0, [1.5, 0.9, 2.6][pass_i], 4.0)
		shape.shape = box
		shape.position.y = box.size.y * 0.5
		car.add_child(shape)
		game.add_child(car)
		var side := motor.global_transform.basis.x
		car.global_position = start - side * 5.0
		car.global_basis = Basis.looking_at(side)
		for i in 150:
			await get_tree().physics_frame
			car.global_position += side * 0.08
		car.queue_free()
		await _wait(0.5)
	var knocked := motor.global_position.distance_to(parked_at)
	_check(knocked > 1.0, "cars can knock the parked motor away (moved %.2f m)" % knocked)

	# walk away: nothing is tracked until you ask the Tracker app
	var spot := motor.global_position
	player.teleport(spot + Vector3(45, 0.5, 30))
	await _wait(1.5)
	_check(not str(game._gps_target().get("label", "")).begins_with("MOTORTAG"), "no motor tracking until you ask")
	game.motor_security.selected = -1   # Tracker app > Find a motorcycle > Track
	game._gps_timer = 0.0
	await _wait(0.5)
	var target: Dictionary = game._gps_target()
	_check(str(target.get("label", "")) == "MOTORTAG: YOUR MOTOR", "GPS points to your motor (%s)" % str(target.get("label", "nothing")))
	var map: Minimap = game.hud.phone.map
	_check(map.get("has_motor") == true and map.motor_pos.distance_to(motor.global_position) < 0.5,
		"the Maps app shows where the motor ended up")
	var beacon: Variant = motor.get("_beacon")
	_check(beacon != null and (beacon as Node3D).visible, "a marker floats over the motor")
	var to := motor.global_position - player.global_position
	game.cam.snap_to(atan2(-to.x, -to.z))
	await _shot("motor_gps")
	player.teleport(motor.global_position + Vector3(2.0, 0.5, 0))
	await _wait(1.0)
	beacon = motor.get("_beacon")
	_check(beacon != null and not (beacon as Node3D).visible, "the marker hides when you are next to it")
	print("motor park test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1


func _shot(n: String) -> void:
	for i in 6:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % n)
