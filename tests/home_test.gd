extends Node
## Lot, house steps, furniture delivery and the second driver.
##   godot --path . res://tests/home_test.tscn

var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	GameState.debug_skip_story()
	var game: Node3D = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	await get_tree().create_timer(2.0).timeout
	var home: Node = game.home_system
	GameState.add_money(1000000)

	home._on_chosen("buy_lot")
	_check(bool(GameState.home["lot"]), "lot bought")
	home.enter()
	await get_tree().create_timer(0.5).timeout
	_check(home.inside and game.player.global_position.y > -1.0, "standing on the lot")
	home._on_chosen("design:kubo")
	for i in 3:
		home._on_chosen("build")
	_check(int(GameState.home["step"]) == 4, "house finished in four steps")
	home._on_chosen("order:bed")
	var notes: Array[String] = []
	_check(home.new_day(notes) == 0 and GameState.home["inventory"] == ["bed"], "bed arrives the next day")
	home._on_chosen("place:bed")
	home.try_interact()
	_check(GameState.home["placed"].size() == 1 and GameState.home["inventory"].is_empty(), "bed placed")
	home._on_chosen("buy_driver")
	_check(not bool(GameState.home["driver"]), "driver needs parking first")
	home._on_chosen("buy_parking")
	home._on_chosen("buy_driver")
	_check(home.new_day(notes) >= Homes.DRIVER_INCOME_MIN, "driver pays a share")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	GameState.from_dict(saved)
	_check(int(GameState.home["step"]) == 4 and GameState.home["placed"].size() == 1, "home survives saving")
	home.leave()
	_check(not home.inside, "left the lot")
	print("home test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
