extends Node3D
## Main gameplay scene.
## Connects the world, player, motorcycle, camera, HUD and the booking system:
## - F to get on/off the motor (only when close / stopped)
## - E to interact: refuel at a gas pump, enter places (shops open in Milestone 3)
## - Tab opens the Sakay phone, 1 / 2 accept / decline bookings
## - handles crashes (rider gets thrown off, passenger cancels)
## - runs the story/tutorial on a new game, and the Motor Shop (buy/rent/repair/sell)
## - day cycle: end the day at home (E at your door), rent, End of Day screen, auto-save
## - Esc pause menu: settings, save (at home), quit to menu

signal shop_purchased

const MOUNT_DISTANCE := 2.6
const INTERACT_DISTANCE := 3.2
const MAX_DISMOUNT_SPEED := 2.0   # m/s (~7 km/h)
const PUMP_RADIUS_RIDING := 4.5   # how close the motor must stop to the pump
const PUMP_MOTOR_RADIUS := 8.0    # on foot: motor must be parked this close to the pump
const HOME_MOTOR_RADIUS := 20.0   # motor must be parked this close to home to end the day / save
const MAIN_MENU := "res://scenes/main_menu/main_menu.tscn"
const STALL_RADIUS := 2.6         # how close to stand to a sari-sari store
const GPS_REFRESH := 0.4          # seconds between GPS route updates
const BOUNDS_CHECK := 0.25        # seconds between out-of-bounds checks

@onready var world: GameWorld = $World
@onready var player: Player = $Player
@onready var motor: Motorcycle = $Motorcycle
@onready var cam: FollowCamera = $CameraRig
@onready var hud: HUD = $HUD
@onready var booking: BookingSystem = $BookingSystem
@onready var story: Story = $Story

var day_cycle: DayCycle
var city_day: CityDay
var needs: Needs
var traffic: Traffic
var pedestrians: Pedestrians
var combat: Combat
var police: Police
var _gps_route := PackedVector3Array()
var _gps_timer := 0.0
var animals: Animals              # stray dogs and cats
var chat: Chat                   # talking to people on the street (E)
var pet_care: PetCare             # lifting, petting, adopting, the cat on your scooter
var _hands: FpHands                # your fists in first person
var _pin := {}                    # map pin: {"pos": Vector3, "label": String} (GPS takes you there)
var _gps_goal := ""               # "" / "home" / "shop": where the day-end GPS points
var _stream_timer := 0.0
var _bounds_timer := 0.0
var _last_valid := Vector3.ZERO   # last in-bounds spot (respawn point if you leave the city)
var _returning := false
var _sfx: AudioStreamPlayer
var _ambience: Ambience           # in-game sound: no music, just the world (wind, birds, sea...)
var _last_ui_open := false
var _ending_day := false
var death_chance := Economy.DEATH_CHANCE   # tests set this to 0
var is_dead := false
var motor_security: Node
var home_system: Node
var story_talks: Node
var stunt_ramp: Node
var mall_interior: MallInterior
var interiors: Interiors           # walk-in rooms: your house, shops, the motor shop
var house_editor: HouseEditor      # B inside your house: move, turn, store and buy furniture
var break_in: BreakIn              # locked homes and vehicles (hold E to break in)
var debug_view: DebugView          # F3: walkways, crossings, people's paths and colliders
var _inside_mall := false
var _mall_return_position := Vector3.ZERO


func _ready() -> void:
	player.camera = cam
	motor.setup(GameState.current_motor_id, GameState.motor_color_index)
	motor.apply_upgrades(GameState.upgrades if GameState.motor_mode == "own" else {})
	motor.set_active(GameState.motor_available())
	if GameState.motor_fuel >= 0.0:   # loaded from a save
		motor.fuel_liters = minf(GameState.motor_fuel, motor.get_tank_liters())
	motor.damage = GameState.motor_damage
	motor.crashed.connect(_on_motor_crashed)
	motor.ran_out_of_fuel.connect(_on_out_of_fuel)
	booking.setup(world, player, motor, hud, cam)
	hud.refuel_menu.amount_chosen.connect(_on_refuel_chosen)
	hud.shop.purchase.connect(_on_shop_purchase)
	hud.shop.repair_pressed.connect(_on_shop_repair)
	hud.shop.sell_pressed.connect(_on_shop_sell)
	hud.shop.upgrade_pressed.connect(_on_shop_upgrade)
	hud.shop.return_pressed.connect(_on_shop_return)
	hud.bike_card.buy.connect(_buy_bike)
	story.setup(self, world, player, motor, hud, cam, booking)
	mall_interior = MallInterior.new()
	mall_interior.position = Vector3(world.get_map_rect().end.x + 600.0, 40.0, world.get_map_rect().get_center().y)
	mall_interior.visible = false
	add_child(mall_interior)
	booking.final_ride_done.connect(_on_final_ride_done)
	hud.pause_menu.save_requested.connect(_on_save_requested)
	hud.pause_menu.quit_to_menu_requested.connect(_quit_to_menu)
	day_cycle = DayCycle.new()
	add_child(day_cycle)
	day_cycle.setup(world, motor, cam)
	needs = Needs.new()
	add_child(needs)
	needs.setup(player, motor, hud)
	needs.fainted.connect(_on_fainted)
	hud.food_menu.item_chosen.connect(_on_food_chosen)
	hud.food_menu.can_use = _can_use_food
	player.bitten.connect(_on_player_bitten)
	player.consume_cancelled.connect(_on_consume_cancelled)
	# Milestone 6: traffic, people walking, road rage + fights
	traffic = Traffic.new()
	add_child(traffic)
	traffic.setup(world, player, motor)
	pedestrians = Pedestrians.new()
	add_child(pedestrians)
	pedestrians.setup(world, traffic)
	combat = Combat.new()
	add_child(combat)
	combat.setup(self, player, motor, hud, booking, traffic, pedestrians)
	motor.hit_vehicle.connect(_on_motor_hit_vehicle)
	motor.hit_person.connect(_on_hit_person)
	traffic.vehicle_cut_off.connect(combat.on_cut_off)
	pedestrians.combat = combat
	# NPC cars crash into each other: sometimes the drivers get out and fight
	traffic.vehicles_crashed.connect(func(a: TrafficVehicle, b: TrafficVehicle) -> void:
		if randf() < 0.5:
			combat.start_npc_road_rage(a, b)
		else:
			a.honk())
	police = Police.new()
	add_child(police)
	police.setup(world, player, motor, hud, traffic)
	traffic.npc_red_light_violation.connect(police.catch_npc_red_light)
	police.wanted_changed.connect(func(stars: int) -> void: hud.set_wanted(stars, police.offenses))
	police.busted.connect(_on_busted)
	combat.assault.connect(func(where: Vector3) -> void: police.violation("fighting", where))
	animals = Animals.new()
	add_child(animals)
	animals.setup(world, player, motor)
	animals.animal_hit.connect(_on_animal_hit)
	pet_care = PetCare.new()
	add_child(pet_care)
	pet_care.setup(self, animals)
	chat = Chat.new()
	add_child(chat)
	chat.setup(self)
	combat.fight_lost.connect(_on_fight_lost)
	traffic.player_hit.connect(_on_car_hit_player)
	player.got_up.connect(_on_player_got_up)
	hud.set_map_world(world)
	motor.set_phone_screen(hud.mount_texture())
	hud.phone_hit = func(at: Vector2) -> Variant: return motor.phone_screen_hit(cam.camera, at)
	hud.full_map.clicked.connect(_on_map_clicked)
	_hands = FpHands.new()
	cam.camera.add_child(_hands)
	var look := player.get_model().get_look()
	_hands.build(look.get("skin", Color("#b97d4f")), look.get("top_color", Color("#2a9d8f")), look)
	_sfx = AudioStreamPlayer.new()
	_sfx.bus = "SFX"
	add_child(_sfx)
	# background sound: no music in the game, just the world around you
	_ambience = Ambience.new()
	_ambience.setup(world, player, motor)
	add_child(_ambience)
	respawn_at_home()
	city_day = CityDay.new()
	add_child(city_day)
	city_day.setup(self)
	motor_security = load("res://scenes/systems/motor_security.gd").new()
	motor_security.game = self
	add_child(motor_security)
	hud.phone.tracker_pressed.connect(motor_security.open_tracker)
	home_system = load("res://scenes/systems/home_system.gd").new()
	home_system.game = self
	add_child(home_system)
	story_talks = load("res://scenes/systems/story_talks.gd").new()
	story_talks.game = self
	add_child(story_talks)
	interiors = Interiors.new()
	add_child(interiors)
	interiors.setup(world, player, cam, hud)
	interiors.action.connect(_on_room_action)
	interiors.entered.connect(func(_p: Dictionary) -> void: traffic.enabled = false)
	interiors.left.connect(func(_p: Dictionary) -> void: traffic.enabled = true)
	house_editor = HouseEditor.new()
	add_child(house_editor)
	house_editor.setup(self)
	stunt_ramp = load("res://scenes/systems/stunt_ramp.gd").new()
	stunt_ramp.game = self
	add_child(stunt_ramp)
	break_in = BreakIn.new()
	add_child(break_in)
	break_in.setup(self)
	debug_view = DebugView.new()
	add_child(debug_view)
	debug_view.setup(self)
	_apply_helmet()
	_refresh_mouse(true)
	if not GameState.story_done:
		story.start()
		return
	_morning_message()


