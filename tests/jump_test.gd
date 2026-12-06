extends Node
## Jumping on foot and the motorcycle hop, on a flat floor.

var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 1, 200)
	shape.shape = box
	shape.position.y = -0.5
	floor_body.add_child(shape)
	add_child(floor_body)

	var player := Player.new()
	add_child(player)
	player.teleport(Vector3(0, 0.05, 0))
	await _wait(0.6)
	_check(player.can_jump(), "standing: ready to jump")
	Input.action_press("jump")
	await _wait(0.05)
	Input.action_release("jump")
	var top := 0.0
	var was_airborne := false
	var landed_pose := false
	for i in 90:
		await get_tree().physics_frame
		top = maxf(top, player.global_position.y)
		was_airborne = was_airborne or player.is_airborne()
		landed_pose = landed_pose or str(player.get_model().get("_pose_name")) == "jump_land"
	print("  jump height %.2f m" % top)
	_check(top > 0.6 and top < 1.5 and was_airborne, "jumps up")
	_check(landed_pose and player.global_position.y < 0.1 and not player.is_airborne(), "lands with a squash")
	player.carrying = true
	_check(not player.can_jump(), "no jumping while carrying a pet")
	player.queue_free()

	var motor: Motorcycle = (load("res://scenes/player/motorcycle.tscn") as PackedScene).instantiate()
	add_child(motor)
	motor.setup(Motors.DEFAULT_MOTOR_ID)
	motor.place(Vector3(5, 0.05, 0), 0.0)
	motor.refuel(2.0)
	await _wait(0.6)
	_check(not motor.hop(), "a parked motor doesn't hop")
	motor.set_ridden(true)
	_check(motor.hop(), "hops when ridden")
	_check(not motor.hop(), "no double hop")
	top = 0.0
	var squash := 0.0
	var tilt := 0.0
	for i in 90:
		await get_tree().physics_frame
		top = maxf(top, motor.global_position.y)
		squash = minf(squash, float(motor.get("_squash")))
		tilt = maxf(tilt, absf((motor.get("_lean_pivot") as Node3D).rotation.x))
	print("  hop height %.2f m, squash %.3f, tilt %.2f" % [top, squash, tilt])
	_check(top > 0.3 and tilt > 0.05, "the motor leaves the ground and tilts")
	_check(squash < -0.03 and motor.global_position.y < 0.1, "lands and the suspension squashes")
	var rider := Node3D.new()
	motor.attach_passenger(rider)
	_check(not motor.hop(), "no hop with a passenger")
	print("jump test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
