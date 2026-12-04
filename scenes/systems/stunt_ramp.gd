extends Node3D
## A physical truck ramp for motorcycle stunts. It awards a small style achievement.

const RAMP_ANGLE := -18.0
const RAMP_LENGTH := 10.0
const RAMP_TRACK_WIDTH := 1.18
const RAMP_TRACK_SPACING := 0.55
const RAMP_LAUNCH_SPEED := 8.0
var game: Node
var _root := Node3D.new()
var _body := StaticBody3D.new()
var _jumping := false
var _air_time := 0.0
var _best_height := 0.0
var _start_speed := 0.0
var _launch_cooldown := 0.0


func _ready() -> void:
	add_child(_root)
	_root.name = "StuntTruckRamp"
	_build()


func _build() -> void:
	if game == null or game.world == null:
		return
	var place: Dictionary = game.world.get_place("driving_school")
	if place.is_empty():
		return
	var front: Vector3 = place["front"]
	var side := Vector3(-front.z, 0, front.x)
	_root.global_position = place["door"] - front * 24.0 + side * 14.0
	_root.rotation.y = atan2(-front.x, -front.z)
	_root.add_child(_body)

	var angle := deg_to_rad(RAMP_ANGLE)
	# Two bright metal wheel tracks make the open-backed carrier truck easy to spot.
	# The deck sits high at the truck and the tracks reach down to the pavement behind it.
	for x: float in [-RAMP_TRACK_SPACING, RAMP_TRACK_SPACING]:
		var ramp_pos := Vector3(x, 1.65, 0)
		var ramp := LowPoly.box(_root, Vector3(RAMP_TRACK_WIDTH, 0.22, RAMP_LENGTH), Color("#b8c4ca"), ramp_pos)
		ramp.rotation.x = angle
		_box(_body, Vector3(RAMP_TRACK_WIDTH, 0.22, RAMP_LENGTH), ramp_pos, angle)
		LowPoly.box(_root, Vector3(0.07, 0.08, RAMP_LENGTH - 0.3), Color("#f4a261"), Vector3(x - signf(x) * 0.45, 1.82, 0))
	LowPoly.box(_root, Vector3(5.6, 0.28, 0.5), Color("#59636b"), Vector3(0, 0.2, -5.1))
	LowPoly.box(_root, Vector3(0.3, 0.85, RAMP_LENGTH), Color("#59636b"), Vector3(-3.35, 0.85, 0))
	LowPoly.box(_root, Vector3(0.3, 0.85, RAMP_LENGTH), Color("#59636b"), Vector3(3.35, 0.85, 0))

	# Trailer bed and cab at the top of the ramp.
	LowPoly.box(_root, Vector3(7.0, 0.35, 5.0), Color("#59636b"), Vector3(0, 3.05, 7.0))
	_box(_body, Vector3(7.0, 0.35, 5.0), Vector3(0, 3.05, 7.0), 0.0)
	LowPoly.box(_root, Vector3(6.1, 3.4, 3.5), Color("#e8ecef"), Vector3(0, 2.0, 9.0))
	_box(_body, Vector3(6.1, 3.4, 3.5), Vector3(0, 2.0, 9.0), 0.0)
	LowPoly.box(_root, Vector3(5.8, 1.0, 0.12), Color("#4b91b8"), Vector3(0, 2.75, 7.22))
	LowPoly.box(_root, Vector3(6.25, 0.16, 0.18), Color("#f2c14e"), Vector3(0, 0.85, 10.78))
	LowPoly.label(_root, "MOTORCYCLE RAMP", Vector3(0, 4.15, 9.1), 0.45)
	for x: float in [-2.7, 2.7]:
		for z: float in [5.8, 8.7, 10.2]:
			var wheel := LowPoly.cylinder(_root, 0.62, 0.4, Color("#20252a"), Vector3(x, 0.7, z), 10)
			wheel.rotation.z = PI * 0.5
	# Rear marker lamps and hazard stripes help distinguish the ramp from ordinary traffic.
	for x: float in [-2.8, 2.8]:
		LowPoly.box(_root, Vector3(0.42, 0.22, 0.12), Color("#e63946"), Vector3(x, 3.08, 4.48))
		LowPoly.box(_root, Vector3(0.42, 0.12, 0.12), Color("#f2c14e"), Vector3(x, 2.88, 4.48))


func _box(body: StaticBody3D, size: Vector3, pos: Vector3, angle: float) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = pos
	cs.rotation.x = angle
	body.add_child(cs)


func _physics_process(delta: float) -> void:
	_launch_cooldown = maxf(0.0, _launch_cooldown - delta)
	if game == null or not game.motor.is_active or game.player.state != Player.State.RIDING:
		_jumping = false
		return
	var motor: Motorcycle = game.motor
	if not _jumping:
		_try_ramp_launch(motor)
	elif _jumping:
		_air_time += delta
		_best_height = maxf(_best_height, motor.global_position.y)
		if motor.is_on_floor() and _air_time > 0.25:
			_award_jump(_air_time, _best_height, _start_speed)
			_jumping = false


func _try_ramp_launch(motor: Motorcycle) -> void:
	if _launch_cooldown > 0.0 or absf(motor.speed) < 9.0:
		return
	var local_pos := _root.to_local(motor.global_position)
	var local_velocity := _root.global_transform.basis.inverse() * motor.velocity
	# The bike must be climbing the upper part of the tracks toward the truck.
	if local_pos.z < 3.7 or local_pos.z > 5.2 or local_velocity.z < 4.0:
		return
	var ramp_surface_y := 1.65 - sin(deg_to_rad(RAMP_ANGLE)) * local_pos.z
	if absf(local_pos.y - ramp_surface_y) > 1.1:
		return
	motor.launch_from_stunt_ramp(RAMP_LAUNCH_SPEED)
	_jumping = true
	_air_time = 0.0
	_best_height = motor.global_position.y
	_start_speed = motor.get_speed_kmh()
	_launch_cooldown = 1.5


func _award_jump(air_time: float, height: float, speed: float) -> void:
	var points := maxi(10, int(air_time * 80.0 + maxf(height - 1.0, 0.0) * 25.0 + speed * 0.5))
	GameState.style_points += points
	var achievement := "Ramp Rider"
	var first := not GameState.achievements.has(achievement)
	if first:
		GameState.achievements.append(achievement)
	game.hud.show_style_score(points, GameState.style_points)
	if first:
		game.hud.show_toast("%s ACHIEVEMENT UNLOCKED!" % achievement, 3.5)


func get_ramp_position() -> Vector3:
	return _root.global_position
