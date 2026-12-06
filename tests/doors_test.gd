extends Node
## Walk-in doors: "[E] Sulod" at the door, a room inside, things to use, "[E] Gawas" back out.
## Also saves a picture of each room (when not headless): user://screenshots/room_*.png

var game: Node3D
var _fails := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.time_hours = 10.0
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	await _wait(3.0)
	var player: Player = game.player
	var rooms: Interiors = game.interiors

	var shops: Array = game.world.get_places_of_type("sari_sari") + game.world.get_places_of_type("karinderya")
	_check(shops.size() >= 2, "walk-in shops near home (%d)" % shops.size())

	var expect := {"home": "sleep", "motor_shop": "motor_shop", "sari_sari": "buy:Sari-sari store",
		"karinderya": "buy:Karinderya"}
	for type: String in expect:
		var list: Array = game.world.get_places_of_type(type)
		if list.is_empty():
			_check(false, "%s exists" % type)
			continue
		var place: Dictionary = list[0]
		var door: Vector3 = place["door"]
		player.teleport(door + Vector3(0, 0.2, 0))
		await _wait(0.3)
		_check(game.hud._prompt_label.text.begins_with("[E]  Sulod") if game.hud.get("_prompt_label") != null
			else rooms.prompt().begins_with("[E]  Sulod"), "%s: [E] Sulod at the door" % type)
		game._interact()
		await _wait(1.2)
		_check(rooms.inside and rooms.place.get("id") == place["id"], "%s: inside after E" % type)
		_check(player.global_position.distance_to(game.world.get_place("home")["door"]) > 300.0, "%s: room is away from the city" % type)
		_check(player.is_on_floor(), "%s: standing on the floor" % type)
		_check(not game.traffic.enabled, "%s: no traffic while inside" % type)
		await _shot("room_" + type)
		# walk up to the thing to use in this room
		var spot: Dictionary = rooms.room.spots[0]
		var fired: Array = []
		var grab := func(a: String) -> void: fired.append(a)
		rooms.action.connect(grab)
		player.teleport(rooms.room.to_global(spot["pos"]) + Vector3(0, 0.2, 0))
		await _wait(0.3)
		_check(rooms.prompt() == spot["prompt"], "%s: prompt %s" % [type, spot["prompt"]])
		rooms.action.disconnect(game._on_room_action)   # (sleeping would end the test's day)
		rooms.try_interact()
		rooms.action.disconnect(grab)
		rooms.action.connect(game._on_room_action)
		_check(fired == [expect[type]], "%s: %s" % [type, expect[type]])
		if type == "sari_sari":
			game._on_room_action(fired[0])
			_check(game.hud.food_menu.visible, "sari_sari: the store menu opens")
		_close_menus()
		await _wait(0.3)
		# back out through the door
		player.teleport(rooms.room.to_global(rooms.room.exit_point) + Vector3(0, 0.2, 0))
		await _wait(0.3)
		_check(rooms.prompt() == "[E]  Gawas  (Exit)", "%s: [E] Gawas at the inside door" % type)
		game._interact()
		await _wait(1.2)
		_check(not rooms.inside, "%s: outside again" % type)
		_check(player.global_position.distance_to(door) < 1.5, "%s: in front of the door" % type)
		_check(game.traffic.enabled, "%s: traffic back" % type)
		await _wait(0.4)

	print("DOORS TEST DONE: %s" % ("ALL PASSED" if _fails == 0 else "%d FAILED" % _fails))
	get_tree().quit()


func _close_menus() -> void:
	var hud: Node = game.hud
	if hud.food_menu.visible:
		hud.food_menu.visible = false
	if hud.shop.visible:
		hud.shop.visible = false
	if hud.end_of_day.visible:
		hud.end_of_day.visible = false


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
