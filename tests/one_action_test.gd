extends Node
## One thing at a time: the phone, petting and carrying use your hands, so no punching then;
## reading the phone on foot goes straight to first person.
## Run:  godot --headless --path . res://tests/one_action_test.tscn
var game: Node3D
var _step := 0
var _frames := 0
var _problems := 0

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
	_frames += 1
	if _frames < 30:
		return
	var c: Combat = game.combat
	match _step:
		0:
			game.cam.set_view(0)
			c.player_punch()
			_check(c._punch_t >= 0.0, "a normal punch works")
			_check(not game.cam.is_first_person(), "third person to start with")
			game.hud.phone.open(false)   # Tab while punching
			_step = 1
			_frames = 25
		1:
			_check(c._punch_t < 0.0, "opening the phone stops the punch")
			c.player_punch()
			_check(c._punch_t < 0.0, "can't punch with the phone open")
			c.player_dodge()
			_check(c._dodge <= 0.0, "can't dodge with the phone open")
			_check(game.cam.is_first_person(), "phone on foot: first person")
			_check(not game.cam.camera == null, "camera exists")
			game.hud.phone.close()
			_step = 2
			_frames = 25
		2:
			_check(not game.cam.is_first_person(), "phone closed: back to your own view")
			c.player_punch()
			_check(c._punch_t >= 0.0, "punching works again")
			game.pet_care._stroke_left = 1.0   # start petting in the middle of the punch
			_step = 3
			_frames = 25
		3:
			_check(c._punch_t < 0.0, "petting stops the punch")
			c.player_punch()
			_check(c._punch_t < 0.0, "can't punch while petting")
			game.pet_care._stroke_left = 0.0
			game.hud.phone.open(false)
			_step = 4
			_frames = 25
		4:
			game.hud.phone.close()
			game.pet_care._stroke_left = 0.0
			c._stance = 3.0
			c.stand_down()
			_check(not c.is_in_combat() and c._punch_t < 0.0, "stand_down drops the fight")
			c._stance = 3.0
			game._toggle_phone()
			_check(not game.hud.phone.is_open, "can't open the phone while fighting")
			c.stand_down()
			game._toggle_phone()
			_check(game.hud.phone.is_open, "the phone opens when the fight is over")
			game.hud.phone.close()
			_step = 5
			_frames = 25
		5:
			# eating / drinking: hands busy, then the bite does you good
			var water: Dictionary = (Economy.FOOD_ITEMS[0] as Dictionary).duplicate(true)
			GameState.thirst = 20.0
			game.player.start_consuming(water, true, "water")
			_check(game.player.is_consuming(), "drinking has started")
			c.player_punch()
			_check(c._punch_t < 0.0, "can't punch while drinking")
			game._toggle_phone()
			_check(not game.hud.phone.is_open, "can't open the phone while drinking")
			_check(not game._can_use_food(water), "can't start another snack while drinking")
			_step = 6
			_frames = -60
		6:
			_check(GameState.thirst > 40.0, "the sip did you good (thirst %.0f)" % GameState.thirst)
			_check(game.player.is_consuming(), "still drinking")
			_step = 7
			_frames = -20
		7:
			_check(not game.player.is_consuming(), "drinking is over")
			c.player_punch()
			_check(c._punch_t >= 0.0, "punching works again")
			c.stand_down()
			# interrupted before the bite: the item comes back
			var snack: Dictionary = (Economy.FOOD_ITEMS[3] as Dictionary).duplicate(true)
			var before := GameState.backpack.size()
			game.player.start_consuming(snack, false, "pandesal")
			game.player.cancel_consuming()
			_check(GameState.backpack.size() == before + 1, "interrupted food goes back in the bag")
			# B opens the backpack; away from the motor only the bag, near it bag + motor box
			var has_b := false
			for e in InputMap.action_get_events("inventory"):
				if e is InputEventKey and (e as InputEventKey).physical_keycode == KEY_B:
					has_b = true
			_check(has_b, "B is the backpack key")
			game.player.teleport(game.motor.global_position + Vector3(60, 0.2, 0))
			game._open_inventory()
			_check(game.hud.food_menu.visible and not game.hud.food_menu.box_here, "away from the motor: bag only")
			game.hud.food_menu.close_menu()
			game.player.teleport(game.motor.global_position + Vector3(-1.2, 0.2, 0))
			game._open_inventory()
			_check(game.hud.food_menu.visible and game.hud.food_menu.box_here == GameState.motor_available(), "near the motor: bag + motor box")
			game.hud.food_menu.close_menu()
			print("one action test done, ", _problems, " problem(s)")
			get_tree().quit()
