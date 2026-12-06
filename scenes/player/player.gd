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
const MAX_HEALTH := 100.0

## Collision layers (bit values): 1 = world, 2 = player, 4 = motorcycles
const LAYER_PLAYER := 2
const MASK_ON_FOOT := 1 | 4 | 8   # world, motorcycles, traffic/people

## Rider look (Sakay app colors: teal jacket + helmet)
const JACKET_COLOR := Color("#14a39a")
const PANTS_COLOR := Color("#2d3047")
const HELMET_COLOR := Color("#14a39a")

signal got_up          # back on your feet after being knocked down
signal bitten(item: Dictionary)            # the moment the food or drink actually does you good
signal consume_cancelled(item: Dictionary) # something interrupted you before that moment

const EAT_TIME := 2.2
const DRINK_TIME := 1.7
const BITE_AT := 0.6

var state: State = State.ON_FOOT
var camera: FollowCamera
var health: float = MAX_HEALTH
var input_enabled := true
var fight_target: Node3D = null   # during a fist fight you always face your opponent
var in_combat := false             # no health regen while fighting
var crouching := false
var carrying := false               # a dog or cat is in your arms
var petting_ground := false
var petting_low := false          # a cat: bend further down
var carrying_dog := false
var stroke := 0.0                   # petting hand movement
var phone_out := false              # looking at your phone while on foot
var _phone_prop: Node3D
var _consume_t := -1.0              # 0..1 while eating or drinking, -1 when not
var _consume_item: Dictionary = {}
var _consume_art := ""
var _consume_drink := false
var _consume_bitten := false
var _item_prop: Node3D
var _item_prop_art := ""

var _yaw_pivot: Node3D
var _model: CharacterModel
var _anim_phase := 0.0
var _knock_time := 0.0
var _jump_crouch := 0.0     # > 0: dipping just before takeoff
var _airborne := false      # in the air from a jump or a fall
var _air_time := 0.0
var _land := 0.0            # > 0: squashing after landing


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


## Eating or drinking: both hands are busy and you stand still until it is done.
func is_consuming() -> bool:
	return _consume_t >= 0.0


func consume_progress() -> float:
	return _consume_t


func consume_is_drink() -> bool:
	return _consume_drink


func consume_art() -> String:
	return _consume_art


## Start eating / drinking `item` (picture key `art`). The good of it comes at the bite.
func start_consuming(item: Dictionary, drink: bool, art: String) -> void:
	_consume_item = item
	_consume_drink = drink
	_consume_art = art
	_consume_bitten = false
	_consume_t = 0.0


## Stop right away. If the bite had not happened yet, the item comes back through consume_cancelled.
func cancel_consuming() -> void:
	if _consume_t < 0.0:
		return
	var item := _consume_item
	var wasted := _consume_bitten
	_consume_t = -1.0
	_consume_item = {}
	_show_item_prop(false)
	if not wasted:
		consume_cancelled.emit(item)


func _update_consuming(delta: float) -> void:
	if _consume_t < 0.0:
		return
	if state != State.ON_FOOT or carrying or petting_ground or in_combat:
		cancel_consuming()
		return
	_consume_t += delta / (DRINK_TIME if _consume_drink else EAT_TIME)
	if not _consume_bitten and _consume_t >= BITE_AT:
		_consume_bitten = true
		bitten.emit(_consume_item)
	if _consume_t >= 1.0:
		_consume_t = -1.0
		_consume_item = {}
		_show_item_prop(false)


