extends Node
## Billboards and the billionaire in the real city:
##   godot --path . res://tests/billboard_look.tscn  -> user://screenshots/billboard_*.png
## Saves every advert, a street view of a board, and the billionaire out for a walk.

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
	await get_tree().create_timer(4.0).timeout

	var boards := get_tree().get_nodes_in_group("billboards")
	_check(boards.size() > 0, "billboards stand around the city (%d loaded)" % boards.size())
	var city: Node = boards[0].get_parent().get_parent()
	var painter: Billboards = city.get("_billboards")
	var views := painter.get_children()
	for i in views.size():
		(views[i] as SubViewport).get_texture().get_image().save_png("user://screenshots/billboard_ad_%d.png" % i)
	_check(views.size() == Billboards.ADS.size() + 1, "every advert was painted")

	var cam := Camera3D.new()
	cam.fov = 55.0
	add_child(cam)
	cam.current = true
	var board := boards[0] as Node3D
	for b: Node3D in boards:
		if int(b.get_meta("ad")) < 0:
			board = b
	var front := board.global_transform.basis.z.normalized()
	cam.global_position = board.global_position + front * 11.0 + Vector3(0, 2.2, 0)
	cam.look_at(board.global_position + Vector3(0, 3.4, 0))
	await _shot("billboard_street")

	var graph: RoadGraph = game.pedestrians.world.road_graph
	var ids := graph.point_ids_near(game.player.global_position, 80.0)
	var boss := Pedestrian.new()
	game.pedestrians.add_child(boss)
	boss.setup(graph, RandomNumberGenerator.new(), ids[0], graph.neighbors(ids[0])[0], true)
	await get_tree().create_timer(1.0).timeout
	var ahead := -boss.model.global_transform.basis.z.normalized()
	cam.fov = 40.0
	cam.global_position = boss.model.global_position + ahead * 3.4 + Vector3(0, 1.4, 0)
	cam.look_at(boss.model.global_position + Vector3(0, 1.1, 0))
	_check(boss.model.has_skin(), "the billionaire walks with his own model")
	await _shot("billboard_billionaire")

	var rider := Passenger.new()
	game.add_child(rider)
	rider.build(RandomNumberGenerator.new(), "Boss (Billionaire)", "billionaire", false)
	_check(rider.model.has_skin(), "the billionaire can be a passenger")
	_check(not game.booking._billionaire.is_empty(), "his lines are loaded")
	print("billboard test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1


func _shot(n: String) -> void:
	for i in 6:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % n)
