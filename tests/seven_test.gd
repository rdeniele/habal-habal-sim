extends Node
## The 6/Seven store near home: it stands there, its prompt and menu use its name, and you can
## buy from it.  godot --path . res://tests/seven_test.tscn

var _fails := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	var game := (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	game.traffic.can_hit_player = false
	GameState.time_hours = 10.0
	await _wait(2.0)
	var world: GameWorld = game.world
	_check(world.seven_stores.size() > 10, "6/Seven stores around the city (%d)" % world.seven_stores.size())
	var home: Vector3 = world.get_place("home")["door"]
	var spot := world.seven_stores[0]
	for s in world.seven_stores:
		if s.distance_to(home) < spot.distance_to(home):
			spot = s
	print("  nearest one is %d m from home" % int(spot.distance_to(home)))
	var player: Player = game.player
	player.teleport(spot + Vector3(0, 0.4, 0))
	world.update_streaming(spot, true)
	await _wait(2.0)
	_check(game._near_stall() and game._stall_name() == "6/Seven", "you can buy at the 6/Seven")
	var front := Vector3.ZERO
	var best := INF
	for s: Dictionary in world.meta.get("food_stalls", []):
		var d := Vector2(float(s["x"]) - spot.x, float(s["z"]) - spot.z).length()
		if d < best:
			best = d
			front = Vector3(float(s.get("fx", 0.0)), 0, float(s.get("fz", 1.0))).normalized()
	var cam := Camera3D.new()
	cam.fov = 50.0
	game.add_child(cam)
	cam.current = true
	cam.global_position = spot + front * 6.5 + Vector3(1.5, 1.9, 0)
	cam.look_at(spot + Vector3(0, 1.8, 0) - front * 1.0)
	player.visible = false
	await _shot("seven_front")
	game.hud.food_menu.open_menu(game._stall_name())
	await _shot("seven_menu")
	_check(game.hud.food_menu.title.text == "6/Seven", "the menu says 6/Seven")
	print("seven test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1


func _shot(n: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for i in 6:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % n)
