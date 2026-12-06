extends Node
## Global game data that every scene can read: wallet, day, time, motor, stats.
## Access it anywhere as `GameState.money`, `GameState.day`, etc.
## SaveManager saves/loads this with to_dict() / from_dict().

signal money_changed(new_amount: int)

const RATING_HISTORY := 30   # average rating uses the last N rides

var money: int = Economy.STARTING_MONEY
var day: int = 1
var time_hours: float = Economy.DAY_START_HOUR   # 0.0 - 24.0+ (goes past 24 after midnight)
var current_motor_id: String = Motors.DEFAULT_MOTOR_ID
var motor_color_index: int = 0
## "none" = no motor yet, "rent" = renting (pays boundary daily), "own" = bought
var motor_mode: String = "none"
var motor_fuel: float = -1.0     # liters, -1 = full tank (used when loading a save)
var motor_damage: float = 0.0
## Owned bikes left in the city, including stolen bikes. Tracker coordinates persist.
var missing_motors: Array = []
## Renting: true while you have the rented motor with you. Return it to the shop
## (and pay the boundary) at the end of the day; rent again the next morning.
var rental_out: bool = false
var debt: int = 0                # unpaid rent (boundary)
var pending_fines: int = 0       # escaped ticket fines are owed until paid
var reckless_count: int = 0      # reckless driving offenses (fines go up)
var tickets: int = 0             # traffic tickets so far
var rent_unpaid_days: int = 0
var respect: int = 0
var style_points: int = 0
var achievements: Array = []
## The bike you ride was hotwired (not yours): shops won't buy it, police who catch you take it.
var hot_bike: bool = false
## Where your helmet is: "head" (wearing it) or "box" (in the motor's storage box).
var helmet: String = "head"
## Food and drinks purchased for later use from the motorcycle's rear storage box.
var motor_storage: Array[Dictionary] = []
## What you carry on you.
const BACKPACK_SIZE := 20
var backpack: Array[Dictionary] = []
## Parts fitted to the bike you ride now (see config/upgrades.gd).
var upgrades: Dictionary = {}
## Story milestone talks already heard, and rides finished before today.
var story_seen: Array = []
var total_rides: int = 0
## Bikes you own that wait in your garage at home (not the one you ride).
## Each: {"uid", "id", "color", "fuel" (-1 = full), "damage", "upgrades", "rider"}.
## "rider" is empty for now; later a hired rider can take a garage bike out (fleet).
var garage: Array[Dictionary] = []
## The bike you ride has a uid too, so it keeps its identity when it goes into the garage.
var current_bike_uid: int = 0
var next_bike_uid: int = 1
## Your starting house (the room inside): furniture layout and stored pieces (see Homes).
var house_layout: Array = Homes.default_house_layout()
var house_storage: Array = []        # furniture ids taken out of the room, to place again for free
## Your lot, house, furniture and garage (see config/homes.gd).
var home: Dictionary = Homes.new_home()
## Adopted dogs and cats, waiting outside home: [{"kind": "cat", "seed": 123}]
var pets: Array = []
## Regular passengers: {id: {"trust", "rides", "last_day", "story"}} (see Regulars).
var regulars: Dictionary = {}

# --- Body needs (0-100). Reset each morning after sleeping. ---
var hunger: float = 80.0   # 100 = full, 0 = starving
var thirst: float = 80.0   # 100 = not thirsty, 0 = dehydrated
var energy: float = 100.0  # 100 = fresh, 0 = passes out

# --- Story / tutorial ---
var player_name: String = ""
var player_female: bool = false   # rider look: male or female (picked at the license desk)
var has_license: bool = false
var story_done: bool = false

## Star ratings from passengers (newest last). Starts with a few 5s so you begin at 5.0.
var ratings: Array[int] = [5, 5, 5, 5, 5]
var rating: float = 5.0

## Today's numbers, shown on the End of Day screen.
var today: Dictionary = {}

## Which save slot this game uses (1-3), 0 = not saved yet.
var save_slot: int = 0


func _ready() -> void:
	reset_today()


