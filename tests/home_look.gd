extends Node
## Screenshots of the lot, the four houses, the menus and the story characters (look_*.png).
##   godot --path . res://tests/home_look.tscn

var game: Node3D
var cam: Camera3D


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.add_money(2000000)
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	GameState.time_hours = 10.0
	await _wait(3.0)
	GameState.today["rides"] = 10
	await _wait(2.0)
	await _shot("look_home_street")          # LOT sign and Nanay from your door
	cam = Camera3D.new()
	add_child(cam)
	for who: String in ["nanay", "rider"]:
		var person: Node3D = game.story_talks._people[who]
		var face: Vector3 = -person.global_basis.z
		_view(person.global_position + face * 4.0 + Vector3(0, 1.8, 0), person.global_position + Vector3(0, 1.0, 0))
		await _wait(1.0)
		await _shot("look_" + who)
	var home: Node = game.home_system
	home._open_lot_menu()
	await _wait(0.5)
	await _shot("look_menu_buy")
	home._on_chosen("buy_lot")
	game.hud.home_menu.close_menu()
	game.cam.camera.current = true
	home.enter()
	await _wait(1.0)
	await _shot("look_lot_empty")
	for key: String in ["repair", "parking", "driver"]:
		GameState.home[key] = true
	var origin: Vector3 = home.lot.global_position
	for design: Dictionary in Homes.DESIGNS:
		GameState.home["design"] = design["id"]
		GameState.home["step"] = 4
		home.lot.rebuild()
		_view(origin + Vector3(13, 10, 17), origin + Vector3(0, 2, -1))
		await _wait(0.6)
		await _shot("look_house_" + str(design["id"]))
		_view(origin + Vector3(11, 4, 3), origin + Vector3(0, 3, -2))
		await _wait(0.4)
		await _shot("look_side_" + str(design["id"]))
	GameState.home["step"] = 2
	var x := -4.5
	for f: Dictionary in Homes.FURNITURE:
		GameState.home["placed"].append({"id": f["id"], "x": x, "z": 5.0, "r": 0.0})
		x += 1.2 if f["id"] != "bed" else 1.8
	home.lot.rebuild()
	_view(origin + Vector3(0, 3.5, 11), origin + Vector3(0, 0.5, 4))
	await _wait(0.6)
	await _shot("look_furniture")
	game.cam.camera.current = true
	game.player.teleport(origin + Vector3(0, 0.2, 5.0))
	game.player.face_yaw(0.0)
	game.cam.snap_to(0.0)
	Input.action_press("accelerate")
	await _wait(0.1)
	Input.action_release("accelerate")
	await _wait(0.8)
	await _shot("look_doorway")
	home._open_lot_menu()
	await _wait(0.5)
	await _shot("look_menu_lot")
	get_tree().quit()


func _view(from: Vector3, to: Vector3) -> void:
	cam.global_position = from
	cam.look_at(to)
	cam.current = true


func _shot(shot_name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % shot_name)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
