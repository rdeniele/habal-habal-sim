class_name Motorcycle
extends CharacterBody3D
## Arcade-style scooter. We don't simulate real wheels/suspension: we keep a single
## `speed` number and a `heading` angle, and move the body forward with move_and_slide().
## That's simpler and feels more "game-y" than VehicleBody3D for a motorcycle.
## The model faces -Z. Stats come from config/motors.gd.

signal crashed(impact_speed: float, wall_normal: Vector3)
signal ran_out_of_fuel
signal bumped(impact_speed: float)   # small hit that doesn't throw you off
signal hit_vehicle(vehicle: Node)     # ran into a traffic vehicle (road rage chance)
signal hit_person(person: Node, impact_speed: float)

const GRAVITY := 22.0
const BRAKE_DECEL := 14.0        # m/s^2 with full brake
const HANDBRAKE_DECEL := 9.0
const ROLL_DRAG := 1.6           # slowdown when you let go of the gas
const REVERSE_MAX := 2.5         # m/s, slow "walking it backwards" reverse
const BASE_TURN_RATE := 1.9      # radians/second at handling 1.0
const MAX_LEAN := 0.5            # radians (~29 degrees)
const WHEEL_RADIUS := 0.27
const MODEL_PATH := "res://assets/vehicles/scooter.glb"
const CLASSIC_PATH := "res://assets/vehicles/classic.glb"
## Render layers for first person: the headless body is seen by your eyes but not by the
## mirrors; a complete copy of you is seen only by the mirrors.
const LAYER_FP_BODY := 1 << 10
const LAYER_MIRROR_ONLY := 1 << 11
const MIX_RATE := 22050.0        # placeholder engine/horn sound sample rate
const PUSH_SPEED := 1.6          # m/s when pushing the motor with no gas
const PASSENGER_SEAT := Vector3(0, -0.07, 0.62)

var motor_id: String = ""
var stats: Dictionary = {}
var speed := 0.0          # forward speed in m/s (negative = reversing)
var heading := 0.0        # which way the motor faces (radians around Y)
var fuel_liters := 0.0
var damage := 0.0         # 0 - 100
var is_ridden := false
var speed_cap := INF      # m/s: flood, roadworks, crowds (set by CityDay)
var grip := 1.0           # below 1.0 = wet road: weaker brakes and steering
var is_fallen := false
var _stunt_airborne := false
var _off_ground := 0.0      # seconds since the wheels touched
var _hop_wait := 0.0
var _fall_speed := 0.0
var _squash := 0.0          # suspension: negative = pushed down
var _squash_speed := 0.0
var _rider_lean := 0.0
var _air_pitch := 0.0
var _gas_held := false      # gas/brake still held from takeoff (that doesn't flip you)
var throttle_input := 0.0
var steer_input := 0.0
var last_accel := 0.0     # m/s^2 this frame (negative = braking), for passenger comfort
var passenger: Node3D = null
var input_enabled := true   # false while a dialog/menu is open
var drowsiness := 0.0       # 0-1, set by Needs when energy is low: the motor drifts
var _drift_t := 0.0
var is_active := true       # false = hidden (you don't have a motor yet)
var _beacon: Label3D        # floats over the motor so you can find it again

var _lean_pivot: Node3D
var _model: Node3D
var _model_path := ""
var _fork: Node3D
var _front_wheel: Node3D
var _rear_wheel: Node3D
var _rider: CharacterModel
var _mirror_rider: CharacterModel   # you, with your head, for the side mirrors
var _fp_hidden := false
var _mirrors: Array[Dictionary] = []   # {"viewport": SubViewport, "camera": Camera3D, "glass": Node3D, "side": float}
var _mirrors_active := false
var _mirror_hold := 0.0
var _headlight: SpotLight3D
var _paint: ShaderMaterial
var _crash_cooldown := 0.0
var _bump_cooldown := 0.0

var _audio: AudioStreamPlayer3D
var _playback: AudioStreamGeneratorPlayback
var _pulse_phase := 0.0     # engine: where we are between two "putts"
var _pulse_len := 1.0       # this putt's length (slightly random = more real)
var _env := 0.0             # loudness of the current putt (decays)
var _body_phase := 0.0      # the exhaust's "boom" tone
var _lp := 0.0              # low-pass filter memory
var _lp2 := 0.0
var _rpm := 0.0             # smoothed engine speed 0..1
var _noise := RandomNumberGenerator.new()
var _horn_phase_a := 0.0
var _horn_phase_b := 0.0
var _horn_lp := 0.0


func _ready() -> void:
	collision_layer = 4     # "motorcycles" layer
	collision_mask = 1 | 8  # the world + traffic and people
	floor_snap_length = 0.4
	floor_max_angle = deg_to_rad(50.0)
	_build_beacon()

	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 1.0, 1.9)
	shape.shape = box
	shape.position = Vector3(0, 0.5, 0)
	add_child(shape)

	_paint = paint_material(Color.WHITE)
	_build_model()
	_setup_audio()
	if motor_id == "":
		setup(Motors.DEFAULT_MOTOR_ID)


## Load a motor's stats from config/motors.gd, fill the tank, fix all damage.
func setup(id: String, color_index: int = 0) -> void:
	motor_id = id
	stats = Motors.get_motor(id)
	_use_model(_path_for(stats))
	fuel_liters = float(stats["tank_liters"])
	damage = 0.0
	var colors: Array = stats["colors"]
	_stock_color = Color(str(colors[clampi(color_index, 0, colors.size() - 1)]))
	apply_upgrades({})


# --- Upgrades (bought at the Motor Shop, see config/upgrades.gd) ---------------

var upgrades: Dictionary = {}     # what is fitted on this bike
var _stock_color := Color.WHITE
var _parts: Array[Node3D] = []    # the visible add-ons
var _box_parts: Array[MeshInstance3D] = []


