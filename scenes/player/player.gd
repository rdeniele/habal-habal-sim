class_name Player
extends CharacterBody3D
## The rider when on foot: walk, run, get knocked down after a crash.
## While riding, this node is hidden and the Motorcycle shows its own rider model.

enum State { ON_FOOT, RIDING, KNOCKED_DOWN }

const WALK_SPEED := 2.4
const RUN_SPEED := 5.8
const CROUCH_SPEED := 1.2
const ACCEL := 14.0
const GRAVITY := 22.0
const TURN_SPEED := 12.0
const KNOCKDOWN_TIME := 2.4
const MAX_HEALTH := 100.0

## Collision layers (bit values): 1 = world, 2 = player, 4 = motorcycles
const LAYER_PLAYER := 2
const MASK_ON_FOOT := 1 | 4 | 8   # world, motorcycles, traffic/people

## Rider look (Sakay app colors: teal jacket + helmet)
const JACKET_COLOR := Color("#14a39a")
const PANTS_COLOR := Color("#2d3047")
const HELMET_COLOR := Color("#14a39a")

var state: State = State.ON_FOOT
var camera: FollowCamera
var health: float = MAX_HEALTH
var input_enabled := true
var fight_target: Node3D = null   # during a fist fight you always face your opponent
var in_combat := false             # no health regen while fighting
var crouching := false
var carrying := false               # a dog or cat is in your arms
var petting_ground := false
var stroke := 0.0                   # petting hand movement
var phone_out := false              # looking at your phone while on foot
var _phone_prop: Node3D

var _yaw_pivot: Node3D
var _model: CharacterModel
var _anim_phase := 0.0
var _knock_time := 0.0


func _ready() -> void:
	collision_layer = LAYER_PLAYER
	collision_mask = MASK_ON_FOOT
	floor_snap_length = 0.3

	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.32
	capsule.height = 1.8
	shape.shape = capsule
	shape.position.y = 0.9
	add_child(shape)

	_yaw_pivot = Node3D.new()
	add_child(_yaw_pivot)
	add_to_group("fp_hide")
	_model = CharacterModel.new()
	_yaw_pivot.add_child(_model)
	_model.build_look(CharacterModel.rider_look(GameState.player_female))


## Rebuild the rider model (after picking male / female). Keeps the helmet on or off.
func refresh_look() -> void:
	var helmet_on := _model.has_helmet()
	var old := _model
	_model = CharacterModel.new()
	_yaw_pivot.add_child(_model)
	_model.build_look(CharacterModel.rider_look(GameState.player_female))
	_model.set_helmet(helmet_on)
	_model.visible = old.visible
	old.queue_free()


func _physics_process(delta: float) -> void:
	match state:
		State.RIDING:
			return
		State.KNOCKED_DOWN:
			_process_knockdown(delta)
		State.ON_FOOT:
			_process_walk(delta)
	# Slow health regen, but only when you've eaten and had water.
	if GameState.hunger > 20.0 and GameState.thirst > 20.0 and not in_combat:
		health = minf(MAX_HEALTH, health + 1.5 * delta)


func _process_walk(delta: float) -> void:
	var input := Vector2.ZERO
	if input_enabled:
		input = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	# Move relative to where the camera is looking.
	var yaw: float = camera.get_yaw() if camera != null else 0.0
	var dir := Basis(Vector3.UP, yaw) * Vector3(input.x, 0.0, input.y)
	crouching = input_enabled and not in_combat and (Input.is_action_pressed("crouch") or petting_ground)
	var running := Input.is_action_pressed("run")
	var top := CROUCH_SPEED if crouching else (RUN_SPEED if running else WALK_SPEED)
	var target_speed := top * minf(1.0, input.length())

	var flat := Vector3(velocity.x, 0, velocity.z).move_toward(dir.normalized() * target_speed, ACCEL * delta)
	velocity.x = flat.x
	velocity.z = flat.z
	_apply_gravity(delta)
	move_and_slide()

	# Turn the body to face where we're walking (or your opponent in a fight).
	if in_combat and camera != null:
		# Fighting: no lock-on. You face where the camera looks, so you aim punches with the mouse.
		_yaw_pivot.rotation.y = lerp_angle(_yaw_pivot.rotation.y, camera.get_yaw(), 1.0 - exp(-TURN_SPEED * 1.5 * delta))
	elif dir.length() > 0.1:
		var target_yaw := atan2(-dir.x, -dir.z)
		_yaw_pivot.rotation.y = lerp_angle(_yaw_pivot.rotation.y, target_yaw, 1.0 - exp(-TURN_SPEED * delta))

	var speed := Vector2(velocity.x, velocity.z).length()
	_anim_phase += delta * speed * 2.2
	if crouching:
		_model.pose_crouch(_anim_phase * 1.5, clampf(speed / CROUCH_SPEED, 0.0, 1.0))
	else:
		_model.walk(_anim_phase, clampf(speed / RUN_SPEED * 1.4, 0.0, 1.0))
	if carrying:
		_model.pose_hold(stroke)
	elif petting_ground and crouching:
		_model.arm_r.rotation.x = 0.65 + stroke
		_model.forearm_r.rotation.x = 0.18
	var holding := phone_out and not (carrying or petting_ground or in_combat)
	if holding:
		_model.arm_r.rotation = Vector3(0.5, 0, -0.08)
		_model.forearm_r.rotation = Vector3(1.45, 0, 0)
	_show_phone_prop(holding)


