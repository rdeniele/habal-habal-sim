class_name PoliceFoot
extends AnimatableBody3D
## A police officer on foot running after you (when you're on foot and wanted). Runs about as
## fast as you jog, around walls (never through them). Right next to you while you're slow =
## caught (see Police).

const RUN := 5.2
const SHOUTS := ["Untat! Pulis!", "Indi ka magdalagan!", "Dapa! Pulis ini!"]

var target_fn: Callable
var model: CharacterModel
var _phase := 0.0
var _bubble: Label3D
var _shout := 2.0


func setup(p_target_fn: Callable) -> void:
	target_fn = p_target_fn
	model = CharacterModel.new()
	model.lod_distance = 120.0
	add_child(model)
	model.build_look({"body": "male", "skin": Color("#b97d4f"), "hair": "buzz", "hair_color": Color("#1a1410"),
		"top": "longsleeve", "top_color": Color("#1d3557"), "bottom": "pants", "bottom_color": Color("#1d3557"),
		"helmet": Color(0, 0, 0, 0), "model": CharacterModel.NPC_MODELS % ["enforcer", "m"]})
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.75
	cs.shape = cap
	cs.position.y = 0.88
	add_child(cs)
	collision_layer = Traffic.LAYER_TRAFFIC
	collision_mask = 0
	sync_to_physics = false
	LowPoly.label(self, "PULIS", Vector3(0, 2.25, 0), 0.26)
	_bubble = Label3D.new()
	_bubble.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bubble.position.y = 2.6
	_bubble.font_size = 40
	_bubble.pixel_size = 0.006
	_bubble.outline_size = 10
	_bubble.modulate = Color("#9ecbff")
	add_child(_bubble)


func _physics_process(delta: float) -> void:
	if not target_fn.is_valid():
		return
	var target: Vector3 = target_fn.call()
	var to := Vector3(target.x - global_position.x, 0, target.z - global_position.z)
	var d := to.length()
	_shout -= delta
	if _shout <= 0.0:
		_shout = randf_range(4.0, 7.0)
		_bubble.text = SHOUTS[randi() % SHOUTS.size()]
	_bubble.visible = _shout > 2.5
	if d < 1.1:
		model.pose_guard()
		return
	var speed := RUN if d > 3.0 else 2.4
	var next := NpcMover.step(self, global_position + to / d * speed * delta, speed * delta, NpcMover.MASK_SOLID)
	var moved := next - global_position
	if moved.length() > 0.001:
		rotation.y = lerp_angle(rotation.y, atan2(-moved.x, -moved.z), 1.0 - exp(-10.0 * delta))
	global_position = Vector3(next.x, 0, next.z)
	_phase += delta * speed * 2.4
	model.walk(_phase, clampf(speed / 3.0, 0.4, 1.0))