## Fit these parts: they show on the bike and change how it rides.
func apply_upgrades(fitted: Dictionary) -> void:
	upgrades = fitted.duplicate()
	for part in _parts:
		if is_instance_valid(part):
			part.free()
	_parts.clear()
	var paint := Upgrades.fitted(upgrades, "paint")
	set_paint(Color(str(paint["color"])) if not paint.is_empty() else _stock_color)

	var light := Upgrades.fitted(upgrades, "lights")
	_headlight.spot_range = float(light.get("range", 30.0))
	_headlight.spot_angle = float(light.get("angle", 34.0))
	_headlight.light_energy = float(light.get("energy", 5.0))
	if int(upgrades.get("lights", 0)) >= 2:
		for side: float in [-1.0, 1.0]:
			_part(_model, Vector3(0.07, 0.07, 0.06), Color.WHITE, Vector3(side * 0.17, 0.62, -0.66)) \
				.material_override = LowPoly.glow(Color("#ffe9a8"), 3.0)

	_size_box(int(upgrades.get("box", 0)))

	if int(upgrades.get("box", 0)) > 0:   # a rack holds the bigger box
		_part(_model, Vector3(0.1, 0.1, 0.42), Color("#17191d"), Vector3(0, 0.69, 0.86))
	var silver := Color("#c3c8d0")
	if int(upgrades.get("guard", 0)) > 0:
		for side: float in [-1.0, 1.0]:
			_part(_model, Vector3(0.04, 0.34, 0.04), silver, Vector3(side * 0.31, 0.47, -0.3))
			for y: float in [0.31, 0.63]:
				_part(_model, Vector3(0.2, 0.04, 0.04), silver, Vector3(side * 0.22, y, -0.3))
	if int(upgrades.get("muffler", 0)) > 0:
		_part(_model, Vector3(0.12, 0.12, 0.5), silver, Vector3(0.24, 0.36, 0.72))
		_part(_model, Vector3(0.09, 0.09, 0.04), Color("#17191d"), Vector3(0.24, 0.36, 0.98))
	if int(upgrades.get("visor", 0)) > 0:
		var visor := Node3D.new()
		_fork.add_child(visor)
		var z := -0.53 if _is_classic() else -0.48
		visor.transform = _rel_to(_fork, _lean_pivot).affine_inverse() \
			* Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-28.0)), Vector3(0, 1.22, z))
		_parts.append(visor)
		var glass := LowPoly.box(visor, Vector3(0.28, 0.16, 0.012), Color.BLACK, Vector3.ZERO)
		var tint := StandardMaterial3D.new()
		tint.albedo_color = Color(0.08, 0.1, 0.14, 0.6)
		tint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		tint.roughness = 0.1
		glass.material_override = tint
	var neon := Upgrades.fitted(upgrades, "neon")
	if not neon.is_empty():
		var color := Color(str(neon["color"]))
		var mat := LowPoly.glow(color, 3.0)
		for side: float in [-1.0, 1.0]:
			_part(_model, Vector3(0.025, 0.025, 0.7), color, Vector3(side * 0.19, 0.24, 0.05)).material_override = mat
		var lamp := OmniLight3D.new()
		lamp.light_color = color
		lamp.light_energy = 2.0
		lamp.omni_range = 2.5
		lamp.position = Vector3(0, 0.2, 0.05)
		_model.add_child(lamp)
		_parts.append(lamp)


func _part(parent: Node3D, size: Vector3, color: Color, pos: Vector3) -> MeshInstance3D:
	var box := LowPoly.box(parent, size, color, pos)
	_parts.append(box)
	return box


## The rear box grows up and backwards, so the passenger keeps the same room.
func _size_box(level: int) -> void:
	var size: Vector3 = [Vector3(0.58, 0.38, 0.48), Vector3(0.64, 0.48, 0.54), Vector3(0.72, 0.6, 0.6)][clampi(level, 0, 2)]
	var center := Vector3(0, 0.73 + size.y * 0.5, 0.64 + size.z * 0.5)
	(_box_parts[0].mesh as BoxMesh).size = size
	_box_parts[0].position = center
	(_box_parts[1].mesh as BoxMesh).size = Vector3(size.x + 0.04, 0.07, size.z + 0.04)
	_box_parts[1].position = center + Vector3(0, size.y * 0.5 + 0.03, 0)
	_box_parts[2].position = Vector3(0, 0.94, 0.66 + size.z + 0.02)


## Damage from a hit (a crash guard takes some of it).
func take_damage(amount: float) -> void:
	var guard := 0.7 if int(upgrades.get("guard", 0)) > 0 else 1.0
	damage = minf(100.0, damage + amount * guard)


func set_paint(color: Color) -> void:
	_paint.set_shader_parameter("paint", color)


## Show/hide the motor completely (no collision either). Used before you own one.
func set_active(on: bool) -> void:
	is_active = on
	visible = on
	collision_layer = 4 if on else 0
	process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


## A tag above the motor, drawn on top of everything, the same size from any distance.
func _build_beacon() -> void:
	_beacon = Label3D.new()
	_beacon.text = "YOUR MOTOR\n▼"
	_beacon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_beacon.no_depth_test = true
	_beacon.fixed_size = true
	_beacon.pixel_size = 0.0009
	_beacon.font_size = 34
	_beacon.outline_size = 10
	_beacon.modulate = Color("#ff7b54")
	_beacon.position = Vector3(0, 2.4, 0)
	_beacon.visible = false
	add_child(_beacon)


func set_beacon(on: bool) -> void:
	if _beacon != null:
		_beacon.visible = on


## Put the motor somewhere instantly, standing still.
func place(pos: Vector3, new_heading: float) -> void:
	global_position = pos
	heading = new_heading
	rotation = Vector3(0, heading, 0)
	speed = 0.0
	velocity = Vector3.ZERO
	_stunt_airborne = false
	is_fallen = false
	_off_ground = 0.0
	_squash = 0.0
	_squash_speed = 0.0
	_rider_lean = 0.0
	_air_pitch = 0.0
	if _lean_pivot != null:
		_lean_pivot.rotation.x = 0.0
		_lean_pivot.position = Vector3.ZERO
	reset_physics_interpolation()


func set_ridden(on: bool) -> void:
	is_ridden = on
	if on:
		set_beacon(false)
	_rider.visible = on
	_update_mirror_rider()
	if on:
		is_fallen = false   # picking the motor back up


## Where the rider's eyes are (for the first-person camera).
func get_head_position() -> Vector3:
	if is_ridden and _rider != null:
		return _rider.get_eye_position()   # the rider's real eyes (the body shows in first person)
	return _lean_pivot.global_transform * Vector3(0, 1.56, 0.24)


func get_lean() -> float:
	return _lean_pivot.rotation.z