## A little phone in your right hand.
func _show_phone_prop(on: bool) -> void:
	if on and (_phone_prop == null or not is_instance_valid(_phone_prop)):
		_phone_prop = Node3D.new()
		_phone_prop.name = "HandPhone"
		_model.forearm_r.add_child(_phone_prop)
		_phone_prop.position = Vector3(0, -CharacterModel.FOREARM - 0.05, -0.04)
		LowPoly.box(_phone_prop, Vector3(0.08, 0.16, 0.014), Color("#8b7fd6"), Vector3.ZERO)
		LowPoly.box(_phone_prop, Vector3(0.068, 0.145, 0.004), Color("#9fe3ff"), Vector3(0, 0, -0.01))
	if _phone_prop != null and is_instance_valid(_phone_prop):
		_phone_prop.visible = on


func _process_knockdown(delta: float) -> void:
	_knock_time += delta
	if _model.is_ragdoll():
		# the body flops on its own; we (and the camera) follow it, then get up where it stopped
		var at := _model.ragdoll_ground_position()
		global_position = global_position.lerp(at, 1.0 - exp(-12.0 * delta))
		velocity = Vector3.ZERO
		if _knock_time >= KNOCKDOWN_TIME - 0.6:
			global_position = at
			_model.stop_ragdoll()
			_model.rotation.x = -1.45
			_model.position.y = 0.18
		return
	_apply_gravity(delta)
	var friction := 6.0 if is_on_floor() else 0.5
	var flat := Vector3(velocity.x, 0, velocity.z).move_toward(Vector3.ZERO, friction * delta)
	velocity.x = flat.x
	velocity.z = flat.z
	move_and_slide()

	# Fall flat on the ground, stay a moment, then stand back up.
	var lying := _knock_time < KNOCKDOWN_TIME - 0.6
	var k := 1.0 - exp(-10.0 * delta)
	_model.rotation.x = lerpf(_model.rotation.x, -1.45 if lying else 0.0, k)
	_model.position.y = lerpf(_model.position.y, 0.18 if lying else 0.0, k)
	_model.walk(0.0, 0.0)
	if _knock_time >= KNOCKDOWN_TIME:
		_model.rotation.x = 0.0
		_model.position.y = 0.0
		state = State.ON_FOOT


func _apply_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= GRAVITY * delta


# --- Called by the game ------------------------------------------------------

## Hide/disable the on-foot body while riding (the motor shows a rider model).
func set_riding(on: bool) -> void:
	_model.stop_ragdoll()
	crouching = false
	state = State.RIDING if on else State.ON_FOOT
	visible = not on
	collision_layer = 0 if on else LAYER_PLAYER
	collision_mask = 0 if on else MASK_ON_FOOT
	velocity = Vector3.ZERO
	_model.rotation = Vector3.ZERO
	_model.position = Vector3.ZERO


## Instantly move somewhere (no smoothing between the old and new spot).
func teleport(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	reset_physics_interpolation()


## First-person camera: hide our own body.
func set_fp_hidden(hidden: bool) -> void:
	_yaw_pivot.visible = not hidden


func get_model() -> CharacterModel:
	return _model


func get_facing_yaw() -> float:
	return _yaw_pivot.rotation.y


func face_yaw(yaw: float) -> void:
	_yaw_pivot.rotation.y = yaw


## Thrown off the motor in a crash.
func knock_off(from_pos: Vector3, launch: Vector3, impact: float, momentum: Vector3 = Vector3.ZERO) -> void:
	set_riding(false)
	teleport(from_pos)
	velocity = launch
	state = State.KNOCKED_DOWN
	crouching = false
	_knock_time = 0.0
	health = maxf(5.0, health - impact * 2.5)
	var travel := momentum if momentum.length() > 0.5 else launch
	if Vector2(travel.x, travel.z).length() > 0.1:
		_yaw_pivot.rotation.y = atan2(-travel.x, -travel.z)
	# thrown off the seat: the body keeps some of the motor's momentum and tumbles over the bars
	_yaw_pivot.reset_physics_interpolation()
	_model.pose_sit()
	_model.start_ragdoll(launch + momentum * 0.15, momentum * 0.3 + Vector3.UP * 1.0)


## True when a spot is free for the player's capsule (used when getting off).
func is_spot_free(pos: Vector3) -> bool:
	return not test_move(Transform3D(Basis.IDENTITY, pos), Vector3(0, 0.05, 0))