## What to do this morning (renters first need to rent at the shop next door).
func _morning_message() -> void:
	if GameState.motor_mode == "rent" and not GameState.rental_out:
		hud.show_toast("DAY %d · Good morning, %s!\nRent a motor at the Motor Shop next door, then GO ONLINE." % [GameState.day, GameState.player_name], 7.0)
		hud.set_objective("Day %d" % GameState.day, "Rent today's motor at the Motor Shop (west of your house, E at its door).")
	elif not GameState.has_motor():
		hud.show_toast("DAY %d · You have no motor. Buy or rent one at the Motor Shop." % GameState.day, 7.0)
	else:
		hud.show_toast("DAY %d · Good morning, %s!\nGet on your motor (F), then Tab and GO ONLINE." % [GameState.day, GameState.player_name], 7.0)


func _exit_tree() -> void:
	# free the ready-made people / vehicle templates (they live outside the scene)
	CharacterModel.clear_templates()
	VehicleModels.clear_cache()


func _physics_process(delta: float) -> void:
	if not _ending_day:
		GameState.advance_time(delta)
	_stream_and_bounds(delta)
	if player.state == Player.State.RIDING:
		player.global_position = motor.global_position   # keep the player "with" the motor
	# Freeze the player while a dialog / shop / license card is up.
	var blocked := hud.dialog_box.is_open or hud.license_card.visible or hud.shop.visible \
		or hud.refuel_menu.visible or hud.food_menu.visible or hud.home_menu.visible or hud.end_of_day.visible or _ending_day 		or house_editor.active
	needs.paused = _ending_day or story.active
	player.input_enabled = not blocked
	motor.input_enabled = not blocked
	_refresh_mouse()
	_update_prompt()
	_update_hud()


func _unhandled_input(event: InputEvent) -> void:
	if hud.dialog_box.is_open or hud.license_card.visible or hud.shop.visible or hud.bike_card.visible \
			or hud.end_of_day.visible or hud.home_menu.visible or _ending_day:
		return
	if house_editor.handle_input(event):
		get_viewport().set_input_as_handled()
		return
	if home_system.handle_input(event):
		return
	if hud.food_menu.visible:
		for i in 6:
			if event.is_action_pressed("option_%d" % (i + 1)):
				hud.food_menu.choose(i)
				return
		if event.is_action_pressed("pause") or event.is_action_pressed("interact") or event.is_action_pressed("inventory"):
			hud.food_menu.close_menu()
		return
	if event.is_action_pressed("inventory"):
		_open_inventory()
		return
	# the big map (opened from the phone) closes with Esc
	if hud.is_full_map_open() and event.is_action_pressed("pause"):
		hud.toggle_full_map()
		_refresh_mouse(true)
		return
	var menu := hud.refuel_menu
	# While the gas pump menu is open, it gets the keys first.
	if menu.visible:
		if event.is_action_pressed("option_1"):
			menu.choose(0)
		elif event.is_action_pressed("option_2"):
			menu.choose(1)
		elif event.is_action_pressed("option_3"):
			menu.choose(2)
		elif event.is_action_pressed("pause") or event.is_action_pressed("interact"):
			menu.close_menu()
		return

	if event.is_action_pressed("debug_view"):
		debug_view.toggle()
		return
	if event.is_action_pressed("helmet"):
		_toggle_helmet()
		return
	if event.is_action_pressed("enter_exit"):
		if pet_care.held != null:
			pet_care.ride_with_held()
		else:
			_toggle_ride()
	elif event.is_action_pressed("option_1") and pet_care.option_adopt():
		pass
	elif event.is_action_pressed("option_2") and pet_care.option_carry():
		pass
	elif event.is_action_pressed("option_3") and pet_care.option_feed():
		pass
	elif event.is_action_pressed("interact"):
		_interact()
	elif event.is_action_pressed("toggle_help"):
		hud.toggle_help()
	elif event.is_action_pressed("phone"):
		_toggle_phone()
	elif event.is_action_pressed("option_1") and booking.has_request():
		booking.accept()
	elif event.is_action_pressed("option_2") and booking.has_request():
		booking.decline()
	elif not hud.is_menu_open() and player.state == Player.State.RIDING and (event.is_action_pressed("option_1") or event.is_action_pressed("option_2")):
		if hud.choose_reply(0 if event.is_action_pressed("option_1") else 1):
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause"):
		if hud.phone.is_open:
			hud.phone.close()
			_refresh_mouse(true)
		else:
			_open_pause_menu()
	elif event.is_action_pressed("debug_respawn"):
		booking.abort_trip()
		combat.cancel()
		respawn_at_home()
		hud.show_toast("Respawned at home", 2.0)


# --- Phone & mouse -----------------------------------------------------------

## B or I: your backpack (and the motor box, when the motor is right there).
func _open_inventory() -> void:
	if hud.is_menu_open() or player.state == Player.State.KNOCKED_DOWN:
		return
	if player.state == Player.State.RIDING and absf(motor.speed) >= 0.5:
		hud.show_toast("Stop first to open your backpack.", 2.0)
		return
	var reach := GameState.motor_available() and (player.state == Player.State.RIDING or _near_motor())
	hud.food_menu.open_inventory(reach)
	_refresh_mouse(true)


## What your hands are busy with right now ("" = free): fighting, petting, carrying, eating...
func _busy_with() -> String:
	if hud.dialog_box.is_open or (chat != null and chat.is_talking()):
		return "talking"
	if combat.is_in_combat():
		return "fighting"
	if pet_care.is_petting():
		return "petting"
	if pet_care.held != null:
		return "carrying a pet"
	if player.is_consuming():
		return "eating" if not player.consume_is_drink() else "drinking"
	return ""


## Asked by the inventory before you use food or a drink. On foot it must be a quiet moment.
func _can_use_food(_item: Dictionary) -> bool:
	if player.state != Player.State.ON_FOOT:
		return true
	var busy := _busy_with()
	if busy == "" and hud.phone.is_open:
		busy = "on the phone"
	if busy != "":
		hud.show_toast("Not now, you're %s!" % busy, 1.5)
		return false
	return true


## Tab: open the phone with the mouse free (to click), or close it.
func _toggle_phone() -> void:
	var phone := hud.phone
	if phone.is_open and phone.has_mouse:
		phone.close()
	else:
		if not phone.is_open:   # one thing at a time
			var busy := _busy_with()
			if busy != "":
				hud.show_toast("Not now, you're %s!" % busy, 1.5)
				return
		phone.open(true)
	_refresh_mouse(true)


## Free the mouse while a clickable menu is open, lock it when the menu closes.
## (Only changes the mouse when the menu state changes, so Esc can still free it.)
func _refresh_mouse(force: bool = false) -> void:
	var ui_open := hud.is_menu_open() or (house_editor != null and house_editor.active)
	cam.ui_open = ui_open
	if force or ui_open != _last_ui_open:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if ui_open else Input.MOUSE_MODE_CAPTURED
	_last_ui_open = ui_open


# --- Get on / get off --------------------------------------------------------

func _toggle_ride() -> void:
	match player.state:
		Player.State.ON_FOOT:
			if _near_motor():
				_mount()
			elif break_in.try_ride():
				pass
		Player.State.RIDING:
			if absf(motor.speed) > MAX_DISMOUNT_SPEED:
				hud.show_toast("Stop first!", 2.0)
				return
			_dismount()


func _mount() -> void:
	player.set_riding(true)
	motor.set_ridden(true)
	cam.set_target(motor, true)
	if GameState.helmet == "box":
		GameState.helmet = "head"   # it's right there in the box: on it goes
		hud.show_toast("You put your helmet back on.  (G: take it off)", 2.5)
	_apply_helmet()


func _dismount() -> void:
	motor.set_ridden(false)
	player.set_riding(false)
	# Step off to the left; if blocked try the right, then behind.
	var b := motor.global_transform.basis
	var spot := motor.global_position + Vector3.UP * 0.3
	for offset: Vector3 in [Vector3(-0.95, 0, 0), Vector3(0.95, 0, 0), Vector3(0, 0, 1.5)]:
		var candidate := motor.global_position + b * offset + Vector3.UP * 0.3
		if player.is_spot_free(candidate):
			spot = candidate
			break
	player.teleport(spot)
	player.face_yaw(motor.heading)
	cam.set_target(player, false)
	if GameState.helmet == "head" and GameState.motor_available():
		hud.show_toast("[G]  Leave your helmet in the motor's box  (or keep it on)", 3.0)


func _near_motor() -> bool:
	return motor.is_active and player.global_position.distance_to(motor.global_position) < MOUNT_DISTANCE


# --- Helmet --------------------------------------------------------------------