## First-person camera: hide the rider body so we look out from the helmet.
## First person: keep the rider's body (hands on the grips, arms, knees), hide only the head.
func set_fp_hidden(hidden: bool) -> void:
	_fp_hidden = hidden
	_rider.visible = is_ridden
	_rider.set_first_person(hidden)
	_update_mirror_rider()


## Side mirrors only render while someone looks at them (first person). Call every frame.
func set_mirrors_active(on: bool) -> void:
	_mirror_hold = 0.25 if on else 0.0


## Two side mirrors on the handlebar. Each has a little camera looking back; its picture
## is shown (flipped like a real mirror) on the mirror glass. The model has a "MirrorL" and
## "MirrorR" spot on the back of each mirror housing, already turned to face the rider.
func _build_mirrors() -> void:
	for side: float in [-1.0, 1.0]:
		var spot := _fork.find_child("MirrorL" if side < 0.0 else "MirrorR", true, false) as Node3D
		var sv := SubViewport.new()
		sv.size = Vector2i(192, 128)
		sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(sv)
		var cam := Camera3D.new()
		cam.fov = 45.0
		cam.far = 300.0
		cam.cull_mask = 0xFFFFF & ~LAYER_FP_BODY   # mirrors see the whole you, not the headless one
		sv.add_child(cam)
		var glass := MeshInstance3D.new()
		# the same rounded outline as the mirror housing on this model
		glass.mesh = _rounded_face(0.072, 0.046, 2.2 if _is_classic() else 2.4)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_texture = sv.get_texture()
		mat.uv1_scale = Vector3(-1, 1, 1)   # mirror image (flip left/right)
		mat.uv1_offset = Vector3(1, 0, 0)
		glass.material_override = mat
		spot.add_child(glass)   # quad faces +Z = toward the rider
		_mirrors.append({"viewport": sv, "camera": cam, "glass": glass, "side": side})


## A flat rounded shape facing +Z (a superellipse, like the Blender parts: higher `n` is
## squarer, 2 is a circle / oval), with the picture stretched across it.
static func _rounded_face(half_w: float, half_h: float, n: float) -> ArrayMesh:
	var verts := PackedVector3Array([Vector3.ZERO])
	var uvs := PackedVector2Array([Vector2(0.5, 0.5)])
	var index := PackedInt32Array()
	const SIDES := 28
	for i in SIDES:
		var a := TAU * i / SIDES
		var x := signf(cos(a)) * pow(absf(cos(a)), 2.0 / n)
		var y := signf(sin(a)) * pow(absf(sin(a)), 2.0 / n)
		verts.append(Vector3(x * half_w, y * half_h, 0))
		uvs.append(Vector2(0.5 + x * 0.5, 0.5 - y * 0.5))
		index.append_array([0, 1 + (i + 1) % SIDES, 1 + i])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _update_mirrors(delta: float) -> void:
	_mirror_hold = maxf(0.0, _mirror_hold - delta)
	var on := _mirror_hold > 0.0 and is_ridden
	if on != _mirrors_active:
		_mirrors_active = on
		for m in _mirrors:
			(m["viewport"] as SubViewport).render_target_update_mode = \
				SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	if not on:
		return
	var back := -get_forward()
	for m in _mirrors:
		var glass: Node3D = m["glass"]
		var side: float = m["side"]
		var cam: Camera3D = m["camera"]
		# look backward and a little outward, like a real mirror angle
		var dir := back.rotated(Vector3.UP, -side * 0.18)
		cam.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP), glass.global_position + Vector3(0, 0.15, 0))


func set_headlight(on: bool) -> void:
	_headlight.visible = on


func fall_over() -> void:
	is_fallen = true


## Add gas. Returns how many liters actually fit.
func refuel(liters: float) -> float:
	var tank: float = stats["tank_liters"]
	var added := clampf(liters, 0.0, tank - fuel_liters)
	fuel_liters += added
	return added


func get_tank_liters() -> float:
	return float(stats["tank_liters"])


func is_out_of_fuel() -> bool:
	return fuel_liters <= 0.0


# --- Passenger ---------------------------------------------------------------

## The node passengers sit on (so they lean with the motor).
func get_seat_mount() -> Node3D:
	return _lean_pivot


func attach_passenger(p: Node3D) -> void:
	passenger = p


func detach_passenger() -> Node3D:
	var p := passenger
	passenger = null
	return p


# --- Getters for HUD and other systems ---------------------------------------

func get_top_speed() -> float:
	# Damage lowers top speed by up to 30%.
	var engine := float(Upgrades.fitted(upgrades, "engine").get("speed", 1.0))
	return float(stats.get("top_speed_kmh", 90.0)) / 3.6 * engine * (1.0 - damage * 0.003)


func get_speed_kmh() -> float:
	return absf(speed) * 3.6


## How far the gas left will take you (in-game fuel use).
func get_range_km() -> float:
	return fuel_liters * float(stats.get("km_per_liter", 50.0)) / Economy.FUEL_USE_MULTIPLIER


func get_fuel_ratio() -> float:
	return clampf(fuel_liters / float(stats["tank_liters"]), 0.0, 1.0)


func get_display_name() -> String:
	return str(stats.get("name", "Motor"))


func get_forward() -> Vector3:
	return Vector3(-sin(heading), 0.0, -cos(heading))


