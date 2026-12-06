extends Node
## Phase 5: buying your lot, building the house, furniture and the garage.

const SIGN_RANGE := 2.5

var game: Node3D
var lot: HomeLot
var inside := false
var _sign: Node3D
var _return_position := Vector3.ZERO
var _menu_kind := ""             # "lot" or "store"
var _placing := ""               # furniture id in your hands
var _ghost: Node3D
var _turn := 0.0


func _ready() -> void:
	var home: Dictionary = game.world.get_place("home")
	var door: Vector3 = home["door"]
	var front: Vector3 = home["front"]
	_sign = Node3D.new()
	add_child(_sign)
	_sign.global_position = door + Vector3(-front.z, 0, front.x) * -7.0
	LowPoly.box(_sign, Vector3(0.1, 1.4, 0.1), Color("#6b4226"), Vector3(0, 0.7, 0))
	LowPoly.box(_sign, Vector3(1.2, 0.6, 0.1), Color("#ffd166"), Vector3(0, 1.5, 0))
	LowPoly.label(_sign, "LOT", Vector3(0, 2.2, 0), 0.45)
	lot = HomeLot.new()
	var area: Rect2 = game.world.get_map_rect()
	lot.position = Vector3(area.end.x + 600.0, 0.0, area.get_center().y + 200.0)
	lot.visible = false
	add_child(lot)
	game.hud.home_menu.chosen.connect(_on_chosen)


func _process(_delta: float) -> void:
	# anything that moves you away (new day, clinic, jail) also takes you off the lot
	if inside and game.player.global_position.distance_to(lot.global_position) > 60.0:
		_close_lot()
	if _ghost != null:
		var at := _spot()
		_ghost.position = Vector3(at.x, lot.floor_height(), at.z)
		_ghost.rotation.y = _turn


# --- Interacting -------------------------------------------------------------

func near_sign() -> bool:
	return not inside and game.player.state == Player.State.ON_FOOT \
		and game.player.global_position.distance_to(_sign.global_position) < SIGN_RANGE


func prompt() -> String:
	if near_sign():
		return "[E]  Go to your lot" if bool(GameState.home["lot"]) else "[E]  Lot for sale"
	if not inside:
		return ""
	if _ghost != null:
		return "[E]  Place here     [1]  Turn     [2]  Put away"
	if _near(lot.board_point):
		return "[E]  Plans, furniture and garage"
	if _near(lot.exit_point):
		return "[E]  Leave the lot"
	if _nearby_piece() >= 0:
		return "[E]  Move this furniture"
	return "Walk to the PLANS board or the GATE"


## E pressed. Returns true if it was for the lot.
func try_interact() -> bool:
	if near_sign():
		if bool(GameState.home["lot"]):
			enter()
		else:
			_open_lot_menu()
		return true
	if not inside:
		return false
	if _ghost != null:
		_place()
	elif _near(lot.board_point):
		_open_lot_menu()
	elif _near(lot.exit_point):
		leave()
	elif _nearby_piece() >= 0:
		var item: Dictionary = GameState.home["placed"].pop_at(_nearby_piece())
		GameState.home["inventory"].append(item["id"])
		lot.rebuild()
		_start_placing(str(item["id"]))
	return true


## Keys while holding furniture. Returns true if used.
func handle_input(event: InputEvent) -> bool:
	if _ghost == null:
		return false
	if event.is_action_pressed("option_1"):
		_turn += PI * 0.25
	elif event.is_action_pressed("option_2"):
		_stop_placing()   # it stays in your inventory
	else:
		return false
	return true


func enter() -> void:
	if game.booking.is_busy() or game.police.wanted > 0:
		game.hud.show_toast("Finish what you're doing first.", 2.5)
		return
	game.booking.go_offline()
	_return_position = game.player.global_position
	inside = true
	lot.visible = true
	lot.rebuild()
	game.traffic.enabled = false
	game.player.teleport(lot.to_global(Vector3(0, 0.2, 7.5)))
	game.player.face_yaw(0.0)
	game.cam.set_target(game.player, false)
	game.cam.snap_to(0.0)


func leave() -> void:
	game.player.teleport(_return_position)
	game.world.update_streaming(_return_position, true)
	game.cam.set_target(game.player, false)
	_close_lot()