## G: next to your motor (or stopped on it), put the helmet in its box or take it out and wear it.
func _toggle_helmet() -> void:
	if hud.is_menu_open() or not GameState.motor_available():
		return
	var on_bike := player.state == Player.State.RIDING
	if on_bike and absf(motor.speed) > 0.5:
		hud.show_toast("Stop first.", 1.5)
		return
	if not on_bike and not _near_motor():
		if GameState.helmet == "box":
			hud.show_toast("Your helmet is in the motor's box. Go to your motor (G there).", 2.5)
		return
	if GameState.helmet == "head":
		GameState.helmet = "box"
		hud.show_toast("Helmet in the motor's box." + ("\nRiding without one can get you a ticket!" if on_bike else ""), 2.5)
	else:
		GameState.helmet = "head"
		hud.show_toast("Helmet on.", 1.5)
	_apply_helmet()


## Show the helmet where it is: on your head (walking and riding) or not at all.
func _apply_helmet() -> void:
	var on := GameState.helmet == "head"
	player.get_model().set_helmet(on)
	motor.set_rider_helmet(on)


# --- Someone else's motorbike -------------------------------------------------------

## Ride off on an unlocked NPC motorbike (hotwired, or left open by its owner). Your own bike
## stays parked where it is (find it with MotorTag on the phone).
func take_npc_bike(v: TrafficVehicle) -> void:
	if not is_instance_valid(v):
		return
	if booking.is_busy():
		hud.show_toast("Finish your trip first!", 2.0)
		return
	if GameState.motor_mode == "rent" and GameState.rental_out:
		hud.show_toast("Return your rented motor first.", 2.5)
		return
	if motor.is_active and GameState.motor_mode == "own" and not GameState.hot_bike:
		motor_security.archive_current()
	var id := Motors.DEFAULT_MOTOR_ID
	for m: Dictionary in Motors.LIST:
		if str(m.get("model", "")) == v.bike_model:
			id = str(m["id"])
			break
	var pos := v.global_position
	var yaw := v.heading
	break_in.mark_taken(v)
	if v.get_parent() == traffic:
		traffic.vehicles.erase(v)
	v.queue_free()
	GameState.current_motor_id = id
	GameState.motor_color_index = randi() % 4
	GameState.motor_mode = "own"
	GameState.hot_bike = true
	GameState.current_bike_uid = 0
	GameState.upgrades = {}
	motor.setup(id, GameState.motor_color_index)
	motor.apply_upgrades({})
	motor.fuel_liters = motor.get_tank_liters() * randf_range(0.25, 0.7)
	motor.damage = 0.0
	motor.set_active(true)
	motor.place(pos + Vector3.UP * 0.2, yaw)
	_sync_motor_to_state()
	_mount()
	hud.show_toast("You took the motorbike. It's not yours:\nshops won't buy it, and police who catch you will take it back.", 4.5)


# --- Crashes & fuel ----------------------------------------------------------

func _on_motor_crashed(impact: float, wall_normal: Vector3) -> void:
	if player.state != Player.State.RIDING:
		return
	booking.on_crash(_roll_npc_death())   # passenger falls off and cancels (if any)
	story.on_crash()     # fails passenger training (if running)
	motor.set_ridden(false)
	motor.fall_over()
	# Throw the rider away from the wall, a bit up in the air.
	var from := motor.global_position + wall_normal * 1.2 + Vector3.UP * 0.9
	_get_up_at_motor = true
	player.knock_off(from, wall_normal * 3.0 + Vector3.UP * 3.5, impact, motor.get_forward() * impact)
	cam.set_target(player, false)
	if _roll_death():
		_die("You died in a motorcycle crash.")
		return
	hud.show_toast("You crashed!\nPress F near the motor to pick it up.", 3.5)


var _get_up_at_motor := false


## After a motor crash you get back up right beside the bike.
func _on_player_got_up() -> void:
	if not _get_up_at_motor:
		return
	_get_up_at_motor = false
	if is_dead or not motor.is_active:
		return
	var side := motor.get_forward().cross(Vector3.UP)
	for offset: Vector3 in [-side, side, -motor.get_forward() * 1.3, motor.get_forward() * 1.3]:
		var spot := motor.global_position + offset * 1.1 + Vector3.UP * 0.1
		if player.is_spot_free(spot):
			hud.blink()
			player.teleport(spot)
			var to := motor.global_position - spot
			player.face_yaw(atan2(-to.x, -to.z))
			return


## A moving car ran into you (on foot or on the motor).
func _on_car_hit_player(car: TrafficVehicle) -> void:
	if is_dead or _ending_day or player.state == Player.State.KNOCKED_DOWN:
		return
	if car.speed < Tuning.RAGDOLL_CAR_SPEED:   # barely moving: a honk, not a crash
		_play(Sfx.crash())
		hud.show_toast("A %s bumped you!" % car.kind, 2.0)
		return
	var push := car.forward() * car.speed
	var impact := maxf(car.speed, 4.0)
	car.crash(car.forward() * 0.5, 0.0, 3.0)
	if player.state == Player.State.RIDING:
		_get_up_at_motor = true
		booking.on_crash(_roll_npc_death())
		story.on_crash()
		motor.set_ridden(false)
		motor.fall_over()
		motor.take_damage(impact * 1.5)
	var from := player.global_position + Vector3.UP * 0.6
	player.knock_off(from, push * 0.6 + Vector3.UP * 3.5, impact, push * 0.5)
	cam.set_target(player, false)
	_play(Sfx.crash())
	if _roll_death():
		_die("You were hit by a %s." % car.kind)
		return
	hud.show_toast("A %s hit you!" % car.kind, 3.5)


func _on_fight_lost() -> void:
	if not _roll_death():
		# the winner goes through your pockets
		var taken := mini(int(maxi(GameState.money, 0) * WorldRules.FIGHT_LOST_CASH), WorldRules.FIGHT_LOST_CASH_MAX)
		GameState.add_money(-taken)
		var robbed := "\nThey took %s from your wallet." % Economy.format_peso(taken) if taken > 0 else ""
		_send_to_clinic("Natalo ka!\n(You lost the fight)", "You lost the fight and woke up at the clinic." + robbed)
		return
	var back := player.get_model().global_transform.basis.z.normalized()
	player.knock_off(player.global_position + Vector3.UP * 0.2, back * 2.0 + Vector3.UP * 2.0, 20.0)
	_die("You were beaten to death in a fist fight.")


## 50% (Economy.DEATH_CHANCE) in accidents and lost fights; never during the tutorial.
func _roll_death() -> bool:
	return not story.active and not is_dead and randf() < death_chance


## Same odds for the people you hit and your passenger.
func _roll_npc_death() -> bool:
	return not story.active and randf() < death_chance


## A stray bit you when you picked it up. Same deadly odds as other accidents.
func on_bitten(kind: String) -> void:
	_play(Sfx.punch(false))
	player.health = maxf(5.0, player.health - 15.0)
	if _roll_death():
		var back := player.get_model().global_transform.basis.z.normalized()
		player.knock_off(player.global_position + Vector3.UP * 0.2, back * 1.2 + Vector3.UP * 1.5, 6.0)
		_die("A stray %s bit you. You died of rabies." % kind)
		return
	hud.show_toast("The stray %s bit you!\nYou're lucky this time." % kind, 3.5)


## Game over: let the body fall for a moment, then show the screen.
func _die(reason: String) -> void:
	if is_dead:
		return
	is_dead = true
	_ending_day = true   # no more input, time stops
	combat.cancel()
	police.clear_wanted()
	booking.abort_trip()
	player.health = 0.0
	await get_tree().create_timer(1.6).timeout
	get_tree().paused = true
	add_child(GameOver.new(reason))


func _on_out_of_fuel() -> void:
	hud.show_toast("Out of gas!\nHold W to push it to a gas station.", 4.0)


# --- Gas station -------------------------------------------------------------

## The nearest gas pump to you (or your motor).
func _pump_position() -> Vector3:
	var here := motor.global_position if player.state == Player.State.RIDING else player.global_position
	var gas := world.nearest_place("gas_station", here)
	return gas["door"] if not gas.is_empty() else Vector3(INF, 0, INF)


## Riding: stopped at the pump. On foot: standing at the pump with the motor parked close.
func _can_refuel() -> bool:
	var pump := _pump_position()
	match player.state:
		Player.State.RIDING:
			return absf(motor.speed) < 0.6 and _flat_dist(motor.global_position, pump) < PUMP_RADIUS_RIDING
		Player.State.ON_FOOT:
			return _flat_dist(player.global_position, pump) < INTERACT_DISTANCE \
				and _flat_dist(motor.global_position, pump) < PUMP_MOTOR_RADIUS
	return false


func _open_refuel_menu() -> void:
	hud.refuel_menu.open_menu(motor.fuel_liters, motor.get_tank_liters(), GameState.money)
	_refresh_mouse()


func _on_refuel_chosen(liters: float) -> void:
	var price := float(Economy.GAS_PRICE_PER_LITER)
	# If you can't afford it all, buy what your wallet allows.
	var affordable := minf(liters, GameState.money / price)
	if affordable < 0.05:
		hud.show_toast("Not enough money!", 2.5)
		return
	var added := motor.refuel(affordable)
	var cost := int(ceil(added * price))
	GameState.add_money(-cost)
	GameState.today["gas_spent"] = int(GameState.today["gas_spent"]) + cost
	_sfx.stream = Sfx.cash()
	_sfx.play()
	hud.show_toast("Refueled: %.1f L · -%s" % [added, Economy.format_peso(cost)], 3.0)