# --- Driving -----------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_crash_cooldown = maxf(0.0, _crash_cooldown - delta)
	_bump_cooldown = maxf(0.0, _bump_cooldown - delta)

	var throttle := 0.0
	var brake := 0.0
	var steer := 0.0
	var handbrake := false
	if is_ridden and input_enabled:
		throttle = Input.get_action_strength("accelerate")
		brake = Input.get_action_strength("brake")
		steer = Input.get_axis("steer_right", "steer_left")   # left = positive
		handbrake = Input.is_action_pressed("handbrake")
	var pushing := fuel_liters <= 0.0 and throttle > 0.0
	if fuel_liters <= 0.0:
		throttle = 0.0
	# Sleepy rider: slow side-to-side drift you have to correct.
	if drowsiness > 0.0 and is_ridden:
		_drift_t += delta
		steer = clampf(steer + sin(_drift_t * 1.3) * 0.45 * drowsiness, -1.0, 1.0)
	throttle_input = throttle
	var start_speed := speed
	steer_input = steer

	var top := get_top_speed()
	var accel: float = float(stats["acceleration"]) * float(Upgrades.fitted(upgrades, "engine").get("accel", 1.0))

	# Gas: strong pickup at low speed, fading as we reach top speed.
	if throttle > 0.0 and speed >= -0.2:
		var fade := clampf(1.0 - speed / top, 0.0, 1.0)
		speed = minf(speed + accel * throttle * (0.35 + 0.65 * fade) * delta, top)
	elif throttle > 0.0:
		speed = move_toward(speed, 0.0, BRAKE_DECEL * delta)   # stop reversing first

	# Brake, and if nearly stopped, slowly reverse.
	if brake > 0.0:
		if speed > 0.3:
			speed = move_toward(speed, 0.0, BRAKE_DECEL * brake * grip * delta)
		else:
			speed = move_toward(speed, -REVERSE_MAX, 3.0 * brake * delta)
	if pushing:
		# No gas: you can only push it at walking speed ("tulod anay!")
		speed = move_toward(speed, PUSH_SPEED, 2.0 * delta)
	elif throttle == 0.0 and brake == 0.0:
		speed = move_toward(speed, 0.0, ROLL_DRAG * delta)
	if handbrake:
		speed = move_toward(speed, 0.0, HANDBRAKE_DECEL * grip * delta)
	if is_fallen:
		speed = move_toward(speed, 0.0, 20.0 * delta)
	if speed > speed_cap:
		speed = move_toward(speed, speed_cap, 6.0 * delta)   # gentle: not a "hard brake"
	last_accel = (speed - start_speed) / delta

	# Steering: needs some speed to turn, and turns wider when going fast.
	var abs_speed := absf(speed)
	var low_speed_factor := clampf(abs_speed / 3.0, 0.0, 1.0)
	var high_speed_factor := lerpf(1.0, 0.45, clampf(abs_speed / top, 0.0, 1.0))
	var turn_rate: float = BASE_TURN_RATE * float(stats["handling"]) * low_speed_factor * high_speed_factor * lerpf(1.0, grip, 0.5)
	if handbrake:
		turn_rate *= 1.6
	if is_airborne():
		turn_rate *= Tuning.BIKE_AIR_STEER
	heading += steer * turn_rate * signf(speed) * delta
	rotation = Vector3(0, heading, 0)

	var forward := get_forward()
	if is_ridden and input_enabled and Input.is_action_just_pressed("bike_hop"):
		hop()
	if is_on_floor() and not _stunt_airborne:
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
	velocity.x = forward.x * speed
	velocity.z = forward.z * speed

	var prev_pos := global_position
	var pre_speed := speed
	move_and_slide()
	if is_on_floor() and _stunt_airborne and velocity.y <= 0.0:
		_stunt_airborne = false
	_update_air(delta, throttle - brake)
	_handle_collisions(forward, pre_speed)

	var moved := Vector2(global_position.x - prev_pos.x, global_position.z - prev_pos.z).length()
	_use_fuel(moved)
	_update_visuals(delta, steer, top)
	_update_dashboard()


## A little jump. Returns false if the motor can't hop right now.
func hop() -> bool:
	if not is_ridden or is_fallen or is_airborne() or _hop_wait > 0.0 or not is_on_floor():
		return false
	if passenger != null and not Tuning.BIKE_HOP_WITH_PASSENGER:
		return false
	_stunt_airborne = true
	velocity.y = Tuning.BIKE_HOP_SPEED
	_squash_speed = 0.6   # the suspension springs up
	return true


func is_airborne() -> bool:
	return _stunt_airborne or _off_ground > 0.12


## Tilting in the air, and the squash + lean when the wheels come down.
func _update_air(delta: float, pitch_input: float) -> void:
	_hop_wait = maxf(0.0, _hop_wait - delta)
	if is_on_floor() and velocity.y <= 0.1:
		var crash := is_ridden and _off_ground > 0.15 and (_fall_speed > Tuning.RAGDOLL_LAND_SPEED \
			or absf(wrapf(_air_pitch, -PI, PI)) > Tuning.RAGDOLL_LAND_TILT)
		if crash:   # landed badly: thrown off
			var hit := clampf(maxf(_fall_speed, absf(speed)), 4.0, 12.0)
			_air_pitch = 0.0
			_off_ground = 0.0
			_fall_speed = 0.0
			take_damage(hit * 1.5)
			speed *= 0.3
			_crash_cooldown = 1.0
			crashed.emit(hit, get_forward().cross(Vector3.UP))
		elif _off_ground > 0.15:   # a real landing, not a small bump
			_squash_speed = -_fall_speed * Tuning.BIKE_SQUASH * 14.0
			_rider_lean = minf(0.55, _fall_speed * Tuning.BIKE_LAND_LEAN)
			_hop_wait = Tuning.BIKE_HOP_COOLDOWN
		_off_ground = 0.0
		_fall_speed = 0.0
		_air_pitch = lerpf(wrapf(_air_pitch, -PI, PI), 0.0, 1.0 - exp(-12.0 * delta))
		_gas_held = pitch_input != 0.0
	else:
		_off_ground += delta
		_fall_speed = maxf(_fall_speed, -velocity.y)
		if pitch_input == 0.0:
			_gas_held = false
		if is_airborne():
			if _off_ground > Tuning.BIKE_FLIP_AFTER and pitch_input != 0.0 and not _gas_held:
				_air_pitch += pitch_input * Tuning.BIKE_FLIP_RATE * delta   # keep turning: flips
			else:
				var tilt := clampf(velocity.y * Tuning.BIKE_AIR_TILT, -0.28, 0.28) + pitch_input * Tuning.BIKE_AIR_CONTROL
				# after a flip, settle toward the nearest full turn
				var turns := roundf(_air_pitch / TAU) * TAU
				if absf(_air_pitch - turns) < Tuning.RAGDOLL_LAND_TILT:
					_air_pitch = lerpf(_air_pitch, turns + tilt, 1.0 - exp(-8.0 * delta))
	_lean_pivot.rotation.x = _air_pitch
	# a springy suspension
	_squash_speed += (-_squash * 220.0 - _squash_speed * 16.0) * delta
	_squash = clampf(_squash + _squash_speed * delta, -0.16, 0.08)
	# turn about the middle of the bike, not the ground, so a flip looks right
	var middle := Vector3(0, 0.55, 0)
	_lean_pivot.position = middle - Basis(Vector3.RIGHT, _air_pitch) * middle + Vector3(0, _squash, 0)
	_rider_lean = move_toward(_rider_lean, 0.0, delta * 1.1)
	for rider: CharacterModel in [_rider, _mirror_rider]:
		if rider != null:
			rider.ride_lean(_rider_lean)


