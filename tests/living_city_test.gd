extends Node
## The living-city milestone: lanes, zebra crossings, people walking (not through walls, only
## crossing at zebras), food going bad, break-ins, helmet, police search circle, map filters,
## and the F3 debug view. Headless: godot --headless --path . res://tests/living_city_test.tscn

var game: Node3D
var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.time_hours = 10.0
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	await _wait(4.0)
	var world: GameWorld = game.world
	var rg := world.road_graph

	# --- 1. Lanes -------------------------------------------------------------------
	_check(RoadRules.lanes_per_side("residential", 6.0) == 1, "side street: 1 lane per side")
	_check(RoadRules.lanes_per_side("primary", 12.0) == 2, "main road: 2 lanes per side")
	_check(RoadRules.lanes_per_side("primary", 20.0, "Lacson Street") == 3, "Lacson: 3 lanes per side")
	_check(RoadRules.lanes_per_side("primary", 40.0) <= 3, "never more than 3 per side")
	var counts := {1: 0, 2: 0, 3: 0}
	var bad_lanes := 0
	for seg: Dictionary in rg.segments:
		var l := int(seg.get("lanes", 0))
		if l < 1 or l > 3:
			bad_lanes += 1
		else:
			counts[l] += 1
	_check(bad_lanes == 0 and counts[1] > 0, "every road has 1-3 lanes per side %s" % str(counts))

	# --- 2. Zebra crossings ---------------------------------------------------------------
	_check(rg.crossings.size() > 20, "zebra crossings exist (%d)" % rg.crossings.size())

	# --- 3. People ------------------------------------------------------------------------
	await _wait(20.0)
	var peds: Array[Pedestrian] = game.pedestrians.people
	_check(peds.size() >= 2, "people out on the street at 10:00 (%d)" % peds.size())
	var in_wall := 0
	var on_road := 0
	for p: Pedestrian in peds:
		if not is_instance_valid(p) or not p.visible:
			continue
		if NpcMover.spot_blocked(p, p.global_position, 0.12, NpcMover.MASK_WORLD):
			in_wall += 1
		var piece := rg.nearest_piece(p.global_position)
		if piece.is_empty():
			continue
		var half := rg.road_width(int(piece["a"]), int(piece["b"])) * 0.5
		var off := Vector2(p.global_position.x - piece["pos"].x, p.global_position.z - piece["pos"].z).length()
		if off < half - 1.0 and rg.crossings_near(p.global_position, 6.0).is_empty():
			on_road += 1
	_check(in_wall == 0, "nobody stands inside a wall (%d)" % in_wall)
	_check(on_road == 0, "nobody walks on the road away from a crossing (%d)" % on_road)
	_check(Pedestrians.is_out_time("party_goer", 23.0) and not Pedestrians.is_out_time("day_worker", 23.0),
		"night: party-goers out, day workers home")

	# --- 6. Food going bad -----------------------------------------------------------------
	var bread: Dictionary = Economy.FOOD_ITEMS[0].duplicate(true)
	WorldRules.stamp(bread)
	_check(not WorldRules.is_expired(bread), "fresh food is good")
	bread["bought_at"] = WorldRules.now_hours() - WorldRules.shelf_hours(bread) - 1.0
	_check(WorldRules.is_expired(bread), "old food has gone bad")
	var water := {"name": "Water", "hunger": 0, "thirst": 30, "energy": 0}
	_check(WorldRules.shelf_hours(water) > 600.0, "drinks last about a month")
	GameState.backpack.clear()
	GameState.backpack.append(bread)
	var fresh: Dictionary = bread.duplicate(true)
	WorldRules.stamp(fresh)
	GameState.backpack.append(fresh)
	var menu: FoodMenu = game.hud.food_menu
	menu.open_inventory(false)
	var food_slots := menu.entries().filter(func(e: Dictionary) -> bool: return e["kind"] == "food")
	_check(food_slots.size() == 2, "expired and fresh are in separate slots")
	var got: Array = []
	var grab := func(it: Dictionary) -> void: got.append(it)
	menu.item_chosen.connect(grab)
	for i in food_slots.size():
		if WorldRules.is_expired(food_slots[i]["item"]):
			menu.choose(menu.entries().find(food_slots[i]))
	menu.item_chosen.disconnect(grab)
	_check(got.size() == 1 and bool(got[0].get("_expired", false)) and GameState.backpack.size() == 2,
		"expired food can't be eaten (stays to throw away)")
	menu.close_menu()
	menu.open_menu("Water", "drinks")
	var all_drinks := menu.entries().all(func(e: Dictionary) -> bool: return WorldRules.is_drink(e["item"]))
	_check(all_drinks and menu.entries().size() > 0, "water station sells only drinks")
	menu.close_menu()

	# --- 4. Break-in -------------------------------------------------------------------------
	var bi: BreakIn = game.break_in
	var player: Player = game.player
	_check(bi.parked.size() > 0, "motorbikes parked at homes (%d)" % bi.parked.size())
	if bi.parked.size() > 0:
		var bike: TrafficVehicle = bi.parked[0]
		_check(bike.locked, "a parked bike is locked")
		player.teleport(bike.global_position + bike.global_transform.basis.x * 1.3 + Vector3.UP * 0.2)
		await _wait(0.3)
		_check(bi.prompt().begins_with("[Hold E]"), "prompt: hold E to hotwire  (%s)" % bi.prompt())
		bi._success()
		_check(not bike.locked, "after hotwiring: unlocked")
		await _wait(0.2)
		_check(bi.try_ride(), "F rides the open bike")
		await _wait(0.5)
		_check(GameState.hot_bike and player.state == Player.State.RIDING, "riding a hot bike")
		# --- 8. Helmet ---------------------------------------------------------------------
		game.motor.speed = 0.0
		game._dismount()
		await _wait(0.3)
		GameState.helmet = "head"
		game._toggle_helmet()
		_check(GameState.helmet == "box", "G next to the motor: helmet in the box")
		game._mount()
		_check(GameState.helmet == "head", "getting on: helmet back on")
		game._dismount()

	# --- 5. Police search area on the map ---------------------------------------------------
	game.police.add_wanted(2, "break_in")
	var area: Dictionary = game.police.search_area()
	_check(not area.is_empty() and float(area["radius"]) > 0.0, "wanted: a search area")
	game.hud.set_police_search(area)
	_check(not game.hud.minimap.police_search.is_empty(), "minimap shows the search circle")
	game.police.clear_wanted()
	_check(game.police.search_area().is_empty(), "cleared: no search area")

	# --- 7. Map filters ------------------------------------------------------------------------
	var fm: Minimap = game.hud.full_map
	Minimap.show_gas = true
	game.hud.toggle_full_map()
	await _wait(0.2)
	var hit := fm._legend_hit(fm._legend_rect(2).get_center())
	_check(hit == "gas", "legend row: gas (%s)" % hit)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = fm._legend_rect(2).get_center()
	fm._gui_input(click)
	_check(not Minimap.show_gas, "clicking the legend hides gas stations")
	fm._gui_input(click)
	_check(Minimap.show_gas, "clicking again shows them")
	game.hud.toggle_full_map()

	# --- 1b. Debug view ------------------------------------------------------------------------
	game.debug_view.toggle()
	await _wait(0.6)
	_check(game.debug_view.visible and game.debug_view._lines > 10, "F3 debug view draws (%d lines)" % game.debug_view._lines)
	game.debug_view.toggle()

	print("LIVING CITY TEST DONE: %s" % ("ALL PASSED" if _fails == 0 else "%d FAILED" % _fails))
	get_tree().quit()


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