# --- Interact with places ----------------------------------------------------

func _nearest_place() -> Dictionary:
	var best: Dictionary = {}
	var best_dist := INTERACT_DISTANCE
	for place: Dictionary in world.places:
		var door: Vector3 = place["door"]
		var d := player.global_position.distance_to(door)
		if d < best_dist:
			best_dist = d
			best = place
	return best


func _interact() -> void:
	if _inside_mall:
		if player.global_position.distance_to(mall_interior.to_global(mall_interior.exit_point)) < 3.0:
			_exit_mall()
		elif player.global_position.distance_to(mall_interior.to_global(mall_interior.checkout_point)) < 4.0:
			hud.food_menu.open_menu("Mall Grocery")
		elif player.global_position.distance_to(mall_interior.to_global(mall_interior.furniture_point)) < 3.0:
			home_system.open_store()
		else:
			hud.show_toast("Walk to the checkout or the exit first.", 2.0)
		return
	if home_system.inside:
		home_system.try_interact()
		return
	if interiors.inside:
		interiors.try_interact()
		return
	if story.try_interact():
		return
	if GameState.story_done and home_system.try_interact():
		return
	if story_talks.try_interact():
		return
	if motor_security.try_recover():
		return
	if pet_care.held != null:
		pet_care.caress()
		return
	if motor.is_active and _can_refuel():
		_open_refuel_menu()
		return
	if player.state == Player.State.RIDING:
		if absf(motor.speed) < 0.5 and GameState.motor_available():
			hud.food_menu.open_storage()
		else:
			hud.show_toast("Stop first to open the motorcycle storage box.", 2.0)
		return
	if pet_care.try_interact():
		return
	if player.state != Player.State.ON_FOOT:
		return
	if _near_stall():
		hud.food_menu.open_menu(_stall_name(), "drinks" if _at_water_station() else "")
		return
	if interiors.try_interact():   # walk in through a door
		return
	if break_in.try_interact():   # someone else's locked door / vehicle (hold E)
		return
	if chat.try_interact():   # someone next to you: talk
		return
	var place := _nearest_place()
	if place.is_empty():
		return
	match str(place["id"]):
		"mall_sm", "mall_ayala":
			_enter_mall()
		"gas_station":
			hud.show_toast("Park your motor near the pump first (or ride in and stop at the pump).", 3.0)
		"repair_shop":
			_visit_mechanic(place["door"])
		"motor_shop":
			if story.active:
				hud.show_toast("Finish what you're doing first.", 2.0)
			else:
				open_shop(false)
		"home":
			_try_end_day()
		_:
			hud.show_toast("%s\nClosed for now. Opens later." % place["name"], 3.0)


## You used something inside a room (see Interiors / InteriorRoom).
func _on_room_action(what: String) -> void:
	if what == "sleep":
		_try_end_day()
	elif what.begins_with("buy:"):
		hud.food_menu.open_menu(what.substr(4))
	elif what == "motor_shop":
		if story.active:
			hud.show_toast("Finish what you're doing first.", 2.0)
		else:
			open_shop(false)
	elif what.begins_with("bike:"):
		_open_bike_card(what.substr(5))
	elif what == "garage":
		_open_garage()


# --- Showroom & garage ---------------------------------------------------------

## E at a bike in the showroom: its card, with a note on where it goes if you buy it.
func _open_bike_card(id: String) -> void:
	var note := "It will be parked outside the shop."
	if GameState.motor_mode == "own" and motor.is_active:
		note = "It goes to your garage at home."
	elif GameState.motor_mode == "rent" and GameState.rental_out:
		note = "Return the rented bike at the counter first."
	hud.bike_card.open_card(id, GameState.money, note)


## Buy on the bike card. Your first bike is parked outside the shop to ride; if you
## already ride your own, the new one waits in your garage at home.
func _buy_bike(id: String, color: int) -> void:
	var info := Motors.get_motor(id)
	if booking.is_busy():
		hud.show_toast("Finish your trip first!", 2.5)
		return
	if story.active:
		hud.show_toast("Finish what you're doing first.", 2.0)
		return
	if GameState.motor_mode == "rent" and GameState.rental_out:
		hud.show_toast("Return the rented bike first.", 3.0)
		return
	if int(info["price"]) > GameState.money:
		_play(Sfx.error())
		hud.show_toast("Not enough money!", 2.5)
		return
	hud.bike_card.close_card()
	if GameState.motor_mode == "own" and motor.is_active:
		GameState.add_money(-int(info["price"]))
		GameState.garage.append(GameState.new_bike(id, color))
		_play(Sfx.cash())
		hud.show_toast("You bought the %s! It's in your garage at home.\nPick it at the key rack inside your house." % info["name"], 5.0)
		shop_purchased.emit()
	else:
		_on_shop_purchase(id, color, "buy")


## E at the key rack at home: choose which of your bikes to ride.
func _open_garage() -> void:
	if GameState.garage.is_empty():
		hud.show_toast("Your garage is empty: buy bikes at the Motor Shop.", 3.5)
		return
	if GameState.motor_mode == "rent" and GameState.rental_out:
		hud.show_toast("Return the rented bike first.", 3.0)
		return
	if GameState.motor_mode == "own" and motor.is_active and not _motor_at_home():
		hud.show_toast("Park the bike you ride at home first.", 3.5)
		return
	var riding_now := motor.get_display_name() if GameState.motor_mode == "own" and motor.is_active else "none"
	var page := 0
	var per_page := 4
	while true:
		var options: Array = []
		var first := page * per_page
		var last := mini(first + per_page, GameState.garage.size())
		for i in range(first, last):
			var b: Dictionary = GameState.garage[i]
			var extra := "" if float(b.get("damage", 0.0)) < 1.0 else "  · guba %d%%" % int(b["damage"])
			options.append("%s%s" % [Motors.get_motor(str(b["id"]))["name"], extra])
		var more := GameState.garage.size() > per_page
		if more:
			options.append("Next")
		options.append("Back")
		var pick: int = await hud.dialog_box.choose("Garage",
			"Riding now: %s.\nPick the bike to ride." % riding_now, options)
		if pick >= 0 and pick < last - first:
			_ride_garage_bike(first + pick)
			return
		if more and pick == last - first:
			page = (page + 1) % ceili(GameState.garage.size() / float(per_page))
			continue
		return


## Swap: the bike you ride goes into the garage, the chosen one waits outside your house.
func _ride_garage_bike(index: int) -> void:
	var rec: Dictionary = GameState.garage[index]
	GameState.garage.remove_at(index)
	if GameState.motor_mode == "own" and motor.is_active:
		if GameState.current_bike_uid == 0:   # a bike from before bikes had ids
			GameState.current_bike_uid = int(GameState.new_bike(GameState.current_motor_id, 0)["uid"])
		GameState.garage.append({"uid": GameState.current_bike_uid, "id": GameState.current_motor_id,
			"color": GameState.motor_color_index, "fuel": motor.fuel_liters, "damage": motor.damage,
			"upgrades": GameState.upgrades.duplicate(), "rider": ""})
	GameState.motor_mode = "own"
	GameState.rental_out = false
	GameState.current_bike_uid = int(rec.get("uid", 0))
	GameState.current_motor_id = str(rec["id"])
	GameState.motor_color_index = int(rec.get("color", 0))
	GameState.upgrades = {}
	var parts: Dictionary = rec.get("upgrades", {})
	for key: String in parts:
		GameState.upgrades[key] = int(parts[key])
	motor.setup(GameState.current_motor_id, GameState.motor_color_index)
	motor.apply_upgrades(GameState.upgrades)
	var fuel := float(rec.get("fuel", -1.0))
	motor.fuel_liters = motor.get_tank_liters() if fuel < 0.0 else minf(fuel, motor.get_tank_liters())
	motor.damage = float(rec.get("damage", 0.0))
	motor.set_active(true)
	var spawn := world.get_spawn()
	motor.place(spawn["motor_pos"], spawn["motor_heading"])
	motor_security.selected = -2
	_sync_motor_to_state()
	_play(Sfx.cash())
	hud.show_toast("%s is waiting outside, press F to ride." % motor.get_display_name(), 4.5)


## Inside a room or the mall (no rain, no traffic, no city bounds).
func is_indoors() -> bool:
	return _inside_mall or (interiors != null and interiors.inside)


func _enter_mall() -> void:
	if booking.is_busy():
		hud.show_toast("Complete your passenger trip before entering the mall.", 2.5)
		return
	_mall_return_position = player.global_position
	_inside_mall = true
	mall_interior.visible = true
	traffic.enabled = false
	player.teleport(mall_interior.to_global(Vector3(0, 0.2, 5.5)))
	player.face_yaw(0.0)
	cam.set_target(player, false)
	cam.snap_to(0.0)
	hud.show_toast("Inside the mall. Walk to the checkout to shop, or to the EXIT to leave.", 4.0)


func _exit_mall() -> void:
	_inside_mall = false
	mall_interior.visible = false
	traffic.enabled = true
	player.teleport(_mall_return_position)
	world.update_streaming(_mall_return_position, true)
	cam.set_target(player, false)


# --- Motor Shop --------------------------------------------------------------