## Give the rider a controlled upward impulse when they clear a stunt ramp.
func launch_from_stunt_ramp(upward_speed: float) -> void:
	_stunt_airborne = true
	velocity.y = maxf(velocity.y, upward_speed)


func _handle_collisions(forward: Vector3, pre_speed: float) -> void:
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var n := col.get_normal()
		if absf(n.y) > 0.6:
			continue   # that's the ground, not a wall
		# 1.0 = drove straight into it, 0.0 = just brushing along it
		var head_on := -forward.dot(n) * signf(pre_speed)
		if head_on <= 0.05:
			continue
		var impact := absf(pre_speed) * head_on
		var other := col.get_collider()
		if other is Pedestrian and is_ridden:
			hit_person.emit(other, impact)
		elif other is TrafficVehicle and is_ridden and impact > 1.0:
			hit_vehicle.emit(other)
		speed *= clampf(1.0 - head_on * 1.2, 0.0, 1.0)
		if is_ridden and impact >= Tuning.RAGDOLL_CRASH_SPEED and _crash_cooldown <= 0.0:
			_crash_cooldown = 1.0
			take_damage(impact * 1.5)
			crashed.emit(impact, Vector3(n.x, 0.0, n.z).normalized())
			return
		elif impact > 3.0 and _bump_cooldown <= 0.0:
			_bump_cooldown = 0.6
			take_damage(impact * 0.2)
			bumped.emit(impact)


func _use_fuel(meters: float) -> void:
	if fuel_liters <= 0.0 or meters <= 0.0:
		return
	var kmpl: float = stats["km_per_liter"]
	fuel_liters -= meters / 1000.0 / kmpl * Economy.FUEL_USE_MULTIPLIER
	if fuel_liters <= 0.0:
		fuel_liters = 0.0
		ran_out_of_fuel.emit()


func _update_visuals(delta: float, steer: float, top: float) -> void:
	# Lean into turns (more lean at higher speed). Lie on the side if fallen.
	var lean_target := 1.35 if is_fallen else steer * MAX_LEAN * clampf(absf(speed) / (top * 0.6), 0.0, 1.0)
	_lean_pivot.rotation.z = lerpf(_lean_pivot.rotation.z, lean_target, 1.0 - exp(-6.0 * delta))
	# Turn the handlebar (less at high speed).
	var bar := steer * 0.45 * (1.0 - clampf(absf(speed) / top, 0.0, 1.0) * 0.7)
	_fork.rotation.y = lerpf(_fork.rotation.y, bar, 1.0 - exp(-10.0 * delta))
	# Spin wheels.
	var spin := speed / WHEEL_RADIUS * delta
	_front_wheel.rotation.x -= spin
	_rear_wheel.rotation.x -= spin


# --- Model (made in Blender: tools/blender/make_bikes_lowpoly.py) -------------------

func _build_model() -> void:
	_lean_pivot = Node3D.new()
	_lean_pivot.name = "LeanPivot"
	add_child(_lean_pivot)

	_load_model(_path_for(stats))

	# Real light from the headlight, switched on at night by the DayCycle
	_headlight = SpotLight3D.new()
	_headlight.rotation_degrees = Vector3(-10, 0, 0)
	_headlight.spot_range = 30.0
	_headlight.spot_angle = 34.0
	_headlight.light_energy = 5.0
	_headlight.light_color = Color("#fff1d0")
	_headlight.visible = false
	_model.find_child("HeadlightMount", true, false).add_child(_headlight)

	# Rider model (only visible while someone is riding)
	_make_grips()
	_build_dashboard()
	_build_phone_holder()
	_build_rider()
	add_to_group("fp_hide")
	_build_mirrors()


static func _path_for(motor_stats: Dictionary) -> String:
	var fallback := "classic" if str(motor_stats.get("style", "")) == "classic" else "scooter"
	return "res://assets/vehicles/%s.glb" % str(motor_stats.get("model", fallback))


## The classic has a round speedometer and its own dashboard / visor / phone spots;
## all the other models share the scooter's.
func _is_classic() -> bool:
	return _model_path == CLASSIC_PATH


## The motorcycle's body (made in Blender). Both styles use the same part names.
func _load_model(path: String) -> void:
	_model_path = path
	_model = (load(path) as PackedScene).instantiate() as Node3D
	_model.name = "Scooter"
	_lean_pivot.add_child(_model)
	_lean_pivot.move_child(_model, 0)
	# The parts the game moves (names set in the Blender script)
	_fork = _model.find_child("Fork", true, false) as Node3D             # turns around the tilted steering axis
	_front_wheel = _model.find_child("FrontWheel", true, false) as Node3D
	_rear_wheel = _model.find_child("RearWheel", true, false) as Node3D
	_apply_model_materials(_model)
	# Rear cargo box included on both the scooter and classic motorcycle models.
	_box_parts = [
		LowPoly.box(_model, Vector3(0.58, 0.38, 0.48), Color("#303942"), Vector3(0, 0.92, 0.88)),
		LowPoly.box(_model, Vector3(0.62, 0.07, 0.52), Color("#e0a84b"), Vector3(0, 1.14, 0.88)),
		LowPoly.box(_model, Vector3(0.12, 0.12, 0.08), Color("#d7d9d6"), Vector3(0, 0.94, 1.14)),
	]
	# each bike needs its own meshes, so resizing one box doesn't resize the others
	for part in _box_parts:
		part.mesh = part.mesh.duplicate()


## Switch between the scooter and the classic motorcycle (buying or renting another one).
## The headlight, hand grips and mirrors hang on the model, so they move over too.
func _use_model(path: String) -> void:
	if _model == null or path == _model_path:
		return
	for m in _mirrors:
		(m["viewport"] as SubViewport).free()
	_mirrors.clear()
	_mirrors_active = false
	_headlight.get_parent().remove_child(_headlight)
	_model.free()
	_grips.clear()
	_load_model(path)
	_model.find_child("HeadlightMount", true, false).add_child(_headlight)
	_make_grips()
	_build_dashboard()
	_build_phone_holder()
	for rider: CharacterModel in [_rider, _mirror_rider]:
		if rider != null:
			rider.hand_targets = {"l": _grips[0], "r": _grips[1]}
	_build_mirrors()


