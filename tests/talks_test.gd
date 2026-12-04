extends Node
## Story milestone talks: unlocking, people appearing, talking, saving.
##   godot --path . res://tests/talks_test.tscn

var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	GameState.debug_skip_story()
	var game: Node3D = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	await _wait(2.0)
	var talks: Node = game.story_talks
	_check(talks.talks.size() == 10 and talks.pending("nanay").is_empty(), "nothing to say on a new game")
	GameState.today["rides"] = 10
	await _wait(1.5)
	_check(talks._people.has("nanay") and talks._people.has("rider"), "Nanay and Manong Dodo appear")
	game.player.teleport(talks._people["nanay"].global_position + Vector3(1.0, 0.2, 0))
	await _wait(0.5)
	_check(talks.try_interact() and game.hud.dialog_box.is_open, "the talk starts")
	for i in 3:
		await _wait(0.3)
		game.hud.dialog_box._finish()
		game.hud.dialog_box.advanced.emit()
	await _wait(1.5)
	_check(GameState.story_seen == ["nanay_first"] and not talks._people.has("nanay"), "heard once, then she goes in")
	_check(talks.pending("vendor").get("id", "") == "vendor_five", "the vendor has news too")
	GameState.home["driver"] = true
	_check(talks.pending("nanay").is_empty(), "talks unlock in order (lot comes first)")
	GameState.home["lot"] = true
	_check(talks.pending("nanay").get("id", "") == "nanay_lot", "buying the lot unlocks her next talk")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	GameState.from_dict(saved)
	_check(GameState.story_seen.has("nanay_first"), "heard talks survive saving")
	print("talks test done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