func open_shop(tutorial: bool) -> void:
	var shop_door: Vector3 = world.get_place("motor_shop")["door"]
	var near := motor.is_active and _flat_dist(motor.global_position, shop_door) < 20.0
	hud.shop.open_shop({
		"money": GameState.money,
		"mode": "none" if GameState.motor_mode == "own" and not near else GameState.motor_mode,
		"current_id": GameState.current_motor_id,
		"color_index": GameState.motor_color_index,
		"rental_out": GameState.rental_out,
		"debt": GameState.debt,
		"damage": motor.damage if motor.is_active else 0.0,
		"motor_near": near,
		"tutorial": tutorial,
		"upgrades": GameState.upgrades,
	})


## Trade-in value of the motor you own (0 if renting / none).
func _trade_in_value() -> int:
	if GameState.hot_bike:
		return 0   # no papers (OR/CR): nobody buys a stolen bike
	if GameState.motor_mode != "own" or not motor.is_active or _flat_dist(motor.global_position, world.get_place("motor_shop")["door"]) >= 20.0:
		return 0
	return int(int(Motors.get_motor(GameState.current_motor_id)["price"]) * Economy.SELL_BACK_RATIO)


func _on_shop_purchase(motor_id: String, color_index: int, mode: String) -> void:
	if booking.is_busy():
		hud.show_toast("Finish your trip first!", 2.0)
		return
	var info := Motors.get_motor(motor_id)
	var trade_in := _trade_in_value()
	if mode == "buy":
		var net := int(info["price"]) - trade_in
		if net > GameState.money:
			_play(Sfx.error())
			hud.show_toast("Not enough money!", 2.5)
			return
		GameState.add_money(-net)
	else:
		GameState.add_money(trade_in)   # renting: sell the old one if you owned it
	if GameState.motor_mode == "own" and motor.is_active and trade_in == 0 and not GameState.hot_bike:
		motor_security.archive_current()
	GameState.hot_bike = false
	motor_security.selected = -2
	GameState.upgrades = {}   # a new or rented bike is stock; old parts stay with the old one
	GameState.motor_mode = "own" if mode == "buy" else "rent"
	GameState.rental_out = mode == "rent"
	GameState.current_bike_uid = int(GameState.new_bike(motor_id, color_index)["uid"]) if mode == "buy" else 0
	GameState.current_motor_id = motor_id
	GameState.motor_color_index = color_index
	if player.state == Player.State.RIDING:
		_dismount()
	motor.setup(motor_id, color_index)
	motor.set_active(true)
	_park_motor_at("motor_shop")
	hud.shop.close_shop()
	_play(Sfx.cash())
	var bought := mode == "buy"
	hud.show_toast("You %s the %s!\nIt's parked outside the shop." \
		% ["bought" if bought else "rented", info["name"]], 4.0)
	if mode == "rent":
		hud.set_objective("Rented for today", "Ride! Return it here and pay %s at the end of the day." % Economy.format_peso(Economy.RENT_PER_DAY))
	else:
		hud.set_objective("", "")
	shop_purchased.emit()


## Give back today's rental and pay the boundary (+ any old debt).
func _on_shop_return() -> void:
	if booking.is_busy():
		hud.show_toast("Finish your trip first!", 2.0)
		return
	if player.state == Player.State.RIDING:
		_dismount()
	booking.go_offline()
	var due := Economy.RENT_PER_DAY + GameState.debt
	if GameState.money >= due:
		GameState.add_money(-due)
		GameState.today["rent_paid"] = int(GameState.today["rent_paid"]) + due
		GameState.debt = 0
		GameState.rent_unpaid_days = 0
		_play(Sfx.cash())
		hud.show_toast("Motor returned. Boundary paid: -%s\nThank you! Walk home and rest (E at your door)." % Economy.format_peso(due), 4.0)
	else:
		_add_unpaid_day()
		_play(Sfx.error())
		hud.show_toast("Motor returned, but you couldn't pay! Debt: %s" % Economy.format_peso(GameState.debt), 4.0)
	GameState.rental_out = false
	_sync_motor_to_state()
	motor.set_active(false)
	hud.set_objective("Day done", "Walk home and press E at your door to end the day.")
	_gps_goal = "home"
	open_shop(false)


## Buy one part for your own bike; it has to be at the shop.
func _on_shop_upgrade(part_id: String, level: int) -> void:
	var door: Vector3 = world.get_place("motor_shop")["door"]
	if booking.is_busy() or GameState.motor_mode != "own" or not motor.is_active \
			or _flat_dist(motor.global_position, door) >= 20.0 or int(GameState.upgrades.get(part_id, 0)) == level:
		return
	var option: Dictionary = Upgrades.get_part(part_id)["options"][level - 1]
	if not GameState.spend(int(option["price"])):
		_play(Sfx.error())
		hud.show_toast("Not enough money!", 2.5)
		return
	GameState.upgrades[part_id] = level
	motor.apply_upgrades(GameState.upgrades)
	_play(Sfx.cash())
	hud.show_toast("%s: %s  -%s" % [Upgrades.get_part(part_id)["name"], option["name"], Economy.format_peso(int(option["price"]))], 3.0)
	open_shop(false)


func _on_shop_repair() -> void:
	_repair_at(world.get_place("motor_shop")["door"])
	open_shop(false)


func _visit_mechanic(door: Vector3) -> void:
	if not motor.is_active or _flat_dist(motor.global_position, door) >= 20.0:
		hud.show_toast("Park your motorcycle within 20 m of the repair shop.", 3.0)
		return
	var cost := ceili(motor.damage) * Economy.REPAIR_COST_PER_DAMAGE_POINT
	if cost == 0:
		hud.show_toast("Kuya Bert: Your motorcycle is in good shape!", 3.0)
		return
	if GameState.money < cost:
		hud.show_toast("Repair costs %s. You have %s." % [Economy.format_peso(cost), Economy.format_peso(GameState.money)], 3.0)
		return
	var choice := await hud.dialog_box.choose("Kuya Bert", "Your motor has %d%% damage. Full repair costs %s." % [ceili(motor.damage), Economy.format_peso(cost)], ["Repair my motor", "Maybe later"])
	if choice == 0:
		_repair_at(door)


func _repair_at(door: Vector3) -> void:
	if not motor.is_active or _flat_dist(motor.global_position, door) >= 20.0:
		return
	var cost := int(ceil(motor.damage)) * Economy.REPAIR_COST_PER_DAMAGE_POINT
	if cost <= 0 or not GameState.spend(cost):
		_play(Sfx.error())
		return
	motor.damage = 0.0
	_sync_motor_to_state()
	GameState.today["repairs"] = int(GameState.today["repairs"]) + cost
	_play(Sfx.cash())
	hud.show_toast("Repaired  -%s" % Economy.format_peso(cost), 3.0)


func _on_shop_sell() -> void:
	if booking.is_busy():
		hud.show_toast("Finish your trip first!", 2.0)
		return
	var value := _trade_in_value()
	if value <= 0:
		if GameState.hot_bike:
			hud.show_toast("\"Wala sang papeles? Indi ko na pagbaklon.\"\n(No papers: the shop won't buy a stolen bike.)", 3.5)
		return
	if player.state == Player.State.RIDING:
		_dismount()
	booking.go_offline()
	GameState.add_money(value)
	GameState.motor_mode = "none"
	GameState.upgrades = {}
	motor.set_active(false)
	_play(Sfx.cash())
	hud.show_toast("You sold your motor (+%s).\nBuy or rent another one to keep working." % Economy.format_peso(value), 4.0)
	open_shop(false)


func _park_motor_at(place_id: String) -> void:
	var place := world.get_place(place_id)
	var door: Vector3 = place["door"]
	var front: Vector3 = place["front"]
	var side := Vector3(-front.z, 0, front.x)
	motor.place(door + front * 3.0 + side * 2.5 + Vector3(0, 0.2, 0), atan2(-side.x, -side.z))


func _play(stream: AudioStream) -> void:
	_sfx.stream = stream
	_sfx.play()


# --- End of day, rent, saving ----------------------------------------------

func _on_final_ride_done() -> void:
	_gps_goal = "shop" if GameState.motor_mode == "rent" else "home"
	if GameState.motor_mode == "rent":
		hud.set_objective("Last ride done", "Return the motor to the Motor Shop and pay the boundary, then walk home (E at your door).")
	else:
		hud.set_objective("Last ride done", "Ride home, park your motor, and press E at your door to end the day.")


func _motor_at_home() -> bool:
	var door: Vector3 = world.get_place("home")["door"]
	return not motor.is_active or _flat_dist(motor.global_position, door) < HOME_MOTOR_RADIUS


func _player_at_home() -> bool:
	var door: Vector3 = world.get_place("home")["door"]
	return player.state == Player.State.ON_FOOT and _flat_dist(player.global_position, door) < INTERACT_DISTANCE


## E at your front door.
func _try_end_day() -> void:
	if not GameState.story_done:
		return
	if booking.is_busy():
		hud.show_toast("You still have a passenger / trip! Finish it first.", 2.5)
		return
	if police.wanted > 0:
		hud.show_toast("The police are after you! Lose them first.", 2.5)
		return
	if not _motor_at_home():
		hud.show_toast("Park your motor at home first (it's not here).", 2.5)
		return
	_end_day(false)


