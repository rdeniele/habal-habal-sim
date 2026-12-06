extends Node
## Bike upgrades: buying at the Motor Shop, looks, speed, storage, lights, saving.
##   godot --path . res://tests/upgrades_test.tscn   (windowed: saves upgrades_*.png)

var _fails := 0
var game: Node3D


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	GameState.reset_new_game()
	GameState.debug_skip_story()
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	GameState.time_hours = 10.0
	await _wait(2.0)
	var motor: Motorcycle = game.motor
	GameState.add_money(100000)

	game._park_motor_at("motor_shop")
	var top := motor.get_top_speed()
	var reach := motor._headlight.spot_range
	var money := GameState.money
	game.open_shop(false)
	game.hud.shop.show_upgrades = true
	game.open_shop(false)
	await _wait(0.5)
	await _shot("upgrades_shop")
	for buy: Array in [["engine", 2], ["box", 2], ["lights", 2], ["guard", 1], ["muffler", 1], ["visor", 1], ["neon", 2], ["paint", 2]]:
		game.hud.shop.upgrade_pressed.emit(buy[0], buy[1])
	game.hud.shop.close_shop()
	_check(money - GameState.money == 18000 + 7500 + 6500 + 4000 + 4500 + 1800 + 3000 + 2500, "every part was paid for")
	_check(motor.get_top_speed() > top * 1.15, "engine makes it faster")
	_check(motor._headlight.spot_range > reach, "headlight reaches farther")
	_check(Upgrades.storage_capacity() == 14, "jumbo box holds 14")
	_check((motor._paint.get_shader_parameter("paint") as Color).is_equal_approx(Color("#d4a017")), "painted gold")
	motor.damage = 0.0
	motor.take_damage(10.0)
	_check(is_equal_approx(motor.damage, 7.0), "crash guard softens damage")

	var cam := Camera3D.new()
	add_child(cam)
	var at := motor.global_position
	var fwd := motor.get_forward()
	cam.global_position = at + fwd.cross(Vector3.UP) * 2.6 + fwd * 0.8 + Vector3(0, 1.4, 0)
	cam.look_at(at + Vector3(0, 0.7, 0))
	cam.current = true
	await _wait(0.5)
	await _shot("upgrades_bike")

	var saved: Dictionary = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	GameState.from_dict(saved)
	_check(int(GameState.upgrades.get("engine", 0)) == 2, "upgrades survive saving")

	GameState.motor_storage.clear()
	GameState.upgrades.erase("box")
	GameState.backpack.clear()
	for i in 6:
		GameState.backpack.append(Economy.FOOD_ITEMS[0].duplicate(true))
	game.hud.food_menu.open_inventory(true)
	for i in 6:
		game.hud.food_menu.move_selected()
	_check(GameState.backpack.size() == 2, "what doesn't fit stays in the backpack")
	game.hud.food_menu.close_menu()
	_check(GameState.motor_storage.size() == 4, "stock box holds only 4")

	game.motor_security.archive_current()
	var record: Dictionary = GameState.missing_motors.back()
	_check(int(record["upgrades"].get("engine", 0)) == 2, "a kept bike remembers its parts")
	game._on_shop_purchase("lakbay_munti", 0, "rent")
	_check(GameState.upgrades.is_empty() and motor.upgrades.is_empty(), "a rented bike is stock")
	game.hud.shop.upgrade_pressed.emit("engine", 1)
	_check(GameState.upgrades.is_empty(), "a rented bike can't be upgraded")
	print("upgrades test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _shot(shot_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("user://screenshots/%s.png" % shot_name)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