# --- Dashboard: speed and fuel are read on the motor itself -------------------

const DASH_SEGMENTS := 8
var _dash_speed: Label3D
var _dash_fuel: Label3D
var _dash_bars: Array[MeshInstance3D] = []
var _dash_bar_mats: Array[StandardMaterial3D] = []   # [off, normal, low]


## The lit screen sits in the model's own dashboard and takes its shape: the rounded panel
## on the scooter, the round speedometer on the classic. It turns with the bars.
func _build_dashboard() -> void:
	var dash := Node3D.new()
	dash.name = "Dashboard"
	_fork.add_child(dash)
	var classic := _is_classic()
	# where the dashboard is on each model, and how it faces (see tools/blender/make_bikes_lowpoly.py)
	var spot := Vector3(0, 1.099, -0.4687) if classic else Vector3(0, 1.0815, -0.377)
	var tilted := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-110.8 if classic else -58.0)), spot)
	dash.transform = _rel_to(_fork, _lean_pivot).affine_inverse() * tilted
	var screen := MeshInstance3D.new()
	screen.mesh = _rounded_face(0.041, 0.041, 2.0) if classic else _rounded_face(0.077, 0.041, 5.0)
	var back := StandardMaterial3D.new()
	back.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	back.albedo_color = Color("#17191d")
	screen.material_override = back
	screen.position.z = -0.001
	dash.add_child(screen)
	# the numbers, scaled to fit inside that outline
	var face := Node3D.new()
	face.scale = Vector3.ONE * (0.42 if classic else 0.64)
	dash.add_child(face)
	_dash_speed = _dash_text(face, 120, Vector3(0.0 if classic else -0.025, 0.017, 0), Color("#e8fbff"))
	var unit := _dash_text(face, 30, Vector3(0.062, 0.003, 0), Color("#8fb8c4"))
	unit.text = "km/h"
	unit.visible = not classic   # no room on the small round one
	_dash_fuel = _dash_text(face, 28, Vector3(0, -0.047, 0), Color("#e8fbff"))
	_dash_bar_mats.clear()
	for color: String in ["#2b2f36", "#2ee6a6", "#ff4d5e"]:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(color)
		_dash_bar_mats.append(mat)
	_dash_bars.clear()
	var step := 0.018 if classic else 0.023
	for i in DASH_SEGMENTS:
		var bar := LowPoly.box(face, Vector3(step * 0.82, 0.014, 0.001), Color.BLACK,
			Vector3((i - (DASH_SEGMENTS - 1) * 0.5) * step, -0.025, 0))
		_dash_bars.append(bar)
	_update_dashboard()


func _dash_text(parent: Node3D, size: int, pos: Vector3, color: Color) -> Label3D:
	var l := Label3D.new()
	l.font_size = size
	l.pixel_size = 0.00045
	l.outline_size = 0
	l.modulate = color
	l.double_sided = false
	l.position = pos
	parent.add_child(l)
	return l


func _update_dashboard() -> void:
	if _dash_speed == null or stats.is_empty():
		return
	_dash_speed.text = str(int(round(get_speed_kmh())))
	var ratio := get_fuel_ratio()
	var low := ratio < 0.2
	var lit := ceili(ratio * DASH_SEGMENTS)
	for i in DASH_SEGMENTS:
		_dash_bars[i].material_override = _dash_bar_mats[0] if i >= lit else _dash_bar_mats[2 if low else 1]
	if _is_classic():
		_dash_fuel.text = "NO GAS" if ratio <= 0.0 else "%s%.1f L" % ["LOW " if low else "", fuel_liters]
	else:
		_dash_fuel.text = "NO GAS" if ratio <= 0.0 else "%sGAS %.1f L · %.0f km" % ["LOW " if low else "", fuel_liters, get_range_km()]
	_dash_fuel.modulate = Color("#ff4d5e") if low else Color("#e8fbff")


# --- Phone holder: your phone clipped to the handlebar, showing the GPS map ------

var _phone_screen: StandardMaterial3D
var _phone_texture: Texture2D
var _phone_body: Node3D          # the phone itself (not the clamps)
var _phone_in_holder := false


const PHONE_SIZE := Vector2(0.112, 0.217)   # the holder's screen, meters
const GLOVE_SCALE := 0.00052     # glove pixels -> meters
var _glove: Node3D               # your pointing hand while using the phone
var _touch: Node3D               # its wrist
var _reach_k := 0.0              # 0 = hand on the grip, 1 = at the phone


## The phone in the holder (the camera looks at this while you use it).
func get_phone_node() -> Node3D:
	return _phone_body


## Which spot (0..1) of the holder's screen is under this point of the game screen, or null.
func phone_screen_hit(camera: Camera3D, screen_pos: Vector2) -> Variant:
	if _phone_body == null or not _phone_body.is_visible_in_tree():
		return null
	var back := _phone_body.global_transform.affine_inverse()
	var from := back * camera.project_ray_origin(screen_pos)
	var dir := back.basis * camera.project_ray_normal(screen_pos)
	if absf(dir.z) < 0.0001:
		return null
	var p := from + dir * (-from.z / dir.z)
	var uv := Vector2(p.x / PHONE_SIZE.x + 0.5, 0.5 - p.y / PHONE_SIZE.y)
	return uv if Rect2(0, 0, 1, 1).has_point(uv) else null


## Your right arm leaves the grip and your gloved index finger touches the screen at `uv`.
func update_phone_hand(using: bool, uv: Vector2, tapping: bool, delta: float) -> void:
	if _rider == null or _grips.size() < 2 or _phone_body == null:
		return
	_reach_k = move_toward(_reach_k, 1.0 if using else 0.0, delta * 3.5)
	var reaching := _reach_k > 0.0
	_rider.hide_right_hand = reaching
	if _glove != null and is_instance_valid(_glove):
		_glove.visible = reaching
	if not reaching:
		_rider.hand_targets["r"] = _grips[1]
		return
	if _glove == null or not is_instance_valid(_glove):
		_glove = PhoneHand.pointing_glove()
		_fork.add_child(_glove)
		_touch = Node3D.new()   # the wrist: where the rider's arm reaches to
		_glove.add_child(_touch)
		_touch.position = PhoneHand.WRIST
		_glove.global_position = _grips[1].global_position
	var spot := Vector3((uv.x - 0.5) * PHONE_SIZE.x, (0.5 - uv.y) * PHONE_SIZE.y, 0.004 if tapping else 0.016)
	var k := smoothstep(0.0, 1.0, _reach_k)
	var goal := _grips[1].global_position.lerp(_phone_body.global_transform * spot, k)
	# pointing up and to the left, wrist held off the screen
	var turn := _phone_body.global_basis.orthonormalized() * Basis(Vector3.BACK, 0.6) * Basis(Vector3.RIGHT, -0.65)
	var at := _glove.global_position.lerp(goal, 1.0 - exp(-20.0 * delta))
	_glove.global_transform = Transform3D(turn.scaled_local(Vector3.ONE * GLOVE_SCALE), at)
	_rider.hand_targets["r"] = _touch