func _close_lot() -> void:
	_stop_placing()
	inside = false
	lot.visible = false
	game.traffic.enabled = true


func _near(point: Vector3) -> bool:
	return game.player.global_position.distance_to(lot.to_global(point)) < 2.5


# --- Placing furniture -------------------------------------------------------

func _spot() -> Vector3:
	var yaw: float = game.player.get_facing_yaw()
	var at: Vector3 = lot.to_local(game.player.global_position) + Vector3(-sin(yaw), 0, -cos(yaw)) * 1.5
	var edge := Homes.LOT_HALF - 0.8
	return Vector3(clampf(at.x, -edge, edge), 0, clampf(at.z, -edge, edge))


func _start_placing(id: String) -> void:
	_stop_placing()
	_placing = id
	_ghost = HomeLot.make_furniture(id)
	lot.add_child(_ghost)


func _stop_placing() -> void:
	_placing = ""
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null


func _place() -> void:
	var at := _spot()
	GameState.home["inventory"].erase(_placing)
	GameState.home["placed"].append({"id": _placing, "x": at.x, "z": at.z, "r": _turn})
	_stop_placing()
	lot.rebuild()


func _nearby_piece() -> int:
	var at := _spot()
	var placed: Array = GameState.home["placed"]
	for i in placed.size():
		if Vector2(float(placed[i]["x"]) - at.x, float(placed[i]["z"]) - at.z).length() < 1.0:
			return i
	return -1


# --- Menus -------------------------------------------------------------------

func _row(text: String, action: String = "", price: int = 0, allowed: bool = true) -> Dictionary:
	if price > 0:
		text += "  -  " + Economy.format_peso(price)
	return {"text": text, "action": action, "enabled": allowed and price <= GameState.money}


func _open_lot_menu() -> void:
	_menu_kind = "lot"
	var home: Dictionary = GameState.home
	var rows: Array = []
	if not bool(home["lot"]):
		rows.append(_row("Buy the lot", "buy_lot", Homes.LOT_PRICE))
		game.hud.home_menu.open_menu("Lot for sale", "Your own piece of land beside the house.", rows)
		return
	var design: Dictionary = Homes.design(str(home["design"]))
	var step := int(home["step"])
	if step == 0:
		rows.append(_row("Choose a house (you pay one step at a time):"))
		for d: Dictionary in Homes.DESIGNS:
			var total := 0
			for p: int in d["prices"]:
				total += p
			rows.append(_row("%s (all steps %s): build the foundation" % [d["name"], Economy.format_peso(total)],
				"design:" + str(d["id"]), int(d["prices"][0])))
	elif step < Homes.STEPS.size():
		rows.append(_row("%s: %d of %d steps done" % [design["name"], step, Homes.STEPS.size()]))
		rows.append(_row("Build the %s" % str(Homes.STEPS[step]).to_lower(), "build", int(design["prices"][step])))
	else:
		rows.append(_row("%s: finished!" % design["name"]))

	rows.append(_row("--- Furniture (buy it at a mall) ---"))
	if home["inventory"].is_empty():
		rows.append(_row("Nothing waiting to be placed."))
	for id: String in home["inventory"]:
		rows.append(_row("Place: %s" % Homes.furniture(id)["name"], "place:" + id, 0, inside))
	if not home["ordered"].is_empty():
		rows.append(_row("On the way (arrives tomorrow): %d" % home["ordered"].size()))

	rows.append(_row("--- Garage ---"))
	var mid_bike: bool = GameState.motor_mode == "own" and str(Motors.get_motor(GameState.current_motor_id)["tier"]) in ["Mid", "Dream"]
	rows.append(_row("[%s] Better motor: own a Mid or Dream motor" % ("x" if mid_bike else " ")))
	var built := step > 0
	if bool(home["repair"]):
		rows.append(_row("[x] Repair station: repairs cost half"))
		var cost := _repair_cost()
		rows.append(_row("Repair my motor (park it at home)", "repair_now", cost, cost > 0 and game._motor_at_home()))
	else:
		rows.append(_row("Build a repair station", "buy_repair", Homes.REPAIR_STATION_PRICE, built))
	if bool(home["parking"]):
		rows.append(_row("[x] Extra parking"))
	else:
		rows.append(_row("Build extra parking", "buy_parking", Homes.PARKING_PRICE, built))
	if bool(home["driver"]):
		rows.append(_row("[x] Second driver: pays you %s to %s every day" % [
			Economy.format_peso(Homes.DRIVER_INCOME_MIN), Economy.format_peso(Homes.DRIVER_INCOME_MAX)]))
	else:
		rows.append(_row("Hire a second driver (needs extra parking)", "buy_driver", Homes.DRIVER_PRICE, bool(home["parking"])))
	game.hud.home_menu.open_menu("Your lot", "Your land and house.", rows)