## Everything back to a fresh new game.
func reset_new_game() -> void:
	money = Economy.STARTING_MONEY
	day = 1
	time_hours = Economy.DAY_START_HOUR
	current_motor_id = Motors.DEFAULT_MOTOR_ID
	motor_color_index = 0
	motor_mode = "none"
	motor_fuel = -1.0
	motor_damage = 0.0
	missing_motors = []
	garage = []
	house_layout = Homes.default_house_layout()
	house_storage = []
	current_bike_uid = 0
	next_bike_uid = 1
	rental_out = false
	reckless_count = 0
	tickets = 0
	debt = 0
	pending_fines = 0
	rent_unpaid_days = 0
	respect = 0
	style_points = 0
	achievements = []
	motor_storage = []
	backpack = []
	hot_bike = false
	helmet = "head"
	upgrades = {}
	home = Homes.new_home()
	story_seen = []
	total_rides = 0
	pets = []
	regulars = {}
	wake_up_needs()
	player_name = ""
	player_female = false
	has_license = false
	story_done = false
	ratings = [5, 5, 5, 5, 5]
	rating = 5.0
	save_slot = 0
	reset_today()


## After a night's sleep.
func wake_up_needs() -> void:
	hunger = 80.0
	thirst = 80.0
	energy = 100.0


func reset_today() -> void:
	today = {"rides": 0, "fares": 0, "tips": 0, "gas_spent": 0, "cancelled": 0,
		"rent_paid": 0, "clinic": 0, "repairs": 0, "food": 0, "fines": 0}


func add_money(amount: int) -> void:
	money += amount
	money_changed.emit(money)


## Pay for something. Returns false (and pays nothing) if you can't afford it.
func spend(amount: int) -> bool:
	if amount > money:
		return false
	add_money(-amount)
	return true


## A brand-new bike you own (stock parts, full tank). Gets the next uid.
func new_bike(id: String, color: int) -> Dictionary:
	var bike := {"uid": next_bike_uid, "id": id, "color": color, "fuel": -1.0, "damage": 0.0,
		"upgrades": {}, "rider": ""}
	next_bike_uid += 1
	return bike


func has_motor() -> bool:
	return motor_mode != "none"


## True when you actually have a motor to ride right now (owned, or rented and not yet returned).
func motor_available() -> bool:
	return motor_mode == "own" or (motor_mode == "rent" and rental_out)


## Set up a "finished tutorial" state (used by tests and debug skip).
func debug_skip_story() -> void:
	story_done = true
	has_license = true
	if player_name == "":
		player_name = "Juan Dela Cruz"
	if motor_mode == "none":
		motor_mode = "own"
		current_motor_id = Motors.DEFAULT_MOTOR_ID


func add_rating(stars: int) -> void:
	ratings.append(clampi(stars, 1, 5))
	while ratings.size() > RATING_HISTORY:
		ratings.pop_front()
	var total := 0
	for r in ratings:
		total += r
	rating = float(total) / ratings.size()


## Moves the in-game clock forward. Called every physics frame by the game.
## The clock keeps counting past 24:00 (25.5 = 1:30 AM) until you end the day.
func advance_time(delta: float) -> void:
	time_hours += delta * Settings.game_minutes_per_second() / 60.0


## Hour of the day 0-24 (for lighting, surge, etc.)
func hour_of_day() -> float:
	return fmod(time_hours, 24.0)


## Returns the clock as text, e.g. "7:05 AM".
func get_time_string() -> String:
	var h := int(hour_of_day())
	var m := int(time_hours * 60.0) % 60
	var suffix := "AM" if h < 12 else "PM"
	var h12 := h % 12
	if h12 == 0:
		h12 = 12
	return "%d:%02d %s" % [h12, m, suffix]