func set_phone_in_holder(on: bool) -> void:
	_phone_in_holder = on
	if _phone_body != null and is_instance_valid(_phone_body):
		_phone_body.visible = on


func set_phone_screen(texture: Texture2D) -> void:
	_phone_texture = texture
	if _phone_screen != null:
		_phone_screen.albedo_texture = texture


func _build_phone_holder() -> void:
	var holder := Node3D.new()
	holder.name = "PhoneHolder"
	_fork.add_child(holder)
	var z := -0.43 if _is_classic() else -0.37
	# tilted up and turned a little toward your eyes
	var tilted := Transform3D(Basis(Vector3.UP, -0.35) * Basis(Vector3.RIGHT, deg_to_rad(-40.0)), Vector3(0.18, 1.21, z))
	holder.transform = _rel_to(_fork, _lean_pivot).affine_inverse() * tilted
	var silver := Color("#c3c8d0")
	var black := Color("#17191d")
	LowPoly.box(holder, Vector3(0.025, 0.13, 0.022), black, Vector3(0, -0.12, -0.035))     # stem to the bar
	LowPoly.box(holder, Vector3(0.06, 0.09, 0.016), black, Vector3(0, -0.02, -0.026))      # back plate
	_phone_body = Node3D.new()
	_phone_body.visible = _phone_in_holder
	holder.add_child(_phone_body)
	LowPoly.box(_phone_body, Vector3(0.122, 0.231, 0.012), Color("#8b7fd6"), Vector3(0, 0, -0.008))   # purple case
	for side: float in [-1.0, 1.0]:   # silver side clamps and their arms
		LowPoly.box(holder, Vector3(0.016, 0.056, 0.03), silver, Vector3(side * 0.069, -0.005, 0.0))
		LowPoly.box(holder, Vector3(0.05, 0.016, 0.01), black, Vector3(side * 0.045, -0.005, -0.02))
		LowPoly.box(holder, Vector3(0.018, 0.022, 0.024), silver, Vector3(side * 0.028, -0.118, -0.002))   # bottom hooks
	LowPoly.box(holder, Vector3(0.09, 0.012, 0.014), black, Vector3(0, -0.128, -0.016))
	_phone_screen = StandardMaterial3D.new()
	_phone_screen.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_phone_screen.albedo_texture = _phone_texture
	var quad := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = PHONE_SIZE
	quad.mesh = mesh
	quad.material_override = _phone_screen
	quad.position.z = 0.001
	_phone_body.add_child(quad)


## Spots on the handlebar grips (they turn with the bars), for the rider's hands.
var _grips: Array[Node3D] = []


func _make_grips() -> void:
	for side: float in [-1.0, 1.0]:
		var g := Node3D.new()
		g.name = "GripL" if side < 0.0 else "GripR"
		_fork.add_child(g)
		# grip middle in the scooter's space (from tools/blender/make_bikes_lowpoly.py), into the fork's space
		var model_pos := Vector3(side * 0.3, 1.025, -0.388)
		var fork_xf := _rel_to(_fork, _lean_pivot)
		g.transform = Transform3D(Basis.IDENTITY, fork_xf.affine_inverse() * model_pos)
		_grips.append(g)


