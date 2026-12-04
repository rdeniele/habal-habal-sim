extends Node
## Checks the newest changes: helmet fit, made-up motorcycle names, the classic motorcycles,
## old saves, and the building pictures.  godot --path . res://tests/changes_test.tscn

const REAL_BRANDS := ["honda", "yamaha", "suzuki", "kawasaki", "rusi", "kymco"]

var _fails := 0
var game: Node3D
var cam: Camera3D


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var clean := true
	for m: Dictionary in Motors.LIST:
		for brand: String in REAL_BRANDS:
			clean = clean and not str(m["name"]).to_lower().contains(brand) and not str(m["id"]).contains(brand)
	_check(clean, "no real motorcycle brands in names or ids")
	var classics := Motors.LIST.filter(func(m: Dictionary) -> bool: return str(m.get("style", "")) == "classic")
	_check(classics.size() == 2 and int(classics[0]["price"]) <= 33000, "two classic motorcycles around P30k")
	var upgraded: Dictionary = SaveManager._upgrade({"version": 1, "current_motor_id": "honda_navi"})
	_check(upgraded["current_motor_id"] == "lakbay_munti", "an old save keeps its motor under the new name")

	GameState.reset_new_game()
	GameState.debug_skip_story()
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.traffic.can_hit_player = false
	game.traffic.enabled = false
	GameState.time_hours = 10.0
	cam = Camera3D.new()
	cam.fov = 34.0
	add_child(cam)
	await _wait(3.0)

	var motor: Motorcycle = game.motor
	var player: Player = game.player
	# the classic motorcycle, ridden, with a helmet
	motor.setup("bayani_100", 0)
	motor.set_active(true)
	_check(str(motor.get("_model_path")).ends_with("classic.glb"), "buying a classic shows the classic model")
	player.teleport(motor.global_position + Vector3(1.0, 0.2, 0))
	await _wait(0.5)
	game._mount()
	await _wait(1.0)
	motor.set_physics_process(false)
	cam.current = true
	var at := motor.global_position
	var right := motor.global_transform.basis.x
	var fwd := motor.get_forward()
	for female: bool in [false, true]:
		GameState.player_female = female
		player.refresh_look()
		motor.refresh_rider()
		await _wait(0.4)
		var who := "female" if female else "male"
		cam.fov = 40.0
		cam.global_position = at + right * 3.0 + fwd * 0.5 + Vector3(0, 1.2, 0)
		cam.look_at(at + Vector3(0, 0.85, 0))
		await _shot("changes_classic_%s" % who)
		var head: Vector3 = motor.get_head_position()
		cam.fov = 30.0
		cam.global_position = head + right * 1.3 + fwd * 0.9
		cam.look_at(head + Vector3(0, 0.02, 0))
		await _shot("changes_helmet_%s" % who)
	motor.setup("lakbay_pitik", 0)
	await _wait(0.4)
	_check(str(motor.get("_model_path")).ends_with("scooter.glb"), "switching back shows the scooter")
	# the motor shop list
	game.open_shop(false)
	await _wait(0.5)
	await _shot("changes_shop")
	game.hud.shop.close_shop()
	# a street
	motor.set_physics_process(false)
	cam.fov = 70.0
	cam.current = true
	cam.global_position = at + Vector3(0, 3.2, 0) - fwd * 6.0
	cam.look_at(at + fwd * 20.0 + Vector3(0, 1.5, 0))
	await _wait(2.0)
	await _shot("changes_street")
	print("changes test done, %d problem(s)" % _fails)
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
