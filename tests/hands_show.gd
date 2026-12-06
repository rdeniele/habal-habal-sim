extends Node
## Keeps the game window open ~24 s showing your fists in first person:
## guard, punches, hook, block, then the petting hand. Run: godot --path . res://tests/hands_show.tscn
var game: Node3D
var _t := 0.0

func _init() -> void:
	process_priority = 100

func _ready() -> void:
	GameState.debug_skip_story()
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0

func _process(delta: float) -> void:
	_t += delta
	game.cam._preset = 3
	if _t < 1.5:
		return
	var h: FpHands = game._hands
	var s := _t - 1.5
	if s < 5.0:
		h.update_pose(true, true, -1.0, false, false, delta)
	elif s < 10.0:
		h.update_pose(true, true, fmod(s, 0.6) / 0.6, int((s - 5.0) / 1.5) % 2 == 0, false, delta)
	elif s < 14.0:
		h.update_pose(true, true, fmod(s, 0.9) / 0.9, true, false, delta, true)
	elif s < 18.0:
		h.update_pose(true, true, -1.0, false, true, delta)
	elif s < 24.0:
		h.update_pose(true, false, -1.0, false, false, delta)
		h.stroke(s)
	else:
		get_tree().quit()