## Ends the day: pay rent, show the summary, auto-save, start the next morning.
## `passed_out` = you stayed out past 2 AM and fell asleep.
func _end_day(passed_out: bool) -> void:
	_ending_day = true
	booking.abort_trip()
	booking.go_offline()
	hud.phone.close()
	hud.set_objective("", "")
	if player.state == Player.State.RIDING:
		_dismount()
	await hud.fade_out(0.7)
	house_editor.stop()
	interiors.leave_now()

	var notes: Array[String] = []
	if passed_out:
		notes.append("Nakatulog ka sa dalan! You stayed out past 2 AM and fell asleep. Your motor was brought home.")
	notes.append_array(_pay_rent())
	var driver_share: int = home_system.new_day(notes)

	var t: Dictionary = GameState.today
	var summary := {
		"day": GameState.day, "rides": t["rides"], "fares": t["fares"], "tips": t["tips"],
		"gas_spent": t["gas_spent"], "rent_paid": t["rent_paid"], "clinic": t["clinic"],
		"repairs": t["repairs"], "food": t.get("food", 0), "fines": t.get("fines", 0), "money": GameState.money, "debt": GameState.debt,
		"rating": GameState.rating, "notes": notes, "driver": driver_share,
	}
	await hud.end_of_day.show_summary(summary)

	# Next morning
	combat.cancel()
	_gps_goal = ""
	GameState.wake_up_needs()
	player.health = Player.MAX_HEALTH
	GameState.total_rides += int(GameState.today["rides"])
	GameState.day += 1
	GameState.time_hours = Economy.DAY_START_HOUR
	GameState.reset_today()
	respawn_at_home()
	_sync_motor_to_state()
	var saved := SaveManager.save_game(maxi(GameState.save_slot, 1))
	await hud.show_caption("DAY %d" % GameState.day)
	await get_tree().create_timer(1.2).timeout
	await hud.fade_in(0.7)
	_ending_day = false
	_morning_message()
	if saved:
		hud.show_toast("Day %d · Auto-saved" % GameState.day, 2.5)


## Renters who didn't return the motor today: the boundary becomes debt.
## Returns notes for the summary screen.
func _pay_rent() -> Array[String]:
	var notes: Array[String] = []
	if GameState.motor_mode != "rent" or not GameState.rental_out:
		return notes
	notes.append("You didn't return the rented motor! Today's boundary (%s) was added to your debt." % Economy.format_peso(Economy.RENT_PER_DAY))
	var taken := _add_unpaid_day()
	if taken:
		notes.append("Gin-kuha na ang motor! You couldn't pay the boundary for %d days, so the motor was taken back. Rent or buy another at the Motor Shop." % Economy.RENT_MAX_UNPAID_DAYS)
	else:
		notes.append("Debt is now %s. %d more unpaid day(s) and the motor gets taken back." \
			% [Economy.format_peso(GameState.debt), Economy.RENT_MAX_UNPAID_DAYS - GameState.rent_unpaid_days])
	return notes


## One more unpaid boundary. Returns true if the motor got taken back (3 unpaid days).
func _add_unpaid_day() -> bool:
	GameState.debt += Economy.RENT_PER_DAY
	GameState.rent_unpaid_days += 1
	if GameState.rent_unpaid_days < Economy.RENT_MAX_UNPAID_DAYS:
		return false
	GameState.motor_mode = "none"
	GameState.rental_out = false
	GameState.debt = 0
	GameState.rent_unpaid_days = 0
	motor.set_active(false)
	return true


## Copy the motor's fuel and damage into GameState (so they get saved).
func _sync_motor_to_state() -> void:
	GameState.motor_fuel = motor.fuel_liters if motor.is_active else -1.0
	GameState.motor_damage = motor.damage if motor.is_active else 0.0


# --- Map streaming & city limits ----------------------------------------------

func _current_pos() -> Vector3:
	return motor.global_position if player.state == Player.State.RIDING else player.global_position


func _stream_and_bounds(delta: float) -> void:
	_stream_timer -= delta
	if _stream_timer <= 0.0:
		_stream_timer = 0.5
		world.update_streaming(_current_pos())
	_bounds_timer -= delta
	if _bounds_timer > 0.0 or _returning or _ending_day:
		return
	_bounds_timer = BOUNDS_CHECK
	var here := _current_pos()
	if TrainingGround.contains(here) or is_indoors() or home_system.inside:
		return   # the driving school's training ground is outside the city on purpose
	if world.is_in_bounds(here):
		_last_valid = here
	else:
		_back_inside()


## Left the city (or rode into the sea): warn, fade, put you back facing the city.
func _back_inside() -> void:
	_returning = true
	hud.show_toast("You're leaving Bacolod. Turning you around.", 3.5)
	await hud.fade_out(0.4)
	var center := world.get_map_rect().get_center()
	var to_city := Vector3(center.x, 0, center.y) - _last_valid
	var heading := atan2(-to_city.x, -to_city.z)
	var spot := _last_valid + to_city.normalized() * 8.0 + Vector3(0, 0.3, 0)
	if player.state == Player.State.RIDING:
		motor.place(spot, heading)
	else:
		player.teleport(spot)
		player.face_yaw(heading)
	cam.snap_to(heading)
	world.update_streaming(spot, true)
	await get_tree().create_timer(0.3).timeout
	await hud.fade_in(0.4)
	_returning = false


# --- Food, fainting ---------------------------------------------------------

func _near_stall() -> bool:
	if player.state != Player.State.ON_FOOT:
		return false
	for s in world.food_stalls:
		if _flat_dist(player.global_position, s) < STALL_RADIUS:
			return true
	return false


## What the store you are standing at is called.
func _stall_name() -> String:
	for s in world.seven_stores:
		if _flat_dist(player.global_position, s) < STALL_RADIUS:
			return "6/Seven"
	if _at_water_station():
		return "Water Refilling Station"
	return "Sari-sari store"


func _at_water_station() -> bool:
	for s in world.water_stations:
		if _flat_dist(player.global_position, s) < STALL_RADIUS:
			return true
	return false


## The bite or the first sip: now it does you good.
func _on_player_bitten(item: Dictionary) -> void:
	needs.consume(item)
	hud.show_toast("You used %s." % str(item.get("name", "supplies")), 2.0)


## Interrupted before the bite (a fight, a fall): the item goes back in your backpack if it fits.
func _on_consume_cancelled(item: Dictionary) -> void:
	if GameState.backpack.size() < GameState.BACKPACK_SIZE:
		GameState.backpack.append(item.duplicate(true))
		hud.show_toast("Interrupted. %s is back in your backpack." % str(item.get("name", "It")), 2.0)
	else:
		hud.show_toast("Interrupted, and %s is lost (no room)." % str(item.get("name", "it")), 2.0)


func _on_food_chosen(item: Dictionary) -> void:
	if bool(item.get("_open_phone", false)):
		hud.phone.open(true)
		_refresh_mouse(true)
		return
	if bool(item.get("_expired", false)):
		_play(Sfx.error())
		hud.show_toast("%s has gone bad. Throw it away (Delete)." % str(item.get("name", "It")), 2.5)
		return
	if bool(item.get("_storage_use", false)):
		var stored: Dictionary = item.get("item", {})
		if stored.is_empty():
			return
		if player.state == Player.State.ON_FOOT:
			# eat or drink it for real: close the menu, and the good of it comes at the bite
			hud.food_menu.close_menu()
			_refresh_mouse(true)
			player.start_consuming(stored, float(stored.get("thirst", 0)) >= float(stored.get("hunger", 0)), FoodMenu.art_of(stored))
			return
		needs.consume(stored)
		var from := "the motorcycle box" if item.get("from", "box") == "box" else "your backpack"
		hud.show_toast("You used %s from %s." % [str(stored.get("name", "supplies")), from], 2.0)
		return
	var price := int(item["price"])
	if not GameState.spend(price):
		_play(Sfx.error())
		return
	GameState.today["food"] = int(GameState.today.get("food", 0)) + price
	item = item.duplicate(true)
	WorldRules.stamp(item)   # it starts going bad from now (food: 3 days, drinks: a month)
	# into your backpack; if that's full, the motor box; if both are full, you have it now
	var where := ""
	if GameState.backpack.size() < GameState.BACKPACK_SIZE:
		GameState.backpack.append(item.duplicate(true))
		where = "your backpack  (B to open)"
	elif GameState.motor_available() and GameState.motor_storage.size() < Upgrades.storage_capacity():
		GameState.motor_storage.append(item.duplicate(true))
		where = "your motorcycle box"
	else:
		needs.consume(item)
	_play(Sfx.tones([660.0, 880.0], 0.07))
	var result := "%s is in %s" % [item["name"], where] if where != "" else "Used %s (no room to keep it)" % item["name"]
	hud.show_toast("%s  -%s" % [result, Economy.format_peso(price)], 2.0)


## Too hungry / thirsty / tired: you wake up at the clinic and pay the fee.
func _on_fainted(reason: String) -> void:
	_send_to_clinic("You fainted!", reason)


