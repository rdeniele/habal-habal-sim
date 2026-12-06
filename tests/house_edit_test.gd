extends Node
## House edit mode: B inside your house, move / turn / store / buy furniture, and it saves.

var game: Node3D
var _fails := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.time_hours = 10.0
	GameState.money = 10000
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	await _wait(3.0)
	var rooms: Interiors = game.interiors
	var ed: HouseEditor = game.house_editor

	_check(not ed.can_start(), "no edit mode out in the city")
	rooms.enter(game.world.get_place("home"))
	await _wait(1.2)
	var room := rooms.room
	game.player.teleport(room.to_global(Vector3(0, 0.2, 0.8)))
	await _wait(0.3)
	_check(room.furniture_root.get_child_count() == Homes.DEFAULT_HOUSE_LAYOUT.size(), "default furniture is in the house")
	_check(game.hud._prompt_label.text.begins_with("[B]"), "prompt says [B] edit house")
	var b := InputEventAction.new()
	b.action = "edit_mode"
	b.pressed = true
	game._unhandled_input(b)
	await _wait(0.3)
	_check(ed.active and not room.ceiling.visible and game.get_viewport().get_camera_3d() != game.cam.camera, "B: edit mode, top-down camera")
	_check(not game.player.input_enabled, "you can't walk while editing")
	await _shot("house_edit_01")

	# move the table
	var table := _piece(room, "table")
	ed.hovered = table
	ed.click()
	_check(ed.held == table, "click picks up the table")
	ed.move_held_to(_piece(room, "bed").position)
	_check(not ed.fits(table), "on the bed: red, doesn't fit")
	ed.click()
	_check(ed.held == table, "can't put it down there")
	ed.move_held_to(Vector3(0, 0, 3.0))
	_check(not ed.fits(table), "the doorway stays clear")
	ed.move_held_to(Vector3(-1.07, 0, 0.8))
	_check(table.position.x == -1.0 and table.position.z == 0.75, "snaps to the grid")
	_check(ed.fits(table), "free floor: green")
	ed.click()
	_check(ed.held == null and _has(GameState.house_layout, "table", -1.0, 0.75), "put down and saved")

	# turn it
	ed.hovered = table
	ed.rotate_piece()
	_check(int(table.get_meta("r")) == 1 and _layout_r(GameState.house_layout, "table") == 1, "R turns it")

	# store a chair, but never the only bed
	ed.hovered = _piece(room, "chair")
	ed.store_piece()
	await _wait(0.1)
	_check(GameState.house_storage == ["chair"] and GameState.house_layout.size() == Homes.DEFAULT_HOUSE_LAYOUT.size() - 1,
		"Del puts the chair in storage")
	ed.hovered = _piece(room, "bed")
	ed.store_piece()
	_check(_piece(room, "bed") != null, "the bed stays (you need it)")

	# place it again from storage (free), then buy a sofa (cheap)
	ed.take_new("chair", false)
	_check(ed.held != null and GameState.house_storage.is_empty(), "chair back in your hands")
	ed.move_held_to(Vector3(3.0, 0, -2.0))
	ed.click()
	var price := Homes.house_price("sofa")
	_check(price < int(Homes.furniture("sofa")["price"]), "house furniture is cheap (sofa %d)" % price)
	ed.take_new("sofa", true)
	_check(GameState.money == 10000 - price, "paid for the sofa")
	ed.move_held_to(Vector3(2.5, 0, -3.0))
	_check(ed.fits(ed.held), "sofa fits by the back wall")
	ed.click()
	_check(GameState.house_layout.size() == Homes.DEFAULT_HOUSE_LAYOUT.size() + 1, "layout has the sofa")

	# leave edit mode
	game._unhandled_input(b)
	await _wait(0.3)
	_check(not ed.active and room.ceiling.visible and game.get_viewport().get_camera_3d() == game.cam.camera, "B again: back to normal")
	_check(room.spots.any(func(s: Dictionary) -> bool: return s["action"] == "sleep"), "you can still sleep in the bed")

	# saved with the game
	var saved := GameState.to_dict()
	GameState.house_layout = []
	GameState.from_dict(saved)
	_check(GameState.house_layout.size() == Homes.DEFAULT_HOUSE_LAYOUT.size() + 1 and _has(GameState.house_layout, "table", -1.0, 0.75)
		and _layout_r(GameState.house_layout, "table") == 1, "layout survives saving")
	room.set_layout(GameState.house_layout)
	await _wait(0.1)
	_check(_piece(room, "sofa") != null, "the house is rebuilt from the save")

	print("HOUSE EDIT TEST DONE: %s" % ("ALL PASSED" if _fails == 0 else "%d FAILED" % _fails))
	get_tree().quit()


func _piece(room: InteriorRoom, id: String) -> Node3D:
	for p: Node3D in room.furniture_root.get_children():
		if not p.is_queued_for_deletion() and str(p.get_meta("id")) == id:
			return p
	return null


func _has(layout: Array, id: String, x: float, z: float) -> bool:
	return layout.any(func(p: Dictionary) -> bool: return p["id"] == id and is_equal_approx(p["x"], x) and is_equal_approx(p["z"], z))


func _layout_r(layout: Array, id: String) -> int:
	for p: Dictionary in layout:
		if p["id"] == id:
			return int(p["r"])
	return -1


func _shot(n: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for i in 8:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % n)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