# --- Save data ---------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"money": money, "day": day, "debt": debt, "pending_fines": pending_fines, "rent_unpaid_days": rent_unpaid_days,
		"current_motor_id": current_motor_id, "motor_color_index": motor_color_index,
		"motor_mode": motor_mode, "rental_out": rental_out, "motor_fuel": motor_fuel, "motor_damage": motor_damage,
		"missing_motors": missing_motors.duplicate(true),
		"house_layout": house_layout.duplicate(true), "house_storage": house_storage.duplicate(),
		"garage": garage.duplicate(true), "current_bike_uid": current_bike_uid, "next_bike_uid": next_bike_uid,
		"respect": respect, "reckless_count": reckless_count, "tickets": tickets, "player_name": player_name, "player_female": player_female, "has_license": has_license,
		"style_points": style_points, "achievements": achievements.duplicate(), "motor_storage": motor_storage.duplicate(true),
		"backpack": backpack.duplicate(true), "hot_bike": hot_bike, "helmet": helmet,
		"story_done": story_done, "ratings": ratings.duplicate(), "pets": pets.duplicate(true),
		"regulars": regulars.duplicate(true),
		"upgrades": upgrades.duplicate(),
		"home": home.duplicate(true),
		"story_seen": story_seen.duplicate(), "total_rides": total_rides,
	}


func from_dict(d: Dictionary) -> void:
	reset_new_game()
	money = int(d.get("money", money))
	day = int(d.get("day", day))
	debt = int(d.get("debt", 0))
	pending_fines = int(d.get("pending_fines", 0))
	rent_unpaid_days = int(d.get("rent_unpaid_days", 0))
	current_motor_id = str(d.get("current_motor_id", current_motor_id))
	motor_color_index = int(d.get("motor_color_index", 0))
	motor_mode = str(d.get("motor_mode", "none"))
	rental_out = bool(d.get("rental_out", false))
	motor_fuel = float(d.get("motor_fuel", -1.0))
	motor_damage = float(d.get("motor_damage", 0.0))
	missing_motors = d.get("missing_motors", []).duplicate(true)
	for b: Dictionary in d.get("garage", []):
		garage.append(b.duplicate(true))
	current_bike_uid = int(d.get("current_bike_uid", 0))
	if d.has("house_layout"):
		house_layout = []
		for p: Dictionary in d["house_layout"]:
			house_layout.append({"id": str(p["id"]), "x": float(p["x"]), "z": float(p["z"]), "r": int(p.get("r", 0))})
	house_storage = d.get("house_storage", []).duplicate()
	next_bike_uid = int(d.get("next_bike_uid", 1))
	respect = int(d.get("respect", 0))
	style_points = int(d.get("style_points", 0))
	achievements = d.get("achievements", []).duplicate()
	motor_storage.clear()
	for item: Dictionary in d.get("motor_storage", []):
		motor_storage.append(item.duplicate(true))
	backpack.clear()
	for item: Dictionary in d.get("backpack", []):
		backpack.append(item.duplicate(true))
	hot_bike = bool(d.get("hot_bike", false))
	helmet = str(d.get("helmet", "head"))
	reckless_count = int(d.get("reckless_count", 0))
	tickets = int(d.get("tickets", 0))
	player_name = str(d.get("player_name", ""))
	player_female = bool(d.get("player_female", false))
	has_license = bool(d.get("has_license", false))
	story_done = bool(d.get("story_done", false))
	for p in d.get("pets", []):
		pets.append({"kind": str(p["kind"]), "seed": int(p["seed"])})
	var saved_regulars: Dictionary = d.get("regulars", {})
	for id: String in saved_regulars:
		var entry := {}
		for key: String in saved_regulars[id]:
			entry[key] = int(saved_regulars[id][key])
		regulars[id] = entry
	var saved_upgrades: Dictionary = d.get("upgrades", {})
	for key: String in saved_upgrades:
		upgrades[key] = int(saved_upgrades[key])
	home.merge(d.get("home", {}).duplicate(true), true)
	home["step"] = int(home["step"])
	story_seen = d.get("story_seen", []).duplicate()
	total_rides = int(d.get("total_rides", 0))
	ratings.clear()
	for r in d.get("ratings", [5, 5, 5, 5, 5]):
		ratings.append(int(r))
	if ratings.is_empty():
		ratings = [5, 5, 5, 5, 5]
	add_rating(ratings.pop_back())   # recompute the average
	# A loaded game always starts in the morning at home.
	time_hours = Economy.DAY_START_HOUR
	# food from older saves had no date: count it as bought now
	for list: Array[Dictionary] in [backpack, motor_storage]:
		for item in list:
			if item.has("hunger") and not item.has("bought_at"):
				WorldRules.stamp(item)
	wake_up_needs()
	reset_today()
