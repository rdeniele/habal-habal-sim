extends Node
## Street talk: E next to a person starts a talk, topics come in Hiligaynon, "End conversation" ends it,
## and the hands are busy while talking.
## Run:  godot --headless --path . res://tests/chat_test.tscn
var game: Node3D
var _f := 0
var _problems := 0
var _ped: Pedestrian

func _check(ok: bool, what: String) -> void:
	print("  ", "PASS" if ok else "FAIL", "  ", what)
	if not ok:
		_problems += 1

func _ready() -> void:
	GameState.debug_skip_story()
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0

func _physics_process(_d: float) -> void:
	_f += 1
	var dlg: DialogBox = game.hud.dialog_box
	if _f >= 52 and _f < 200 and dlg.is_open:
		# answers can be one or two lines: click through them, and take "End conversation" when offered
		if dlg._mode == "choose":
			dlg._pick(dlg._choices.get_child_count() - 1)
		elif dlg._mode == "say":
			print("  they say: ", dlg._text.text)
			dlg._finish()
			dlg.advanced.emit()
	match _f:
		40:
			# put a person right beside you
			var p := Pedestrian.new()
			game.pedestrians.add_child(p)
			var g: RoadGraph = game.world.road_graph
			var ids := g.point_ids_near(game.player.global_position, 150.0)
			p.setup(g, RandomNumberGenerator.new(), ids[0], g.neighbors(ids[0])[0])
			game.pedestrians.people.append(p)
			_ped = p
		42:
			# people walk on the sidewalk by themselves: stand next to where this one is
			game.player.teleport(_ped.global_position + Vector3(1.2, 0.2, 0))
		43:
			var near: Pedestrian = game.chat.nearest()
			_check(near != null, "a person next to you can be talked to")
			_check(game.chat.prompt() == "[E]  Talk", "the prompt says [E] Talk")
			_check(game.chat.try_interact(), "E starts the talk")
		44:
			_check(game.chat.is_talking() and dlg.is_open, "the dialog is open")
			_check(game._busy_with() == "talking", "talking uses your hands")
			game.combat.player_punch()
			_check(game.combat._punch_t < 0.0, "can't punch while talking")
			game._toggle_phone()
			_check(not game.hud.phone.is_open, "can't open the phone while talking")
			print("  opening line: ", dlg._text.text)
			var choices: Array = []
			for b in dlg._choices.get_children():
				choices.append((b as Button).text)
			print("  options: ", choices)
			_check(choices.size() == 4, "three topics and an end option")
			_check((choices[3] as String).ends_with("End conversation"), "the last option ends the talk")
			dlg._pick(0)   # ask the first topic
		50:
			print("  after a topic: ", dlg._text.text)
			_check(dlg.is_open, "they answer")
		200:
			_check(not game.chat.is_talking(), "the talk is over")
			_check(game._busy_with() == "", "hands are free again")
			print("chat test done, ", _problems, " problem(s)")
			get_tree().quit()