static func _rel_to(n: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	while n != null and n != root:
		t = n.transform * t
		n = n.get_parent() as Node3D
	return t


## The player sitting on the motor (same look as the player on foot).
func _build_rider() -> void:
	_rider = CharacterModel.new()
	_rider.name = "Rider"
	_lean_pivot.add_child(_rider)
	_rider.build_look(CharacterModel.rider_look(GameState.player_female))
	_rider.pose_sit()
	# the detailed model has shorter arms: sit closer to the handlebar so the hands reach
	_rider.position = Vector3(0, -0.1, 0.14 if _rider.has_skin() else 0.3)
	_rider.visible = is_ridden
	_rider.set_first_person(_fp_hidden)
	_rider.hand_targets = {"l": _grips[0], "r": _grips[1]}   # hands hold the grips (detailed model)

	_mirror_rider = CharacterModel.new()
	_mirror_rider.name = "MirrorRider"
	_mirror_rider.cast_shadows = false   # one shadow is enough
	_lean_pivot.add_child(_mirror_rider)
	_mirror_rider.build_look(CharacterModel.rider_look(GameState.player_female))
	_mirror_rider.pose_sit()
	_mirror_rider.position = _rider.position
	_mirror_rider.hand_targets = _rider.hand_targets
	_rider.set_helmet(GameState.helmet == "head")
	_mirror_rider.set_helmet(GameState.helmet == "head")
	_set_layers(_mirror_rider, LAYER_MIRROR_ONLY)
	_update_mirror_rider()


## Only in first person: show the mirror copy, and move the headless body to its own layer.
func _update_mirror_rider() -> void:
	if _mirror_rider == null:
		return
	_mirror_rider.visible = is_ridden and _fp_hidden
	_set_layers(_rider, LAYER_FP_BODY if _fp_hidden else 1)


static func _set_layers(node: Node, layers: int) -> void:
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = layers
	for c in node.get_children():
		_set_layers(c, layers)


## Helmet on the rider's head or not (GameState.helmet: "head" / "box").
func set_rider_helmet(on: bool) -> void:
	for rider: CharacterModel in [_rider, _mirror_rider]:
		if rider != null:
			rider.set_helmet(on)
	if _mirror_rider != null:
		_set_layers(_mirror_rider, LAYER_MIRROR_ONLY)


## Put the rider (and the copy the mirrors see) in a raincoat, or take it off.
func set_raincoat(on: bool) -> void:
	if _rider == null or _rider.has_raincoat() == on:
		return
	_rider.set_raincoat(on)
	if _mirror_rider != null:
		_mirror_rider.set_raincoat(on)
		_set_layers(_mirror_rider, LAYER_MIRROR_ONLY)
	_update_mirror_rider()


## Rebuild the rider (after picking male / female).
func refresh_rider() -> void:
	_rider.free()
	_mirror_rider.free()
	_mirror_rider = null
	_build_rider()


## Swap the model's materials by name: "Paint" gets the motor's color, "Body" shows its baked
## colors, the lights glow.
func _apply_model_materials(node: Node) -> void:
	dress_model(node, _paint)


# --- Flat low-poly look (see tools/blender/make_bikes_lowpoly.py) -------------------
# The models carry their light and teal shadow in vertex colors. "Body" faces have their real
# colors; "Paint" faces only say how lit they are (1 = light, 0.6 = normal, 0 = shadow) and
# the paint shader adds the bike's color with the same steps as the Blender script.

static var _body_mat: ShaderMaterial
static var _paint_shader: Shader


static func body_material() -> ShaderMaterial:
	if _body_mat == null:
		var sh := Shader.new()
		sh.code = """shader_type spatial;
void fragment() {
	ALBEDO = COLOR.rgb;   // already linear (glTF)
	ROUGHNESS = 0.8;
	SPECULAR = 0.3;
}
"""
		_body_mat = ShaderMaterial.new()
		_body_mat.shader = sh
	return _body_mat


static func paint_material(color: Color) -> ShaderMaterial:
	if _paint_shader == null:
		_paint_shader = Shader.new()
		_paint_shader.code = """shader_type spatial;
uniform vec4 paint : source_color = vec4(1.0);
vec3 to_srgb(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)); }
vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)); }
void fragment() {
	vec3 c = to_srgb(paint.rgb);
	float lit = COLOR.r;   // 1 light, ~0.32 normal (0.6 before linear), 0 shadow
	if (lit > 0.8) {
		float k = min(0.07, max(c.r, max(c.g, c.b)) * 0.12);
		c = vec3(c.r * 1.2 + k, c.g * 1.22 + k, c.b * 1.04);
	} else if (lit < 0.15) {
		c = c * 0.5 + vec3(0.03, 0.12, 0.14);   // teal shadow
	}
	ALBEDO = to_linear(clamp(c, 0.0, 1.0));
	ROUGHNESS = 0.45;
	SPECULAR = 0.45;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = _paint_shader
	mat.set_shader_parameter("paint", color)
	return mat


## Give a loaded bike model (and everything under it) its paint, baked colors and lights.
## Used for pictures and traffic bikes, where nothing else changes the colors.
static func dress_model(node: Node, paint: Material) -> void:
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			if m == null:
				continue
			match m.resource_name:
				"Paint":
					mi.set_surface_override_material(i, paint)
				"Body":
					mi.set_surface_override_material(i, body_material())
				"HeadLight":
					mi.set_surface_override_material(i, LowPoly.glow(Color("#fff6d5"), 3.0))
				"TailLight":
					mi.set_surface_override_material(i, LowPoly.glow(Color("#ff2a2a"), 2.5))
				"Signal":
					mi.set_surface_override_material(i, LowPoly.glow(Color("#ff9a1a"), 0.6))
	for c in node.get_children():
		dress_model(c, paint)


# --- Engine + horn sound, generated in code --------------------------------
# A small 4-stroke engine is a series of "putts" (one per firing). Each putt is a short
# burst (a low boom + some noise) that fades fast. Faster putts = higher revs.
# Scooters have automatic (CVT) gearboxes: revs jump up when you twist the throttle
# and then stay fairly high while the speed builds.

func _setup_audio() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.15
	_audio = AudioStreamPlayer3D.new()
	_audio.stream = gen
	_audio.unit_size = 6.0
	_audio.bus = "SFX"
	add_child(_audio)
	_audio.play()
	_playback = _audio.get_stream_playback() as AudioStreamGeneratorPlayback


func _process(delta: float) -> void:
	_update_mirrors(delta)
	if _playback == null:
		return
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return
	var horn_on := is_ridden and input_enabled and Input.is_action_pressed("horn")
	var running := is_ridden and fuel_liters > 0.0 and is_active
	var spd := clampf(absf(speed) / maxf(get_top_speed(), 1.0), 0.0, 1.0)
	var want := maxf(spd * 0.85, throttle_input * 0.55) + throttle_input * 0.15
	_rpm = lerpf(_rpm, want, minf(1.0, delta * (6.0 if want > _rpm else 2.5)))
	var fire_hz := 13.0 + _rpm * 62.0        # putts per second (idle ~800 rpm .. ~4500 rpm)
	var vol := (0.22 + throttle_input * 0.12) if running else 0.0
	var decay := exp(-1.0 / (MIX_RATE * (0.018 - _rpm * 0.008)))
	var tone := 1.0 - _rpm * 0.25
	var bright := 0.12 + throttle_input * 0.18 + _rpm * 0.1
	var buf := PackedVector2Array()
	buf.resize(frames)
	for i in frames:
		var s := 0.0
		if vol > 0.0:
			_pulse_phase += fire_hz / MIX_RATE
			if _pulse_phase >= _pulse_len:
				_pulse_phase -= _pulse_len
				_pulse_len = _noise.randf_range(0.93, 1.07)   # engines are never perfectly even
				_env = 1.0
			_body_phase = fmod(_body_phase + fire_hz * 2.6 * tone / MIX_RATE, 1.0)
			var raw := (sin(TAU * _body_phase) * 0.75 + _noise.randf_range(-1.0, 1.0) * 0.45) * _env
			_env *= decay
			_lp += bright * (raw - _lp)
			_lp2 += bright * (_lp - _lp2)
			s += _lp2 * vol * 2.2
		if horn_on:
			# scooter horn: two buzzy notes, softened by a filter
			_horn_phase_a = fmod(_horn_phase_a + 415.0 / MIX_RATE, 1.0)
			_horn_phase_b = fmod(_horn_phase_b + 520.0 / MIX_RATE, 1.0)
			var h := ((1.0 if _horn_phase_a < 0.5 else -1.0) + (1.0 if _horn_phase_b < 0.5 else -1.0)) * 0.12
			_horn_lp += 0.3 * (h - _horn_lp)
			s += _horn_lp
		buf[i] = Vector2(s, s)
	_playback.push_buffer(buf)
