extends Node
## The backpack / motor box screen, the shop screen and the money rule.

var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	GameState.motor_mode = "own"
	var menu := FoodMenu.new()
	add_child(menu)
	var got: Array = []
	menu.item_chosen.connect(func(item: Dictionary) -> void: got.append(item))
	var water: Dictionary = Economy.FOOD_ITEMS[0]
	var piaya: Dictionary = Economy.FOOD_ITEMS[4]
	for item: Dictionary in [water, water, piaya]:
		GameState.backpack.append(item.duplicate(true))

	menu.open_inventory(false)
	_check(menu.visible and menu._money.visible, "inventory shows your money")
	_check(menu.entries().size() == 5 and menu.entries()[0]["count"] == 2, "items stack; phone, wallet, key are there")
	menu.open_inventory(false, "box")
	_check(menu.tab == "backpack", "the box needs the motor nearby")

	menu.open_inventory(true)
	menu.move_selected()
	_check(GameState.motor_storage.size() == 1 and GameState.backpack.size() == 2, "R moves one to the box")
	menu.drop_selected()
	_check(GameState.backpack.size() == 1, "Del drops one")
	menu.choose(0)
	_check(GameState.backpack.is_empty() and got.size() == 1 and got[0]["item"]["name"] == "Piaya", "Use takes it out")

	var saved: Dictionary = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	GameState.backpack.append(piaya.duplicate(true))
	GameState.from_dict(saved)
	_check(GameState.backpack.is_empty() and GameState.motor_storage.size() == 1, "saved and loaded")

	menu.open_menu("6/Seven")
	_check(not menu._money.visible and menu.title.text == "6/Seven", "shops don't show your money")
	_check(menu.entries().size() == Economy.FOOD_ITEMS.size(), "shop lists its goods")
	for item: Dictionary in Economy.FOOD_ITEMS:
		var model := ItemArt.build(item["id"])
		_check(model.get_child_count() > 1, "picture model for %s" % item["id"])
		model.free()
	var motor := ModelThumb.make("motor:%s:%s" % [Motors.LIST[0]["id"], Motors.LIST[0]["colors"][0]], Vector2(150, 96))
	add_child(motor)
	_check(motor.texture != null, "motor picture")
	await get_tree().process_frame

	var game: Node3D = load("res://scenes/main/game.tscn").instantiate()
	add_child(game)
	await get_tree().create_timer(1.5).timeout
	var hud = game.hud
	hud.phone.open(false)
	await get_tree().create_timer(0.6).timeout
	hud.set_phone_pose(false, true, true)
	_check(hud._hand_front.visible, "first person: hand holds the phone")
	hud.set_phone_pose(false, true, false)
	_check(not hud._hand_front.visible and not hud._hand_back.visible, "third person: phone only")
	hud.shop.open_shop({"money": 100000, "mode": "none", "current_id": "", "color_index": 0, "damage": 0.0, "motor_near": false})
	await get_tree().process_frame
	hud.shop.close_shop()
	game.home_system.open_store()
	await get_tree().process_frame
	hud.home_menu.close_menu()
	hud.refuel_menu.open_menu(1.0, 4.0, 500)
	await get_tree().process_frame
	hud.refuel_menu.close_menu()
	print("inventory test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
