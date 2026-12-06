extends Node
## Motor Shop showroom (E at a bike: card, Bakal, Kulang ang kwarta) and the garage at home
## (bought bikes wait there, the key rack swaps which one you ride, it all saves).

var game: Node3D
var _fails := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.time_hours = 10.0
	GameState.money = 300000
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	await _wait(3.0)
	var player: Player = game.player
	var rooms: Interiors = game.interiors
	var card: BikeCard = game.hud.bike_card
	var first_id := GameState.current_motor_id

	# --- the showroom ---
	rooms.enter(game.world.get_place("motor_shop"))
	await _wait(1.2)
	var bike_spots: Array = rooms.room.spots.filter(func(s: Dictionary) -> bool: return str(s["action"]).begins_with("bike:"))
	_check(bike_spots.size() >= 3 and bike_spots.size() <= 5, "showroom has %d bikes" % bike_spots.size())
	player.teleport(rooms.room.to_global(bike_spots[0]["pos"]) + Vector3(0, 0.2, 0))
	await _wait(0.3)
	_check(rooms.prompt().begins_with("[E]  Tan-awa"), "[E] Tan-awa at a bike")
	game._interact()
	await _wait(0.4)
	_check(card.visible and card.can_afford(), "the bike card opens")
	await _shot("garage_01_card")
	card.close_card()

	# not enough money
	GameState.money = 1000
	game._open_bike_card("bughaw_alon")
	await _wait(0.3)
	_check(card.visible and not card.can_afford(), "card knows you can't afford it")
	await _shot("garage_02_kulang")
	game._buy_bike("bughaw_alon", 0)
	_check(GameState.money == 1000 and GameState.garage.is_empty(), "Kulang ang kwarta: nothing bought")
	card.close_card()

	# buy one while you already ride your own: it goes to the garage
	GameState.money = 300000
	var price := int(Motors.get_motor("bughaw_alon")["price"])
	game._buy_bike("bughaw_alon", 1)
	_check(GameState.money == 300000 - price, "paid %d" % price)
	_check(GameState.garage.size() == 1 and GameState.garage[0]["id"] == "bughaw_alon", "new bike waits in the garage")
	_check(GameState.current_motor_id == first_id, "still riding the old bike")
	_check(not card.visible, "card closed after buying")

	# saving keeps the garage
	var saved := GameState.to_dict()
	GameState.garage = []
	GameState.from_dict(saved)
	_check(GameState.garage.size() == 1 and int(GameState.garage[0]["color"]) == 1 and int(GameState.garage[0]["uid"]) > 0,
		"garage survives saving")
	await rooms.leave()
	await _wait(1.2)

	# --- the garage at home ---
	game.motor.place(game.world.get_spawn()["motor_pos"], 0.0)   # the bike you ride is parked at home
	rooms.enter(game.world.get_place("home"))
	await _wait(1.2)
	var rack: Array = rooms.room.spots.filter(func(s: Dictionary) -> bool: return s["action"] == "garage")
	_check(rack.size() == 1, "house has a key rack")
	player.teleport(rooms.room.to_global(rack[0]["pos"]) + Vector3(0, 0.2, 0))
	await _wait(0.3)
	_check(rooms.prompt().begins_with("[E]  Garahe"), "[E] Garahe at the key rack")
	var old_uid := GameState.current_bike_uid
	game._ride_garage_bike(0)
	_check(GameState.current_motor_id == "bughaw_alon" and GameState.motor_color_index == 1, "now riding the new bike")
	_check(GameState.garage.size() == 1 and GameState.garage[0]["id"] == first_id and int(GameState.garage[0]["uid"]) > 0 		and (old_uid == 0 or int(GameState.garage[0]["uid"]) == old_uid),
		"old bike went into the garage")
	_check(game.motor.is_active and game._motor_at_home(), "new bike is outside the house")
	await rooms.leave()
	await _wait(1.2)

	# the bike you ride must be home before swapping
	game.motor.place(game.world.get_place("motor_shop")["door"] + Vector3(0, 0.2, 400), 0.0)
	game._open_garage()
	await _wait(0.2)
	_check(not game.hud.dialog_box.is_open and GameState.current_motor_id == "bughaw_alon", "can't swap while your bike is away")

	# no bike at all: the one you buy is yours to ride right away
	GameState.garage = []
	GameState.motor_mode = "none"
	game.motor.set_active(false)
	game._buy_bike("lakbay_liksi", 0)
	_check(GameState.motor_mode == "own" and GameState.current_motor_id == "lakbay_liksi" and GameState.garage.is_empty(),
		"first bike: ride it straight away")
	_check(GameState.current_bike_uid > 0, "it has an id for the fleet")
	game.hud.shop.close_shop()

	print("GARAGE TEST DONE: %s" % ("ALL PASSED" if _fails == 0 else "%d FAILED" % _fails))
	get_tree().quit()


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
