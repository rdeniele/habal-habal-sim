extends Node
## Persistent parked bikes and phone-activated tracker. Rentals stay with their owner.

const UNATTENDED_SECONDS := 90.0
const CHECK_SECONDS := 30.0
const THEFT_CHANCE := 0.15
var game: Node
var selected := -2  # -2 off, -1 current bike, otherwise a saved bike index
var _unattended := 0.0
var _check := 0.0
var _bikes: Array[Motorcycle] = []


func _ready() -> void:
	_rebuild_bikes()


func _process(delta: float) -> void:
	if not GameState.story_done or game._ending_day or game.hud.is_menu_open():
		return
	if not game.motor.is_active or GameState.motor_mode != "own" or game.booking.is_busy() or game.player.state != Player.State.ON_FOOT:
		_unattended = 0.0
		_check = 0.0
		return
	if game._flat_dist(game.player.global_position, game.motor.global_position) < 40.0 or _safe_parking():
		_unattended = 0.0
		_check = 0.0
		return
	_unattended += delta
	if _unattended < UNATTENDED_SECONDS:
		return
	_check += delta
	if _check >= CHECK_SECONDS:
		_check = 0.0
		if randf() < THEFT_CHANCE:
			steal_motor()


func _safe_parking() -> bool:
	for place: Dictionary in game.world.places:
		if place["type"] in ["home", "motor_shop", "repair_shop"] and game._flat_dist(game.motor.global_position, place["door"]) < 25.0:
			return true
	return false


func _record(pos: Vector3, status: String) -> Dictionary:
	return {"uid": GameState.current_bike_uid, "id": GameState.current_motor_id, "color": GameState.motor_color_index,
		"fuel": game.motor.fuel_liters, "damage": game.motor.damage, "upgrades": GameState.upgrades.duplicate(),
		"x": pos.x, "z": pos.z, "heading": game.motor.heading, "status": status}


func steal_motor() -> bool:
	if GameState.motor_mode != "own" or not game.motor.is_active or game.booking.is_busy() or game.player.state != Player.State.ON_FOOT:
		return false
	var spots: Array = []
	for point: Dictionary in game.world.address_points:
		var distance: float = game._flat_dist(point["pos"], game.motor.global_position)
		if distance > 150.0 and distance < 650.0:
			spots.append(point["pos"])
	if spots.is_empty():
		return false
	GameState.missing_motors.append(_record(spots.pick_random(), "Stolen"))
	GameState.motor_mode = "none"
	GameState.upgrades = {}   # they left with the stolen bike
	GameState.motor_damage = 0.0
	GameState.motor_fuel = -1.0
	game.booking.go_offline()
	game.motor.set_active(false)
	selected = -2
	_unattended = 0.0
	_rebuild_bikes()
	game.hud.show_toast("MotorTag alert! Your motorcycle moved while unattended.\nOpen your phone (Tab) > Tracker to track it or buy a replacement.", 8.0)
	return true


func _position(record: Dictionary) -> Vector3:
	return Vector3(float(record["x"]), 0.2, float(record["z"]))


func _rebuild_bikes() -> void:
	for bike in _bikes:
		remove_child(bike)
		bike.queue_free()
	_bikes.clear()
	for record: Dictionary in GameState.missing_motors:
		var bike := Motorcycle.new()
		add_child(bike)
		bike.setup(str(record["id"]), int(record["color"]))
		bike.apply_upgrades(record.get("upgrades", {}))
		bike.place(_position(record), float(record.get("heading", 0.0)))
		bike.process_mode = Node.PROCESS_MODE_DISABLED
		bike.collision_layer = 0
		_bikes.append(bike)


func tracking_target() -> Dictionary:
	if selected == -1 and game.motor.is_active:
		return {"pos": game.motor.global_position, "color": Minimap.MOTOR_COLOR, "label": "MOTORTAG: YOUR MOTOR"}
	if selected >= 0 and selected < GameState.missing_motors.size():
		return {"pos": _position(GameState.missing_motors[selected]), "color": Minimap.MOTOR_COLOR, "label": "MOTORTAG: MISSING MOTOR"}
	return {}


func open_tracker() -> void:
	game.hud.phone.close()
	var action: int = await game.hud.dialog_box.choose("MotorTag", "Track a parked or stolen motorcycle, buy a replacement, or leave it for later. Each bike has a tracker fitted.", ["Find a motorcycle", "Find dealership / buy another", "Leave it for now / stop tracking"])
	if action == 1:
		selected = -2
		game._pin = {"pos": game.world.get_place("motor_shop")["door"], "label": "MOTOR SHOP"}
		game.hud.set_map_pin(true, game._pin["pos"])
	elif action == 2:
		selected = -2
	elif action == 0:
		var indexes: Array[int] = []
		if game.motor.is_active:
			indexes.append(-1)
		for i in GameState.missing_motors.size():
			indexes.append(i)
		if indexes.is_empty():
			game.hud.show_toast("No registered motorcycles. Visit the Motor Shop to buy or rent one.", 4.0)
			return
		var page := 0
		while true:
			var index := indexes[page]
			var title: String = game.motor.get_display_name() if index == -1 else str(Motors.get_motor(GameState.missing_motors[index]["id"])["name"])
			var status: String = "Current motorcycle" if index == -1 else str(GameState.missing_motors[index]["status"])
			var choice: int = await game.hud.dialog_box.choose("MotorTag", "%s - %s (%d of %d)" % [title, status, page + 1, indexes.size()], ["Track this motorcycle", "Next motorcycle", "Close"])
			if choice == 0:
				selected = index
				break
			if choice == 2:
				break
			page = (page + 1) % indexes.size()
	game._gps_timer = 0.0


func archive_current() -> void:
	GameState.missing_motors.append(_record(game.motor.global_position, "Parked"))
	selected = -2
	_rebuild_bikes()


func nearby_index() -> int:
	if game.player.state != Player.State.ON_FOOT:
		return -1
	for i in GameState.missing_motors.size():
		if game._flat_dist(game.player.global_position, _position(GameState.missing_motors[i])) < 3.2:
			return i
	return -1


func try_recover() -> bool:
	var index := nearby_index()
	if index < 0:
		return false
	if game.booking.is_busy() or GameState.motor_mode == "rent":
		game.hud.show_toast("Finish your booking and return any rental before recovering this bike.", 3.0)
		return true
	var record: Dictionary = GameState.missing_motors[index]
	GameState.missing_motors.remove_at(index)
	if game.motor.is_active and GameState.motor_mode == "own" and not GameState.hot_bike:
		GameState.missing_motors.append(_record(game.motor.global_position, "Parked"))
	GameState.hot_bike = false   # (a stolen bike you were on is left where it is)
	GameState.current_motor_id = record["id"]
	GameState.current_bike_uid = int(record.get("uid", 0))
	GameState.motor_color_index = int(record["color"])
	GameState.motor_mode = "own"
	game.motor.setup(GameState.current_motor_id, GameState.motor_color_index)
	GameState.upgrades = {}
	for key: String in record.get("upgrades", {}):
		GameState.upgrades[key] = int(record["upgrades"][key])
	game.motor.apply_upgrades(GameState.upgrades)
	game.motor.fuel_liters = float(record["fuel"])
	game.motor.damage = float(record["damage"])
	game.motor.set_active(true)
	game.motor.place(_position(record), float(record.get("heading", 0.0)))
	game._sync_motor_to_state()
	selected = -2
	_unattended = 0.0
	_rebuild_bikes()
	game.hud.show_toast("Motorcycle recovered! Press F to ride. Any other owned bike stays parked and can be found through MotorTag.", 5.0)
	return true
