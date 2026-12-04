class_name Regulars
extends RefCounted
## Regular passengers (suki): who books today, how much they trust you, and their story moments.
## The BookingSystem asks pick() for a booking and reports how each ride went.
## Progress lives in GameState.regulars so it is saved with the game.

const PATH := "res://data/dialog/regulars.json"
const LEVEL_NAMES := ["Bag-o", "Kilala", "Suki", "Abyan"]

var chance := Economy.REGULAR_CHANCE
var list: Array = []
var _routes: Dictionary = {}   # id -> {"pickup": address, "dropoff": address}
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.randomize()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if parsed is Dictionary:
		list = parsed.get("regulars", [])
	if list.is_empty():
		push_warning("No regular passengers loaded from %s" % PATH)


## Give each regular a fixed pickup and drop-off (same seed = same places every day).
func setup(world: GameWorld) -> void:
	var home: Vector3 = world.get_place("home")["door"]
	for r: Dictionary in list:
		var rng := RandomNumberGenerator.new()
		rng.seed = int(r["seed"])
		var pickup := _address(world, rng, home, 150.0, 600.0)
		if pickup.is_empty():
			continue
		var dropoff := _address(world, rng, pickup["pos"], 300.0, 900.0)
		if not dropoff.is_empty():
			_routes[r["id"]] = {"pickup": pickup, "dropoff": dropoff}


func _address(world: GameWorld, rng: RandomNumberGenerator, from: Vector3, min_m: float, max_m: float) -> Dictionary:
	var options: Array[Dictionary] = []
	for p in world.address_points:
		var d := BookingSystem._city_dist(from, p["pos"])
		if d >= min_m and d <= max_m:
			options.append(p)
	return {} if options.is_empty() else options[rng.randi() % options.size()]


## Saved progress of one regular (made on first use).
func state(id: String) -> Dictionary:
	if not GameState.regulars.has(id):
		GameState.regulars[id] = {"trust": 0, "rides": 0, "last_day": 0, "story": 0}
	return GameState.regulars[id]


func level(id: String) -> int:
	var trust := int(state(id)["trust"])
	var out := 0
	for i in Economy.TRUST_LEVELS.size():
		if trust >= int(Economy.TRUST_LEVELS[i]):
			out = i + 1
	return out


## A regular who wants a ride now, or {}. Suki and above text you directly (personal request).
func pick(motor_pos: Vector3) -> Dictionary:
	var due: Array = []
	for r: Dictionary in list:
		var id: String = r["id"]
		if not _routes.has(id) or GameState.day < int(r["from_day"]) or not _awake(r["hours"]):
			continue
		if int(state(id)["last_day"]) == GameState.day:
			continue
		if BookingSystem._city_dist(motor_pos, _routes[id]["pickup"]["pos"]) > Economy.REGULAR_MAX_PICKUP_M:
			continue
		due.append(r)
	due.shuffle()
	for r: Dictionary in due:
		if level(r["id"]) >= 2:
			return _booking(r, true)
	if due.is_empty() or _rng.randf() >= chance:
		return {}
	return _booking(due[0], false)


func _booking(r: Dictionary, personal: bool) -> Dictionary:
	var id: String = r["id"]
	state(id)["last_day"] = GameState.day   # one booking a day, even if you decline
	return {
		"id": id, "name": r["name"], "kind": r["kind"], "female": r["female"], "pace": r["pace"],
		"seed": int(r["seed"]), "personal": personal,
		"greeting": r["greetings"][level(id)], "message": r["message"],
		"pickup": _routes[id]["pickup"], "dropoff": _routes[id]["dropoff"],
	}


func _awake(hours: Array) -> bool:
	var h := GameState.hour_of_day()
	var from := float(hours[0])
	var to := float(hours[1])
	if from < to:
		return h >= from and h < to
	return h >= from or h < to   # night shift, past midnight


## Extra tip a trusting regular gives for a good ride.
func tip(id: String, stars: int) -> int:
	return int(Economy.TRUST_TIPS[level(id)]) if stars >= 4 else 0


## Count a finished ride and change trust.
func record_ride(id: String, stars: int) -> void:
	var s := state(id)
	s["rides"] = int(s["rides"]) + 1
	change_trust(id, int(Economy.TRUST_BY_STARS[clampi(stars, 1, 5) - 1]))


func change_trust(id: String, amount: int) -> void:
	var s := state(id)
	s["trust"] = clampi(int(s["trust"]) + amount, 0, 100)


## The next story moment you earned but haven't seen ([] if none). Marks it as seen.
func take_story(id: String) -> Array:
	var s := state(id)
	var seen := int(s["story"])
	if seen >= level(id):
		return []
	for r: Dictionary in list:
		if r["id"] == id and seen < (r["stories"] as Array).size():
			s["story"] = seen + 1
			return r["stories"][seen]
	return []


## Text for the phone's "MGA SUKI" screen.
func summary() -> String:
	var rows: Array[String] = []
	var unmet := 0
	for r: Dictionary in list:
		var id: String = r["id"]
		var s: Dictionary = GameState.regulars.get(id, {})
		if int(s.get("rides", 0)) == 0:
			unmet += 1
			continue
		rows.append("%s\n%s · trust %d/100 · %d ride(s)" % [r["name"], LEVEL_NAMES[level(id)], int(s["trust"]), int(s["rides"])])
	if unmet > 0:
		rows.append("%d regular(s) you haven't met yet. Keep working." % unmet)
	return "\n\n".join(rows)
