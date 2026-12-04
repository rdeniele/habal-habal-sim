extends Node
## Speed and fuel on the motorcycle's dashboard, and city news written on the phone.
##   godot --path . res://tests/dashboard_test.tscn   (saves dash_*.png)

var _fails := 0
var game: Node3D


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.cam._preset = 3   # first person (not saved to your settings)
	game.traffic.can_hit_player = false
	GameState.time_hours = 10.0
	await _wait(8.0)
	var phone: Phone = game.hud.phone
	var motor: Motorcycle = game.motor
	_check(phone.is_open and not phone.has_mouse, "news makes the phone peek")
	await _shot("dash_news")
	await _wait(10.0)
	_check(not phone.is_open, "phone puts itself away")

	game.player.teleport(motor.global_position + Vector3(-1.5, 0.2, 0))
	game._toggle_ride()
	for id: String in [Motors.DEFAULT_MOTOR_ID, "bayani_100"]:
		motor.setup(id)
		await _wait(0.5)
		Input.action_press("accelerate")
		await _wait(1.5)
		_check(int(motor._dash_speed.text) > 0, "%s dashboard shows speed %s" % [id, motor._dash_speed.text])
		await _shot("dash_" + id)
		Input.action_release("accelerate")
		motor.speed = 0.0
		await _wait(0.3)
	_check(not game.hud.minimap.visible and game.hud.mount_map.world != null, "no corner map; the holder has one")
	await _shot("dash_holder")

	# the phone: home screen and apps
	phone.open(true)
	phone.open_app("home")
	await _wait(0.6)
	await _shot("phone_home")
	for id: String in ["sakay", "maps", "news", "challenges"]:
		phone._on_app_icon(id)
		await _wait(0.5)
		await _shot("phone_" + id)
	_check(phone.app == "info", "apps open")
	phone.open(true)
	phone.open_app("maps")
	_check(phone.app == "maps" and not phone.ride_map.visible, "the Maps app opens")
	phone.open_app("sakay")
	game.hud.update_map(motor.global_position, 0.0, 0.0, PackedVector3Array([motor.global_position,
		motor.global_position + Vector3(60, 0, 40)]), true, motor.global_position + Vector3(60, 0, 40), Color.GREEN, true)
	_check(phone.ride_map.visible and phone.ride_map.has_target and not phone.map.has_target,
		"booking route is on the Sakay map, not the Maps app")
	phone.open(true)
	phone.open_app("home")
	await _wait(1.2)
	_check(phone.docked and not game.hud._hand_front.visible and game.cam.focus != null,
		"riding: no pop-up, you look at the phone in the holder")
	_check(motor._glove.visible and motor._rider.hide_right_hand, "pointing glove replaces the open hand")
	await _shot("holder_home")
	# click the Maps icon on the 3D screen
	var icon: Button = phone._pages["home"].find_children("*", "Button", true, false)[1]
	var uv := icon.get_global_rect().get_center() / Vector2(320, 620)
	var spot: Vector3 = motor.get_phone_node().global_transform * Vector3((uv.x - 0.5) * Motorcycle.PHONE_SIZE.x,
		(0.5 - uv.y) * Motorcycle.PHONE_SIZE.y, 0.0)
	var at: Vector2 = game.cam.camera.unproject_position(spot)
	for pressed: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.position = at
		get_viewport().push_input(click, true)
		await _wait(0.1)
	await _wait(0.6)
	_check(phone.app == "maps", "tapping the holder screen opens Maps (%s)" % phone.app)
	await _shot("holder_maps")
	phone.close()
	await _wait(0.8)
	_check(game.cam.focus == null and not motor._glove.visible, "closing it, you look up again, hand back")
	motor.speed = 0.0
	if game.player.state == Player.State.RIDING:
		game._dismount()
	phone.open(true)
	phone.open_app("home")
	await _wait(1.0)
	_check(game.hud._hand_front.visible and not phone.docked and game.player.phone_out and not motor._phone_body.visible,
		"on foot you hold the phone and the holder is empty")
	_check(not game._hands.visible, "no spare fists while holding the phone")
	await _shot("phone_in_hand")
	game.cam._preset = 0   # third person (not saved to your settings)
	await _wait(1.0)
	await _shot("phone_in_hand_3rd")
	game.cam._preset = 3
	game._mount()
	phone.close()
	await _wait(0.5)
	motor.fuel_liters = 0.4
	await _wait(0.5)
	_check(motor._dash_fuel.text.begins_with("LOW"), "low fuel warning on the dashboard")
	await _shot("dash_low")
	print("dashboard test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _shot(shot_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % shot_name)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1