func _physics_process(delta: float) -> void:
	_update_consuming(delta)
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
	if input_enabled and not is_consuming():   # standing still while you eat or drink
		input = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	# Move relative to where the camera is looking.
	var yaw: float = camera.get_yaw() if camera != null else 0.0
	var dir := Basis(Vector3.UP, yaw) * Vector3(input.x, 0.0, input.y)
	crouching = input_enabled and not in_combat and (Input.is_action_pressed("crouch") or petting_ground)
	var running := Input.is_action_pressed("run")
	var top := CROUCH_SPEED if crouching else (RUN_SPEED if running else WALK_SPEED)
	if _land > 0.0:
		top *= Tuning.JUMP_LAND_SLOW
	if input_enabled and Input.is_action_just_pressed("jump") and can_jump():
		_jump_crouch = Tuning.JUMP_CROUCH_TIME
	var target_speed := top * minf(1.0, input.length())

	var flat := Vector3(velocity.x, 0, velocity.z).move_toward(dir.normalized() * target_speed, ACCEL * delta)
	velocity.x = flat.x
	velocity.z = flat.z
	_apply_gravity(delta)
	if _jump_crouch > 0.0:
		_jump_crouch -= delta
		if _jump_crouch <= 0.0:
			velocity.y = Tuning.JUMP_SPEED
			_airborne = true
			_air_time = 0.0
			_land = 0.0
	move_and_slide()
	_update_air(delta)

	# Turn the body to face where we're walking (or your opponent in a fight).
	if in_combat and camera != null and not (running and dir.length() > 0.1):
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
	if _jump_crouch > 0.0:
		_model.pose_jump_crouch()
	elif _airborne and _air_time > 0.08:
		_model.pose_jump_air(velocity.y / Tuning.JUMP_SPEED)
	elif _land > 0.0:
		_model.pose_jump_land(1.0 - _land / Tuning.JUMP_LAND_TIME)
	if carrying:
		_model.pose_hold(stroke, carrying_dog)
	elif petting_ground:
		_model.pose_kneel(stroke, petting_low)
	elif is_consuming():
		_model.pose_eat(_consume_t, _consume_drink)
	_show_item_prop(is_consuming())
	var holding := phone_out and not (carrying or petting_ground or in_combat)
	if holding:
		_model.arm_r.rotation = Vector3(0.5, 0, -0.08)
		_model.forearm_r.rotation = Vector3(1.45, 0, 0)
	_show_phone_prop(holding)


## Standing on the ground with free hands and nothing else going on.
func can_jump() -> bool:
	return state == State.ON_FOOT and is_on_floor() and _jump_crouch <= 0.0 and _land <= 0.0 \
		and not (crouching or carrying or petting_ground or in_combat or is_consuming())


func is_airborne() -> bool:
	return _airborne


## Notices leaving the ground and landing again.
func _update_air(delta: float) -> void:
	_land = maxf(0.0, _land - delta)
	if is_on_floor() and velocity.y <= 0.1:
		if _airborne and _air_time > 0.15:   # not for little steps down
			_land = Tuning.JUMP_LAND_TIME
		_airborne = false
		_air_time = 0.0
	else:
		_air_time += delta
		if _air_time > 0.12:
			_airborne = true


func _clear_jump() -> void:
	_jump_crouch = 0.0
	_airborne = false
	_air_time = 0.0
	_land = 0.0


## The food or drink in your right hand while you eat or drink it.
func _show_item_prop(on: bool) -> void:
	if on and (_item_prop == null or not is_instance_valid(_item_prop) or _item_prop_art != _consume_art):
		if _item_prop != null and is_instance_valid(_item_prop):
			_item_prop.queue_free()
		_item_prop = Node3D.new()
		_item_prop.name = "HandItem"
		_model.forearm_r.add_child(_item_prop)
		_item_prop.position = Vector3(0, -CharacterModel.FOREARM - 0.02, -0.05)
		var art := ItemArt.build(_consume_art)
		art.scale = Vector3.ONE * 0.2
		_item_prop.add_child(art)
		_item_prop_art = _consume_art
	if _item_prop != null and is_instance_valid(_item_prop):
		_item_prop.visible = on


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
	var stand_at := Tuning.RAGDOLL_TIME - 0.6
	if input_enabled and Input.is_action_just_pressed("jump") and can_skip_knockdown():
		_knock_time = stand_at
	if _model.is_ragdoll():
		# the body flops on its own; we (and the camera) follow it, then get up where it stopped
		var at := _model.ragdoll_ground_position()
		global_position = global_position.lerp(at, 1.0 - exp(-12.0 * delta))
		velocity = Vector3.ZERO
		if _knock_time >= stand_at:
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
	var lying := _knock_time < stand_at
	var k := 1.0 - exp(-10.0 * delta)
	_model.rotation.x = lerpf(_model.rotation.x, -1.45 if lying else 0.0, k)
	_model.position.y = lerpf(_model.position.y, 0.18 if lying else 0.0, k)
	_model.walk(0.0, 0.0)
	if _knock_time >= Tuning.RAGDOLL_TIME:
		_model.rotation.x = 0.0
		_model.position.y = 0.0
		state = State.ON_FOOT
		got_up.emit()


func _apply_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= GRAVITY * delta


# --- Called by the game ------------------------------------------------------

## Hide/disable the on-foot body while riding (the motor shows a rider model).
func set_riding(on: bool) -> void:
	_model.stop_ragdoll()
	_clear_jump()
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


func can_skip_knockdown() -> bool:
	return state == State.KNOCKED_DOWN and _knock_time >= Tuning.RAGDOLL_SKIP_AFTER \
		and _knock_time < Tuning.RAGDOLL_TIME - 0.6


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