## You rode into a vehicle: it gets shoved/spins and stops; the driver may come out angry.
func _on_motor_hit_vehicle(v: Node) -> void:
	var car := v as TrafficVehicle
	if car == null or not is_instance_valid(car):
		return
	if car.crash_time <= 0.0:
		var push := motor.get_forward() * clampf(absf(motor.speed) * 0.25, 0.5, 4.0)
		car.crash(push, randf_range(-0.8, 0.8) * clampf(absf(motor.speed) / 10.0, 0.2, 1.5))
	combat.on_vehicle_hit(car)


## You hit someone walking: they fall and shout; your passenger is not happy.
func _on_hit_person(person: Node, impact: float) -> void:
	var ped := person as Pedestrian
	var lethal := impact >= 4.0 and _roll_npc_death()   # a slow bump never kills
	ped.knock(impact, motor.get_forward() * motor.speed, lethal)
	booking.on_hit_person()
	if impact >= Tuning.RAGDOLL_CRASH_SPEED and player.state == Player.State.RIDING:
		_rider_fall_from_impact(impact)
	if lethal:
		hud.show_toast("They didn't make it... Criminal offense reported.", 4.0)
	elif impact >= 4.0:
		hud.show_toast("Pedestrian injured. Criminal offense reported.", 3.0)
	# a slow bump is still an offense; a real hit is reckless driving
	police.violation("reckless" if impact >= 4.0 else "bump", person.global_position)


func _on_animal_hit(animal: Animal, impact: float) -> void:
	if player.state != Player.State.RIDING:
		return
	motor.take_damage(impact * 0.35)
	hud.show_toast("You hit a street %s. Slow down around animals." % animal.kind, 3.0)


func _rider_fall_from_impact(impact: float) -> void:
	_get_up_at_motor = true
	booking.on_crash(_roll_npc_death())
	story.on_crash()
	motor.set_ridden(false)
	motor.fall_over()
	motor.take_damage(impact * 0.8)
	var push := motor.get_forward() * maxf(impact * 0.5, 2.0)
	player.knock_off(motor.global_position + Vector3.UP * 0.7, push + Vector3.UP * 2.8, impact, push)
	cam.set_target(player, false)
	hud.show_toast("The impact threw you off the motorcycle.", 3.5)


## Fainted or lost a fight: wake up at the nearest clinic, pay the fee, lose 2 hours.
func _send_to_clinic(caption: String, reason: String) -> void:
	if _ending_day:
		return
	_ending_day = true
	combat.cancel()
	police.clear_wanted()
	booking.abort_trip()
	if player.state == Player.State.RIDING:
		motor.set_ridden(false)
		player.set_riding(false)
	await hud.fade_out(0.6)
	await hud.show_caption(caption)
	var clinic: Dictionary = world.nearest_place("clinic", player.global_position)
	var door: Vector3 = clinic["door"]
	player.teleport(door + Vector3(0, 0.2, 0))
	cam.set_target(player, false)
	if motor.is_active:
		_park_motor_at(str(clinic["id"]))
	var fee := mini(Economy.CLINIC_FEE, maxi(GameState.money, 0))
	GameState.add_money(-fee)
	GameState.today["clinic"] = int(GameState.today["clinic"]) + fee
	GameState.hunger = maxf(GameState.hunger, 50.0)
	GameState.thirst = maxf(GameState.thirst, 50.0)
	GameState.energy = maxf(GameState.energy, 50.0)
	player.health = 60.0
	player.set_riding(false)   # also resets any fight / knockdown pose
	GameState.time_hours += 2.0   # lost time at the clinic
	await get_tree().create_timer(1.5).timeout
	await hud.fade_in(0.6)
	hud.show_toast("%s\nThe clinic took care of you: -%s. Eat, drink and rest!" % [reason, Economy.format_peso(fee)], 5.0)
	_ending_day = false


## Caught by the police after a chase: days in jail (no income), bail and fines.
## Your wallet can go deep into the negative - you'll have to grind back out.
func _on_busted(stars: int) -> void:
	if _ending_day:
		return
	_ending_day = true
	combat.cancel()
	booking.abort_trip()
	if player.state == Player.State.RIDING:
		motor.set_ridden(false)
		player.set_riding(false)
	var days := Economy.JAIL_DAYS_PER_STAR * stars
	var bail := Economy.BAIL_PER_STAR * stars
	await hud.fade_out(0.5)
	await hud.show_caption("HULI KA!  (BUSTED)\nJailed for %d days" % days)
	var unpaid_fines := GameState.pending_fines
	GameState.pending_fines = 0
	var impounded := ""
	if GameState.hot_bike:
		# the stolen bike goes back to its owner
		GameState.hot_bike = false
		GameState.motor_mode = "none"
		GameState.upgrades = {}
		motor.set_active(false)
		impounded = " The stolen motorbike was impounded."
	GameState.add_money(-(bail + unpaid_fines))
	GameState.day += days
	GameState.time_hours = Economy.DAY_START_HOUR
	GameState.reset_today()
	GameState.wake_up_needs()
	player.health = Player.MAX_HEALTH
	var notes := "Bail: -%s. Unpaid fines: -%s.%s" % [Economy.format_peso(bail), Economy.format_peso(unpaid_fines), impounded]
	if GameState.motor_mode == "rent" and GameState.rental_out:
		# the rental shop took its motor back while you were inside, and you owe the days
		GameState.rental_out = false
		GameState.debt += Economy.RENT_PER_DAY * days
		notes += " The rented motor was taken back (+%s debt)." % Economy.format_peso(Economy.RENT_PER_DAY * days)
	respawn_at_home()
	_sync_motor_to_state()
	SaveManager.save_game(maxi(GameState.save_slot, 1))   # no reloading your way out of jail
	await get_tree().create_timer(2.0).timeout
	await hud.fade_in(0.6)
	hud.show_toast("You spent %d days in jail. %s\nTime to work it off, boss." % [days, notes], 6.0)
	_ending_day = false


# --- GPS & map ---------------------------------------------------------------

## Where the GPS should point: trip target, story target, or home/shop at day end.
func _gps_target() -> Dictionary:
	if home_system != null and home_system.inside:
		return {}   # no street directions on your own lot
	var bt := booking.get_target()
	if not bt.is_empty():
		return bt
	if story.active and story._has_target:
		return {"pos": story._target, "color": story._target_color, "label": story._target_text}
	# You walked away from your motor: lead the way back to it.
	if motor_security != null and not motor_security.tracking_target().is_empty():
		return motor_security.tracking_target()
	if _gps_goal == "shop" and GameState.rental_out:
		return {"pos": world.get_place("motor_shop")["door"], "color": Color("#8338ec"), "label": "MOTOR SHOP (return)"}
	if not _pin.is_empty():
		return {"pos": _pin["pos"], "color": Minimap.PIN_COLOR, "label": str(_pin["label"])}
	var home: Vector3 = world.get_place("home")["door"]
	if _gps_goal != "" or (GameState.story_done and GameState.hour_of_day() >= 22.0):
		return {"pos": home, "color": Color("#ffd166"), "label": "HOME"}
	# Not working (offline or on a break) and away from home: the GPS shows the way home.
	if GameState.story_done and not booking.is_working() and _flat_dist(_player_pos(), home) > 40.0:
		return {"pos": home, "color": Color("#ffd166"), "label": "HOME"}
	return {}


const MOTOR_GPS_DISTANCE := 12.0   # farther than this on foot, the GPS shows your motor


func _motor_is_left_behind() -> bool:
	return motor.is_active and player.state == Player.State.ON_FOOT \
			and _flat_dist(player.global_position, motor.global_position) > MOTOR_GPS_DISTANCE


func _player_pos() -> Vector3:
	return motor.global_position if player.state == Player.State.RIDING else player.global_position


## Full map click: left = drop a pin (snaps to a landmark or the nearest road), right = remove it.
func _on_map_clicked(pos: Vector3, button: int) -> void:
	if button == MOUSE_BUTTON_RIGHT:
		if not _pin.is_empty():
			_pin = {}
			hud.set_map_pin(false, Vector3.ZERO)
			hud.show_toast("Pin removed.", 1.5)
		return
	var label := ""
	var snap_r := hud.full_map.meters_per_pixel() * 14.0   # clicked within ~14 px of a landmark?
	for lm: Dictionary in hud.full_map.get_landmarks():
		var lp := Vector3(float(lm["x"]), 0, float(lm["z"]))
		if _flat_dist(lp, pos) < snap_r:
			pos = lp
			label = str(lm.get("name", "Pin"))
			break
	for place in world.places:
		if label == "" and place.get("type", "") == "home" and _flat_dist(place["door"], pos) < snap_r:
			pos = place["door"]
			label = "HOME"
	var spot := world.road_graph.nearest_road_point(pos)
	_pin = {"pos": spot, "label": ("PIN: " + label) if label != "" and label != "HOME" else ("HOME" if label == "HOME" else "PIN")}
	_gps_timer = 0.0
	hud.set_map_pin(true, spot)
	hud.show_toast("Pinned: %s\nFollow the GPS line. Right click the pin on the map to remove it." % (label if label != "" else "your spot"), 3.0)