func open_store() -> void:
	_menu_kind = "store"
	var rows: Array = []
	var has_lot := bool(GameState.home["lot"])
	if not has_lot:
		rows.append(_row("Buy a lot first: look for the LOT sign beside your house."))
	for f: Dictionary in Homes.FURNITURE:
		rows.append(_row(str(f["name"]), "order:" + str(f["id"]), int(f["price"]), has_lot))
	game.hud.home_menu.open_menu("Furniture", "Delivered to your lot tomorrow morning.", rows)


func _repair_cost() -> int:
	return int(ceil(ceil(game.motor.damage) * Economy.REPAIR_COST_PER_DAMAGE_POINT * Homes.REPAIR_STATION_DISCOUNT)) \
		if game.motor.is_active else 0


func _pay(price: int) -> bool:
	if GameState.spend(price):
		game._play(Sfx.cash())
		return true
	game.hud.show_toast("Kulang ang kwarta! (Not enough money)", 2.5)
	return false


func _on_chosen(action: String) -> void:
	if action.begins_with("hplace:") or action.begins_with("hbuy:"):
		return   # the house edit mode's menu (HouseEditor)
	var home: Dictionary = GameState.home
	var parts := action.split(":")
	var arg := parts[1] if parts.size() > 1 else ""
	match parts[0]:
		"buy_lot":
			if not bool(home["lot"]) and _pay(Homes.LOT_PRICE):
				home["lot"] = true
				game.hud.show_toast("The lot is yours! Press E at the sign to go in.", 4.0)
		"design":
			if int(home["step"]) == 0 and _pay(int(Homes.design(arg)["prices"][0])):
				home["design"] = arg
				home["step"] = 1
		"build":
			var step := int(home["step"])
			if step > 0 and step < Homes.STEPS.size() and _pay(int(Homes.design(str(home["design"]))["prices"][step])):
				home["step"] = step + 1
		"buy_repair":
			if not bool(home["repair"]) and _pay(Homes.REPAIR_STATION_PRICE):
				home["repair"] = true
		"buy_parking":
			if not bool(home["parking"]) and _pay(Homes.PARKING_PRICE):
				home["parking"] = true
		"buy_driver":
			if bool(home["parking"]) and not bool(home["driver"]) and _pay(Homes.DRIVER_PRICE):
				home["driver"] = true
		"repair_now":
			var cost := _repair_cost()
			if cost > 0 and game._motor_at_home() and _pay(cost):
				game.motor.damage = 0.0
				game._sync_motor_to_state()
				GameState.today["repairs"] = int(GameState.today["repairs"]) + cost
		"order":
			if bool(home["lot"]) and _pay(int(Homes.furniture(arg)["price"])):
				home["ordered"].append(arg)
				game.hud.show_toast("%s ordered. It arrives tomorrow." % Homes.furniture(arg)["name"], 2.5)
		"place":
			if inside and home["inventory"].has(arg):
				game.hud.home_menu.close_menu()
				_start_placing(arg)
				return
	lot.rebuild()
	if game.hud.home_menu.visible:
		if _menu_kind == "store":
			open_store()
		else:
			_open_lot_menu()


# --- New day -----------------------------------------------------------------

## Deliveries arrive and your driver hands over your share. Returns the share.
func new_day(notes: Array[String]) -> int:
	var home: Dictionary = GameState.home
	if not home["ordered"].is_empty():
		notes.append("Your furniture was delivered to your lot (%d)." % home["ordered"].size())
		home["inventory"].append_array(home["ordered"])
		home["ordered"].clear()
	if not bool(home["driver"]):
		return 0
	var share := randi_range(Homes.DRIVER_INCOME_MIN, Homes.DRIVER_INCOME_MAX)
	GameState.add_money(share)
	return share