func _update_gps() -> void:
	var me := motor.global_position if player.state == Player.State.RIDING else player.global_position
	var facing := motor.heading if player.state == Player.State.RIDING else player.get_facing_yaw()
	# arrived at the pin?
	if not _pin.is_empty() and _flat_dist(me, _pin["pos"]) < 18.0:
		var where := str(_pin["label"]).trim_prefix("PIN: ")
		hud.show_toast("You've reached %s." % where, 3.0)
		_pin = {}
		hud.set_map_pin(false, Vector3.ZERO)
	hud.set_map_enforcers(police.enforcer_positions())
	var tracked: Dictionary = motor_security.tracking_target() if motor_security != null else {}
	hud.set_map_motor(not tracked.is_empty(), tracked.get("pos", Vector3.ZERO))
	motor.set_beacon(not tracked.is_empty() and motor_security.selected == -1 and _motor_is_left_behind())
	var target := _gps_target()
	_gps_timer -= get_physics_process_delta_time()
	if target.is_empty():
		_gps_route = PackedVector3Array()
	elif _gps_timer <= 0.0:
		_gps_timer = GPS_REFRESH
		_gps_route = world.road_graph.route(me, target["pos"])
	var has_target := not target.is_empty()
	hud.update_map(me, cam.get_yaw(), facing, _gps_route, has_target,
		target["pos"] if has_target else Vector3.ZERO, target["color"] if has_target else Color.WHITE,
		not booking.get_target().is_empty())
	# The top arrow for home/shop (bookings and the story set their own).
	if has_target and target.has("label") and booking.get_target().is_empty() and not story._has_target:
		var to: Vector3 = target["pos"] - me
		var rel := wrapf(atan2(-to.x, -to.z) - cam.get_yaw(), -PI, PI)
		var left := RoadGraph.path_length(_gps_route) if _gps_route.size() > 1 else Vector2(to.x, to.z).length()
		hud.set_nav("%s   %d m" % [target["label"], int(left)], target["color"], rel)
	elif not has_target and booking.get_target().is_empty() and not story._has_target:
		hud.hide_nav()


# --- Pause menu --------------------------------------------------------------

func _open_pause_menu() -> void:
	var pm := hud.pause_menu
	pm.can_save = GameState.story_done and _player_at_home() and _motor_at_home() and not booking.is_busy()
	if not GameState.story_done:
		pm.save_hint = "You can save after the tutorial."
	elif not _player_at_home():
		pm.save_hint = "You can only save at home (stand at your front door)."
	elif not _motor_at_home():
		pm.save_hint = "Park your motor at home to save."
	else:
		pm.save_hint = "Finish your trip first."
	pm.open()


func _on_save_requested() -> void:
	_sync_motor_to_state()
	var slot := maxi(GameState.save_slot, 1)
	if SaveManager.save_game(slot):
		hud.pause_menu.show_info("Saved to slot %d!" % slot)
	else:
		hud.pause_menu.show_info("Could not save!")


func _quit_to_menu() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file(MAIN_MENU)


# --- Respawn & HUD -----------------------------------------------------------

func respawn_at_home() -> void:
	if interiors != null:
		house_editor.stop()
		interiors.leave_now()
	var spawn := world.get_spawn()
	world.update_streaming(spawn["player_pos"], true)
	_last_valid = spawn["player_pos"]
	motor.set_ridden(false)
	player.set_riding(false)
	player.teleport(spawn["player_pos"])
	player.face_yaw(spawn["camera_yaw"])
	motor.place(spawn["motor_pos"], spawn["motor_heading"])
	motor.set_active(GameState.motor_available())
	cam.set_target(player, false)
	cam.snap_to(spawn["camera_yaw"])


func _update_prompt() -> void:
	var text := ""
	if player.state == Player.State.KNOCKED_DOWN:
		hud.set_prompt("[Space]  Get up" if player.can_skip_knockdown() and not is_dead else "")
		return
	if _inside_mall:
		var exit_pos := mall_interior.to_global(mall_interior.exit_point)
		var checkout_pos := mall_interior.to_global(mall_interior.checkout_point)
		if player.global_position.distance_to(exit_pos) < 3.0:
			text = "[E]  Exit mall"
		elif player.global_position.distance_to(checkout_pos) < 4.0:
			text = "[E]  Shop groceries"
		elif player.global_position.distance_to(mall_interior.to_global(mall_interior.furniture_point)) < 3.0:
			text = "[E]  Furniture"
		else:
			text = "Walk to the checkout or exit"
		hud.set_prompt(text)
		return
	if hud.refuel_menu.visible or hud.food_menu.visible or hud.dialog_box.is_open or hud.shop.visible or hud.license_card.visible or hud.home_menu.visible:
		hud.set_prompt("")
		return
	if house_editor.active:
		hud.set_prompt(house_editor.help_text())
		return
	if interiors.inside or interiors.busy:
		var room_text := interiors.prompt()
		if room_text == "" and house_editor.can_start():
			room_text = "[B]  Usba ang balay  (Edit your house)"
		hud.set_prompt(room_text)
		return
	if home_system.inside or (GameState.story_done and home_system.near_sign()):
		hud.set_prompt(home_system.prompt())
		return
	var talk_prompt: String = story_talks.prompt()
	if talk_prompt != "":
		hud.set_prompt(talk_prompt)
		return
	var story_prompt := story.get_prompt()
	if combat.is_in_combat() and player.state == Player.State.ON_FOOT:
		text = ""
	elif story_prompt != "":
		text = story_prompt
	elif pet_care.held != null:
		text = pet_care.prompt()
	elif motor_security != null and motor_security.nearby_index() >= 0:
		text = "[E]  Recover your motorcycle"
	elif motor.is_active and _can_refuel():
		text = "[E]  Refuel"
	elif pet_care.prompt() != "":
		text = pet_care.prompt()
	else:
		match player.state:
			Player.State.ON_FOOT:
				if _near_stall():
					text = "[E]  %s  (%s)" % [_stall_name(), "drinks" if _at_water_station() else "food & drinks"]
				elif _near_motor():
					text = "[F]  Get on the motor     [G]  %s" % (
						"Take the helmet out of the box" if GameState.helmet == "box" else "Leave the helmet in the box")
				elif break_in.prompt() != "":
					text = break_in.prompt()
				elif interiors.prompt() != "":
					text = interiors.prompt()
				elif chat.prompt() != "":
					text = chat.prompt()
				else:
					var place := _nearest_place()
					if not place.is_empty():
						text = "[E]  %s" % place["name"]
			Player.State.RIDING:
				if booking.has_request():
					text = "[1]  Accept booking     [2]  Decline"
				elif absf(motor.speed) < 0.5 and GameState.motor_available():
					text = "[E]  Open motorcycle storage"
				elif absf(motor.speed) < 0.5:
					text = "[F]  Panaog  (Get off)"
	hud.set_prompt(text)


func _update_hud() -> void:
	var riding := player.state == Player.State.RIDING
	hud.set_clock(GameState.day, GameState.get_time_string())
	hud.set_light_ahead(traffic.upcoming_light(motor.global_position, motor.get_forward()) if riding else {})
	hud.set_pull_over(police.pull_over_time())
	hud.set_police_search(police.search_area())
	var pose := combat.player_pose()
	_hands.update_pose(cam.is_first_person() and player.state == Player.State.ON_FOOT and not _ending_day and not hud.phone.is_open,
		combat.is_in_combat(), pose["punch_t"], pose["right"], pose["blocking"], get_physics_process_delta_time(), pose["hook"])
	if cam.is_first_person() and player.is_consuming():
		_hands.eat(player.consume_progress(), player.consume_is_drink(), player.consume_art())
	var petted := pet_care.petting()
	cam.pet = petted if cam.is_first_person() else null
	if cam.is_first_person() and pet_care.stroking() > 0.0:
		if petted != null:
			_hands.stroke_at(cam.camera.to_local(petted.head_point()), pet_care.stroking(), petted.kind == "cat")
		else:
			_hands.stroke(pet_care.stroking())
	var on_foot := player.state == Player.State.ON_FOOT
	# the phone can pop up by itself (news, a message): not while your hands are busy with something else
	if hud.phone.is_open and (player.is_consuming() or chat.is_talking() or pet_care.is_petting() or pet_care.held != null):
		hud.phone.close()
		_refresh_mouse(true)
	player.phone_out = on_foot and hud.phone.is_open
	cam.force_first_person = player.phone_out   # reading the phone on foot: straight to first person
	hud.set_phone_pose(player.state == Player.State.RIDING,
		player.state != Player.State.KNOCKED_DOWN and not _ending_day,
		cam.is_first_person())
	var mounted := riding and motor.is_active
	hud.set_mounted_phone(mounted)
	motor.set_phone_in_holder(mounted)   # on foot the phone is with you, the holder is empty
	# using it while riding: glance down at the holder and reach over with your right hand
	var using := mounted and hud.phone.is_open and hud.phone.has_mouse and not _ending_day
	cam.focus = motor.get_phone_node() if using else null
	motor.update_phone_hand(using, hud.phone_touch, Time.get_ticks_msec() - hud.tap_time < 180,
		get_physics_process_delta_time())
	hud.update_vehicle(riding and motor.is_active, motor.get_fuel_ratio(), motor.damage)
	_update_gps()


static func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
