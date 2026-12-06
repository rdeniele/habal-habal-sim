class_name BookingSystem
extends Node
## The ride-hailing loop (the "Sakay" app logic):
##   OFFLINE -> (go online) -> SEARCHING -> REQUEST (15 s to accept)
##   -> TO_PICKUP -> BOARDING (passenger walks to the motor) -> TO_DROPOFF -> paid + rated
##   -> back to SEARCHING
##
## While a passenger is on board we track a "comfort" score (0-100). Hard braking,
## bumping into things and going too fast lower it. Comfort + trip time = star rating.

signal trip_completed(fare: int, tip: int, stars: int)
signal final_ride_done   # the "Last Ride" trip is finished: time to go home

## The final "Last Ride" booking drops off within this distance of home.
const HOME_DROP_RADIUS := 150.0

enum Stage { OFFLINE, SEARCHING, REQUEST, TO_PICKUP, BOARDING, TO_DROPOFF, BREAK }

const DIALOG_PATH := "res://data/dialog/passengers.json"

const PICKUP_RADIUS := 7.5        # how close the motor must stop to the passenger (m)
const DROPOFF_RADIUS := 8.5
const STOP_SPEED := 1.6           # "stopped" = slower than this (m/s)
const BOARD_ABORT_DISTANCE := 3.0 # rider drives off while passenger walks over
const PICKUP_MIN_M := 80.0        # distances are "city block" distances (|dx| + |dz|)
const PICKUP_MAX_M := 450.0
const TRIP_MIN_M := 150.0
const TRIP_MAX_M := 800.0
const EXPECTED_SPEED := 18.0      # m/s: normal city riding is about 65 km/h
const SLOW_SPEED_KMH := 20.0      # below this, a passenger considers the ride slow
const NORMAL_SPEED_KMH := 65.0    # comfortable normal target
const FAST_SPEED_KMH := 80.0      # above this, the ride is clearly fast

# Comfort penalties
const HARD_BRAKE_DECEL := 8.5     # m/s^2 counts as a hard brake
const HARD_BRAKE_PENALTY := 30.0  # comfort per second of hard braking
const SCARY_SPEED_KMH := 70.0  # Tutorial passenger's comfort limit.
const CRASH_REVIEWS := [
	"Indi na gid liwat! Halos mapatay ako!",
	"Delikado magmaneho!",
	"Nagdalagan ako pauli. Wala gid tani bituon!",
	"Wala preno si manong!",
]
const PACE_LABEL := {"quick": "Fast ride (65-80+ km/h)", "steady": "Normal ride (around 65 km/h)", "gentle": "Slow ride (around 20 km/h)"}
const SCARY_SPEED_PENALTY := 1.0  # only sustained preference mismatches reduce comfort
const BUMP_PENALTY := 3.0         # comfort per m/s of impact

## Special bookings. weight = how often; trip = drop-off distance range; the rest is the reward.
const JOBS := [
	{"id": "normal", "weight": 40},
	{"id": "rush", "weight": 14, "tag": "RUSH", "note": "Late na! Arrive quickly for a 50% bonus."},
	{"id": "careful", "weight": 12, "tag": "FRAGILE", "note": "Carrying a cake. Ride smooth for +₱60."},
	{"id": "long", "weight": 10, "tag": "LONG TRIP", "note": "Far drop-off, bigger fare.", "trip": [800.0, 1800.0]},
	{"id": "short", "weight": 10, "tag": "QUICK HOP", "note": "Just around the corner. +₱25.", "trip": [80.0, 200.0], "bonus": 25},
	{"id": "pasalubong", "weight": 8, "tag": "PASALUBONG", "note": "Heavy bags of piaya. +₱40 if you keep it steady.", "bonus": 40},
	{"id": "generous", "weight": 6, "tag": "BIGAY-TIP", "note": "Promises a good tip for a 5-star ride."},
]

const PICKUP_COLOR := Color("#2ecc71")
const DROPOFF_COLOR := Color("#ff8c42")

var stage: Stage = Stage.OFFLINE
var last_ride := false   # player pressed "Last Ride": next booking ends near home

var world: GameWorld
var player: Player
var motor: Motorcycle
var hud: HUD
var phone: Phone
var cam: FollowCamera
var regulars := Regulars.new()
# set by CityDay
var fare_multiplier := 1.0         # rain / festival demand
var wait_multiplier := 1.0         # fewer bookings in the rain
var raining := false               # passengers get your spare raincoat
var ride_lines: Array = []         # what passengers say about today's conditions
var rough_ride := 0.0              # comfort lost per second right now
var _request_seconds := Economy.BOOKING_ACCEPT_SECONDS
var _story_pending := false        # a suki story moment is waiting / showing

var _rng := RandomNumberGenerator.new()
var _names: Array = []
var _personalities: Array = []
var _rider_replies: Dictionary = {}
var _personality_bag: Array = []   # shuffled; refilled when empty (no repeats in a row)
var _billionaire: Dictionary = {}  # a rare passenger, kept out of the bag
var rich_chance := Economy.BILLIONAIRE_BOOKING_CHANCE
var vip_chance := Economy.BILLIONAIRE_VIP_CHANCE
var office: Dictionary = {}        # the Acqron office (an address, like any drop-off)
const OFFICE_FROM_HOME := 1500.0   # city-block meters
const VIP_MIN_TRIP := 700.0        # only a VIP drive if the office is really far from the pickup
const VIP_JOB := {"id": "vip", "tag": "VIP", "note": "Long drive to the Acqron office. Smooth and safe pays big."}
var _next_request_in := 0.0
var _request: Dictionary = {}
var _request_time_left := 0.0
var _peeked := false               # phone popped up by itself for this request
var _passenger: Passenger
var _marker: TargetMarker
var _sfx: AudioStreamPlayer
var _comfort := 100.0
var _pickup_time := 0.0
var _trip_time := 0.0
var _moving_seconds := 0.0
var _slow_seconds := 0.0
var _fast_seconds := 0.0
var _pace_mismatch_seconds := 0.0
var _complain_cooldown := 0.0
var _said_ride_line := false
var _pending_reply_type := ""
var _reply_sequence := 0
var _board_start := Vector3.ZERO


func _ready() -> void:
	_rng.randomize()
	_marker = TargetMarker.new()
	add_child(_marker)
	_sfx = AudioStreamPlayer.new()
	_sfx.bus = "SFX"
	add_child(_sfx)
	_load_dialog()


## Called once by the game with references to everything we need.
func setup(p_world: GameWorld, p_player: Player, p_motor: Motorcycle, p_hud: HUD, p_cam: FollowCamera) -> void:
	world = p_world
	player = p_player
	motor = p_motor
	hud = p_hud
	cam = p_cam
	phone = hud.phone
	phone.online_toggled.connect(_on_online_toggled)
	phone.accept_pressed.connect(accept)
	phone.decline_pressed.connect(decline)
	phone.cancel_pressed.connect(cancel_trip)
	phone.last_ride_pressed.connect(request_last_ride)
	hud.passenger_reply_selected.connect(_on_passenger_reply_selected)
	phone.break_pressed.connect(toggle_break)
	phone.suki_pressed.connect(show_regulars)
	motor.bumped.connect(_on_bumped)
	_place_office()
	regulars.setup(world)


func _load_dialog() -> void:
	var text := FileAccess.get_file_as_string(DIALOG_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_names = parsed.get("names", [])
		_personalities = parsed.get("personalities", [])
		_rider_replies = parsed.get("rider_replies", {})
		_billionaire = parsed.get("billionaire", {})
	if _names.is_empty():
		_names = ["Juan"]
	if _personalities.is_empty():
		push_warning("No passenger personalities loaded from %s" % DIALOG_PATH)


## Current GPS target for the trip ({} when there's none).
func get_target() -> Dictionary:
	if _request.is_empty():
		return {}   # trip was just cleared (finished / cancelled this frame)
	match stage:
		Stage.TO_PICKUP, Stage.BOARDING:
			return {"pos": _request["pickup"]["pos"], "color": PICKUP_COLOR}
		Stage.TO_DROPOFF:
			return {"pos": _request["dropoff"]["pos"], "color": DROPOFF_COLOR}
	return {}


## Online and taking bookings (not offline, not on a break).
func is_working() -> bool:
	return stage != Stage.OFFLINE and stage != Stage.BREAK


func is_busy() -> bool:
	return stage in [Stage.TO_PICKUP, Stage.BOARDING, Stage.TO_DROPOFF]


func has_request() -> bool:
	return stage == Stage.REQUEST


# --- Main loop ---------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if world == null:
		return
	var t: Dictionary = GameState.today
	phone.set_stats(int(t["fares"]) + int(t["tips"]), int(t["rides"]), GameState.rating)
	_complain_cooldown = maxf(0.0, _complain_cooldown - delta)

	if is_busy() and _request.is_empty():
		stage = Stage.SEARCHING   # safety: a trip without data can't continue
	match stage:
		Stage.SEARCHING:
			if _story_pending:
				return   # no new bookings while a suki is talking to you
			_next_request_in -= delta
			if GameState.energy <= 0.0:
				stage = Stage.BREAK
				phone.show_message("Pahuway anay", "Kapoy ka na gid. Pahuway kag kaon ukon inom anay antes magbalik sa trabaho.")
				_refresh_last_ride_button()
			elif _next_request_in <= 0.0:
				_make_request()
		Stage.REQUEST:
			_request_time_left -= delta
			phone.update_request_timer(_request_time_left / _request_seconds)
			if _request_time_left <= 0.0:
				decline()
				hud.show_toast("Booking expired", 2.0)
		Stage.TO_PICKUP:
			_pickup_time += delta
			var pickup_pos: Vector3 = _request["pickup"]["pos"]
			_update_nav(pickup_pos, "PICKUP · %s" % _request["name"], PICKUP_COLOR)
			if _motor_stopped_near(pickup_pos, PICKUP_RADIUS):
				_start_boarding()
		Stage.BOARDING:
			if _flat_dist(motor.global_position, _board_start) > BOARD_ABORT_DISTANCE:
				# Rider drove away: passenger goes back and keeps waiting.
				_passenger.wait_again(_request["pickup"]["pos"])
				stage = Stage.TO_PICKUP
				hud.show_dialog(str(_request["name"]), "Uy! Hulat anay!")
		Stage.TO_DROPOFF:
			_trip_time += delta
			_track_comfort(delta)
			var drop_pos: Vector3 = _request["dropoff"]["pos"]
			_update_nav(drop_pos, "DROP-OFF · %s" % _request["dropoff"]["label"], DROPOFF_COLOR)
			if not _said_ride_line and _trip_time > 12.0:
				_said_ride_line = true
				_say("ride")
			if _motor_stopped_near(drop_pos, DROPOFF_RADIUS):
				_complete_trip()


# --- Going online / requests -------------------------------------------------

func _on_online_toggled(go_online: bool) -> void:
	if go_online:
		go_online_now()
	else:
		go_offline()


func go_online_now() -> void:
	if stage != Stage.OFFLINE:
		return
	if not GameState.has_license or not GameState.motor_available():
		phone.show_message("Can't go online yet", "You need a driver's license and a motor (bought, or rented for today at the Motor Shop).")
		hud.show_toast("You need a license and a motor first!", 2.5)
		return
	stage = Stage.SEARCHING
	last_ride = false
	_schedule_next_request(true)
	phone.set_online(true)
	_refresh_last_ride_button()
	phone.show_message("Looking for passengers...", "Stay near the roads. Bookings come faster when your rating is high.")


func go_offline() -> void:
	if is_busy():
		hud.show_toast("Finish your trip first!", 2.0)
		return
	stage = Stage.OFFLINE
	_request = {}
	last_ride = false
	phone.set_online(false)
	_refresh_last_ride_button()
	phone.show_message("You're offline", "Go online to start getting bookings from passengers around Bacolod.")
	_hide_nav()


## Wait time until the next booking. Lower rating = longer wait.
func _schedule_next_request(first: bool) -> void:
	var wait := _rng.randf_range(Economy.BOOKING_INTERVAL_MIN, Economy.BOOKING_INTERVAL_MAX)
	wait *= 1.0 + (5.0 - GameState.rating) * Economy.BOOKING_LOW_RATING_SLOWDOWN
	if first:
		wait *= 0.5
	_next_request_in = wait * wait_multiplier


## "Last Ride" button: the next booking will be the final one, ending near home.
func request_last_ride() -> void:
	if stage == Stage.OFFLINE or last_ride:
		return
	last_ride = true
	_refresh_last_ride_button()
	hud.show_toast("Last Ride ON: your next booking drops off near home.", 3.0)
	if stage == Stage.REQUEST:
		decline()   # swap the current offer for a final one
		_next_request_in = 1.5


func _refresh_last_ride_button() -> void:
	phone.set_last_ride_state(stage != Stage.OFFLINE and stage != Stage.BREAK, last_ride)
	phone.set_break_state(stage != Stage.OFFLINE, stage == Stage.BREAK, not is_busy())


## Pause bookings for a break (eat, drink, rest) without going offline.
func toggle_break() -> void:
	if stage == Stage.BREAK:
		stage = Stage.SEARCHING
		_schedule_next_request(true)
		phone.set_status_text(" ● ONLINE ")
		phone.show_message("Looking for passengers...", "Break's over. Bookings are coming again.")
		hud.show_toast("Break over. Back to work!", 2.0)
	elif stage == Stage.SEARCHING or stage == Stage.REQUEST:
		if stage == Stage.REQUEST:
			decline()
		stage = Stage.BREAK
		phone.set_status_text(" ☕ ON BREAK ")
		phone.show_message("On break", "No bookings while you rest. Eat, drink, or stand still on foot to recover energy. Tap END BREAK when ready.")
		hud.show_toast("On break. Pahuway anay! (Rest a while)", 2.5)
	_refresh_last_ride_button()


func _pick_pace(kind: String) -> String:
	var roll := _rng.randf()
	if kind in ["student", "teen"]:
		return "quick" if roll < 0.75 else ("steady" if roll < 0.95 else "gentle")
	if kind in ["lola", "lolo", "buntis"]:
		return "gentle" if roll < 0.75 else ("steady" if roll < 0.95 else "quick")
	return "steady" if roll < 0.5 else ("quick" if roll < 0.75 else "gentle")


func _make_request() -> void:
	var here := motor.global_position
	if not last_ride and GameState.story_done:
		var suki := regulars.pick(here)
		if not suki.is_empty():
			_offer_regular(suki)
			return
	var job := _pick_job()
	var pickup := _pick_point(here, PICKUP_MIN_M, PICKUP_MAX_M, {})
	var dropoff := {}
	if not pickup.is_empty():
		if last_ride:
			dropoff = _pick_near_home(pickup)
		else:
			var span: Array = job.get("trip", [TRIP_MIN_M, TRIP_MAX_M])
			dropoff = _pick_point(pickup["pos"], span[0], span[1], pickup)
	if pickup.is_empty() or dropoff.is_empty():
		_next_request_in = 3.0   # try again soon
		return
	var trip_m := _city_dist(pickup["pos"], dropoff["pos"])
	var rich := not _billionaire.is_empty() and _rng.randf() < rich_chance
	# the billionaire often wants a VIP drive to his office
	if rich and not last_ride and not office.is_empty() and _rng.randf() < vip_chance \
			and _city_dist(pickup["pos"], office["pos"]) >= VIP_MIN_TRIP:
		job = VIP_JOB
		dropoff = office
		trip_m = _city_dist(pickup["pos"], office["pos"])
	var person := _billionaire if rich else _next_personality()
	var kind: String = person.get("id", "")
	var pace := _pick_pace(kind)
	var female := Passenger.is_female_for(kind, _rng)
	var lang := "hil"
	_request = {
		"name": "Boss (Billionaire)" if rich else Passenger.random_name(female, _rng),
		"female": female,
		"rating": _rng.randf_range(4.3, 5.0),
		"personality": person,
		"pace": pace,
		"pace_label": PACE_LABEL[pace],
		"lang": lang,
		"pickup": pickup,
		"dropoff": dropoff,
		"pickup_m": _city_dist(here, pickup["pos"]),
		"trip_m": trip_m,
		"fare": int(round(Economy.calc_fare(trip_m / 1000.0, GameState.hour_of_day()) * fare_multiplier)),
		"surge": Economy.is_surge(GameState.hour_of_day()) or fare_multiplier > 1.0,
		"final": last_ride,
		"job": {} if last_ride else job,
	}
	_show_offer(Economy.BOOKING_ACCEPT_SECONDS)


## A booking from a regular passenger: same person, same places every time.
func _offer_regular(suki: Dictionary) -> void:
	var person := {}
	for p: Dictionary in _personalities:
		if p.get("id", "") == suki["kind"]:
			person = p.duplicate(true)
	if not person.is_empty():
		person["lines"]["greeting"] = {"hil": [suki["greeting"]]}
	var pickup: Dictionary = suki["pickup"]
	var dropoff: Dictionary = suki["dropoff"]
	var trip_m := _city_dist(pickup["pos"], dropoff["pos"])
	var personal: bool = suki["personal"]
	var fare := int(round(Economy.calc_fare(trip_m / 1000.0, GameState.hour_of_day()) * fare_multiplier))
	if personal:
		fare = int(round(fare * Economy.PERSONAL_FARE_MULTIPLIER))
	_request = {
		"name": suki["name"],
		"female": suki["female"],
		"rating": 5.0,
		"personality": person,
		"pace": suki["pace"],
		"pace_label": PACE_LABEL[suki["pace"]],
		"lang": "hil",
		"pickup": pickup,
		"dropoff": dropoff,
		"pickup_m": _city_dist(motor.global_position, pickup["pos"]),
		"trip_m": trip_m,
		"fare": fare,
		"surge": Economy.is_surge(GameState.hour_of_day()) or fare_multiplier > 1.0,
		"final": false,
		"personal": personal,
		"regular": suki["id"],
		"seed": suki["seed"],
		"job": {"id": "suki", "tag": "SUKI", "note": "\"%s\"" % suki["message"] if personal \
				else "A familiar passenger. Ride well to earn their trust."},
	}
	_show_offer(Economy.PERSONAL_ACCEPT_SECONDS if personal else Economy.BOOKING_ACCEPT_SECONDS)


func _show_offer(seconds: float) -> void:
	stage = Stage.REQUEST
	hud.clear_replies()
	_request_seconds = seconds
	_request_time_left = seconds
	phone.show_request(_request)
	_peeked = not phone.is_open
	if _peeked:
		phone.open(false)
	_play(Sfx.ping())


## The Acqron office: one fixed address about 1.5 km from home, marked with a sign.
func _place_office() -> void:
	var home: Vector3 = world.get_place("home")["door"]
	var best := INF
	for p in world.address_points:
		var off := absf(_city_dist(home, p["pos"]) - OFFICE_FROM_HOME)
		if off < best:
			best = off
			office = p.duplicate()
	if office.is_empty():
		return
	office["label"] = "Acqron Office, %s" % str(office.get("street", "Bacolod"))
	var to_road: Vector3 = (office["road_dir"] as Vector3).normalized()
	var sign := Node3D.new()
	sign.name = "AcqronOffice"
	world.add_child(sign)
	sign.global_position = (office["pos"] as Vector3) - to_road * 1.2
	sign.rotation.y = atan2(to_road.x, to_road.z)   # the sign faces the road
	for x: float in [-1.35, 1.35]:
		LowPoly.box(sign, Vector3(0.14, 2.9, 0.14), Color("#3a3f4a"), Vector3(x, 1.45, 0))
	LowPoly.box(sign, Vector3(3.1, 1.25, 0.12), Color("#0d1526"), Vector3(0, 3.0, 0))
	LowPoly.box(sign, Vector3(3.1, 0.12, 0.16), Color("#4f8cff"), Vector3(0, 2.36, 0))
	for line: Array in [["ACQRON", 3.22, 0.62, Color.WHITE], ["OFFICE  ·  acqron.com", 2.68, 0.26, Color("#9fc0ff")]]:
		for face: float in [1.0, -1.0]:
			var l := LowPoly.label(sign, line[0], Vector3(0, line[1], 0.08 * face), line[2])
			l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
			l.double_sided = false
			l.rotation.y = 0.0 if face > 0 else PI
			l.modulate = line[3]
			l.visibility_range_end = 150.0


## Which kind of booking comes in next.
func _pick_job() -> Dictionary:
	var total := 0
	for j: Dictionary in JOBS:
		total += int(j["weight"])
	var r := _rng.randi() % total
	for j: Dictionary in JOBS:
		r -= int(j["weight"])
		if r < 0:
			return j
	return JOBS[0]


## The extra money a special booking earns, if you met its condition.
func _job_bonus(fare: int, stars: int) -> int:
	var job: Dictionary = _request.get("job", {})
	match str(job.get("id", "")):
		"vip":
			if stars < 4:
				return 0
			return Economy.VIP_BONUS + (Economy.VIP_SMOOTH_BONUS if _comfort >= 85.0 else 0)
		"rush":
			return int(fare * 0.5) if _trip_time <= float(_request["trip_m"]) / EXPECTED_SPEED + 12.0 else 0
		"careful":
			return 60 if _comfort >= 85.0 else 0
		"pasalubong":
			return int(job["bonus"]) if _comfort >= 70.0 else 0
		"short":
			return int(job["bonus"])
		"generous":
			return _rng.randi_range(80, 200) if stars == 5 else 0
	return 0


## Next passenger type from a shuffled bag, so every type shows up before any repeats.
func _next_personality() -> Dictionary:
	if _personalities.is_empty():
		return {}
	# Overnight rides are common for call-center and other shift workers.
	if GameState.hour_of_day() >= 21.0 or GameState.hour_of_day() < 6.0:
		var night_roll := _rng.randf()
		var night_type := "call_center" if night_roll < 0.5 else ("nurse" if night_roll < 0.68 else "")
		if night_type != "":
			for p: Dictionary in _personalities:
				if str(p.get("id", "")) == night_type:
					return p
	if _personality_bag.is_empty():
		_personality_bag = _personalities.duplicate()
		_personality_bag.shuffle()
	return _personality_bag.pop_back()


## A drop-off spot close to home (for the Last Ride).
func _pick_near_home(exclude: Dictionary) -> Dictionary:
	var home: Vector3 = world.get_place("home")["door"]
	var options: Array[Dictionary] = []
	for p in world.address_points:
		if p != exclude and _flat_dist(p["pos"], home) < HOME_DROP_RADIUS:
			options.append(p)
	if options.is_empty():
		return {}
	return options[_rng.randi() % options.size()]


## Random address point whose city-block distance from `from` is in [min_m, max_m].
func _pick_point(from: Vector3, min_m: float, max_m: float, exclude: Dictionary) -> Dictionary:
	# List every spot in range first, then pick one at random (on a big city map,
	# random guessing across the whole city often missed the few spots near you).
	var options: Array[Dictionary] = []
	for p in world.address_points:
		if p == exclude:
			continue
		var d := _city_dist(from, p["pos"])
		if d >= min_m and d <= max_m:
			options.append(p)
	if options.is_empty():
		return {}
	return options[_rng.randi() % options.size()]


func accept() -> void:
	if stage != Stage.REQUEST:
		return
	stage = Stage.TO_PICKUP
	_refresh_last_ride_button()
	_pickup_time = 0.0
	# Spawn the passenger waiting on the sidewalk.
	_passenger = Passenger.new()
	get_parent().add_child(_passenger)
	var person_kind: String = (_request["personality"] as Dictionary).get("id", "")
	var look_rng := _rng
	if _request.has("regular"):   # a regular always looks the same
		look_rng = RandomNumberGenerator.new()
		look_rng.seed = int(_request["seed"])
	_passenger.build(look_rng, str(_request["name"]), person_kind, bool(_request["female"]))
	if _request.has("regular"):
		_passenger.add_name_tag(str(_request["name"]))
	var pickup: Dictionary = _request["pickup"]
	var pos: Vector3 = pickup["pos"]
	var road_dir: Vector3 = pickup["road_dir"]
	_passenger.global_position = pos
	_passenger.face(pos + road_dir)
	_passenger.reached_motor.connect(_on_passenger_reached_motor)
	_marker.show_at(pos, PICKUP_COLOR, "PICKUP: %s" % _request["name"])
	phone.show_trip("Pick up %s" % _request["name"], ["● %s" % pickup["label"], "Fare %s" % Economy.format_peso(int(_request["fare"]))], true)
	phone.set_toggle_enabled(false)
	if _peeked:
		_close_peek_later()


func decline() -> void:
	if stage != Stage.REQUEST:
		return
	stage = Stage.SEARCHING
	_request = {}
	_schedule_next_request(false)
	phone.show_message("Looking for passengers...", "Stay near the roads. Bookings come faster when your rating is high.")
	if _peeked:
		phone.close()


func cancel_trip() -> void:
	if stage != Stage.TO_PICKUP and stage != Stage.BOARDING:
		return
	if _passenger != null:
		_passenger.queue_free()
		_passenger = null
	GameState.today["cancelled"] = int(GameState.today["cancelled"]) + 1
	if _request.has("regular"):
		regulars.change_trust(str(_request["regular"]), Economy.TRUST_CANCEL)
	hud.show_toast("Trip cancelled", 2.0)
	_back_to_searching()


## Drop everything (used by debug respawn): passenger disappears, back to searching.
func abort_trip() -> void:
	hud.clear_replies()
	if not is_busy():
		return
	motor.detach_passenger()
	if _passenger != null:
		_passenger.queue_free()
		_passenger = null
	_back_to_searching()


# --- Pickup ------------------------------------------------------------------

func _start_boarding() -> void:
	stage = Stage.BOARDING
	_board_start = motor.global_position
	# Walk to the right side of the motor, next to the back seat.
	var side := motor.global_position + motor.global_transform.basis * Vector3(0.8, 0, 0.6)
	_passenger.walk_to_motor(side)


func _on_passenger_reached_motor() -> void:
	if stage != Stage.BOARDING:
		return
	_passenger.sit_on(motor.get_seat_mount(), Motorcycle.PASSENGER_SEAT)
	motor.attach_passenger(_passenger)
	if raining:
		_passenger.model.set_raincoat(true, Color("#3a86ff"))
		hud.show_toast("Ginpahuram mo sang kapote ang pasahero.", 2.5)
	stage = Stage.TO_DROPOFF
	_trip_time = 0.0
	_moving_seconds = 0.0
	_slow_seconds = 0.0
	_fast_seconds = 0.0
	_pace_mismatch_seconds = 0.0
	_comfort = 100.0
	_said_ride_line = false
	var drop: Dictionary = _request["dropoff"]
	_marker.show_at(drop["pos"], DROPOFF_COLOR, "DROP-OFF")
	phone.show_trip("Drop off %s" % _request["name"], ["● %s" % drop["label"], _request["pace_label"], "Fare %s" % Economy.format_peso(int(_request["fare"]))], false)
	_say("greeting")


# --- During the ride ---------------------------------------------------------

func _track_comfort(delta: float) -> void:
	var before := _comfort
	if motor.last_accel < -HARD_BRAKE_DECEL:
		_comfort -= HARD_BRAKE_PENALTY * delta
	var speed := motor.get_speed_kmh()
	if speed >= 8.0:
		_moving_seconds += delta
		if speed <= SLOW_SPEED_KMH:
			_slow_seconds += delta
		if speed >= FAST_SPEED_KMH:
			_fast_seconds += delta
	var pace: String = _request.get("pace", "steady")
	var mismatch := (pace == "quick" and speed > 8.0 and speed <= SLOW_SPEED_KMH) \
		or (pace in ["steady", "gentle"] and speed >= FAST_SPEED_KMH)
	if mismatch:
		_pace_mismatch_seconds += delta
	else:
		_pace_mismatch_seconds = maxf(0.0, _pace_mismatch_seconds - delta * 2.0)
	if _pace_mismatch_seconds > 8.0:
		_comfort -= SCARY_SPEED_PENALTY * delta
	_comfort -= rough_ride * delta
	_comfort = maxf(0.0, _comfort)
	if _comfort < before and _comfort < 80.0:
		_maybe_complain()


func _on_bumped(impact: float) -> void:
	if stage != Stage.TO_DROPOFF:
		return
	_comfort = maxf(0.0, _comfort - impact * BUMP_PENALTY)
	_maybe_complain()


func _maybe_complain() -> void:
	if _complain_cooldown > 0.0:
		return
	_complain_cooldown = 6.0
	_say("complain")


## A fist fight started: a passenger on board gets off scared and cancels (no fare, 1 star).
func on_fight_started() -> void:
	if stage == Stage.TO_DROPOFF and _passenger != null:
		on_crash()
		hud.show_toast("Your passenger got scared and left!\nNo fare · ★☆☆☆☆", 3.5)


## You hit someone walking: big comfort hit for your passenger.
func on_hit_person() -> void:
	if stage == Stage.TO_DROPOFF:
		_comfort = maxf(0.0, _comfort - 40.0)
		_complain_cooldown = 0.0
		_maybe_complain()


## Called by the game when the rider crashes and falls off.
func on_crash(lethal: bool = false) -> void:
	if stage != Stage.TO_DROPOFF or _passenger == null:
		return
	# Passenger falls off too, gets scared and cancels: no fare, 1 star.
	if _request.has("regular"):
		lethal = false   # regulars always survive; they just trust you less
		regulars.change_trust(str(_request["regular"]), Economy.TRUST_CRASH)
	hud.clear_replies()
	motor.detach_passenger()
	var off := motor.global_position + motor.global_transform.basis * Vector3(1.2, 0, 0.8)
	_passenger.get_off_and_leave(get_parent(), off + Vector3.UP * 0.05, _nearest_sidewalk(off))
	_passenger.fall(motor.global_transform.basis.x * 2.0 + motor.get_forward() * 2.5 + Vector3.UP * 3.0, lethal)
	if not lethal:
		# they get up, run away from you, and leave a one-star review
		var away := off - motor.global_position
		away.y = 0.0
		var side := _nearest_sidewalk(off)
		_passenger.run_away(side, side + away.normalized() * 25.0)
		_passenger.got_up.connect(_post_crash_review.bind(_passenger, str(_request["name"])), CONNECT_ONE_SHOT)
		_say("complain", false)
	_passenger = null
	GameState.add_rating(1)
	GameState.today["cancelled"] = int(GameState.today["cancelled"]) + 1
	# you pay for their treatment and lose time helping them
	var fee := Tuning.CRASH_PASSENGER_FEE
	GameState.add_money(-fee)
	GameState.today["clinic"] = int(GameState.today["clinic"]) + fee
	GameState.time_hours += Tuning.CRASH_PASSENGER_HOURS
	var cost := "Bayad sa bulong: -%s · nadula ang %d ka minutos" % [Economy.format_peso(fee), int(Tuning.CRASH_PASSENGER_HOURS * 60.0)]
	hud.show_toast(("Your passenger died in the crash." if lethal else "Passenger cancelled the trip!")
		+ "\nNo fare · ★☆☆☆☆\n" + cost, 4.5)
	_play(Sfx.error())
	_back_to_searching()


## The one-star review, posted once they're back on their feet.
func _post_crash_review(who: Passenger, passenger_name: String) -> void:
	who.add_name_tag("\u2605\u2606\u2606\u2606\u2606")
	hud.show_toast("%s ran away and left a review:\n\u2605\u2606\u2606\u2606\u2606  \"%s\"" % [passenger_name, CRASH_REVIEWS[_rng.randi() % CRASH_REVIEWS.size()]], 5.0)
	_play(Sfx.error())


# --- Drop-off ----------------------------------------------------------------

func _complete_trip() -> void:
	var fare := int(_request["fare"])
	var stars := _calc_stars()
	var tip := 0
	if stars == 5 and _rng.randf() < Economy.TIP_CHANCE_5_STAR:
		tip = _rng.randi_range(Economy.TIP_MIN, Economy.TIP_MAX)
	if (_request["personality"] as Dictionary).get("id", "") == "billionaire" and stars >= 4:
		tip = _rng.randi_range(Economy.BILLIONAIRE_TIP_MIN, Economy.BILLIONAIRE_TIP_MAX)
	tip += _job_bonus(fare, stars)
	var suki_id := str(_request.get("regular", ""))
	if suki_id != "":
		tip += regulars.tip(suki_id, stars)
		regulars.record_ride(suki_id, stars)

	motor.detach_passenger()
	var off := motor.global_position + motor.global_transform.basis * Vector3(1.0, 0, 0.6)
	var drop: Dictionary = _request["dropoff"]
	_passenger.get_off_and_leave(get_parent(), off + Vector3.UP * 0.05, drop["pos"])
	_passenger = null
	_say("thanks" if stars >= 3 else "complain")

	GameState.add_money(fare + tip)
	GameState.add_rating(stars)
	GameState.today["rides"] = int(GameState.today["rides"]) + 1
	GameState.today["fares"] = int(GameState.today["fares"]) + fare
	GameState.today["tips"] = int(GameState.today["tips"]) + tip

	var star_text := "★".repeat(stars) + "☆".repeat(5 - stars)
	var tip_text := "  (+%s tip!)" % Economy.format_peso(tip) if tip > 0 else ""
	hud.show_toast("+%s%s\n%s" % [Economy.format_peso(fare), tip_text, star_text], 3.5)
	_play(Sfx.cash())
	trip_completed.emit(fare, tip, stars)
	if suki_id != "" and stars >= 4:
		var lines := regulars.take_story(suki_id)
		if not lines.is_empty():
			_play_story(suki_id, lines)
	if bool(_request.get("final", false)):
		_finish_last_ride()
	else:
		_back_to_searching()


## A short story moment with a regular, after you drop them off.
func _play_story(id: String, lines: Array) -> void:
	_story_pending = true
	await get_tree().create_timer(2.0).timeout
	while hud.dialog_box.is_open or absf(motor.speed) >= STOP_SPEED:
		await get_tree().create_timer(0.3).timeout
	hud.clear_replies()
	for line: Array in lines:
		await hud.dialog_box.say(str(line[0]), str(line[1]))
	_story_pending = false
	hud.show_toast("Suki level: %s" % Regulars.LEVEL_NAMES[regulars.level(id)], 3.0)


## Phone button "MGA SUKI" (not while a booking or trip is on screen).
func show_regulars() -> void:
	if stage == Stage.REQUEST or is_busy():
		hud.show_toast("Finish your booking first.", 2.0)
		return
	phone.show_message("Mga suki", regulars.summary())


## After the final trip: go offline and head home.
func _finish_last_ride() -> void:
	_request = {}
	_marker.hide_marker()
	_hide_nav()
	phone.set_toggle_enabled(true)
	stage = Stage.OFFLINE
	last_ride = false
	phone.set_online(false)
	_refresh_last_ride_button()
	phone.show_message("That's it for today!", "Good work. Ride home, park, and press E at your door to end the day.")
	final_ride_done.emit()


## 5 stars, minus points for low comfort and slow pickup/trip.
func _calc_stars() -> int:
	var stars := 5
	if _comfort < 85.0:
		stars -= 1
	if _comfort < 65.0:
		stars -= 1
	if _comfort < 40.0:
		stars -= 1
	var pace: String = _request.get("pace", "steady")
	var expected_trip := float(_request["trip_m"]) / (5.5 if pace == "gentle" else EXPECTED_SPEED) + 20.0
	var too_slow := pace == "quick" and _moving_seconds >= 10.0 and _slow_seconds > _moving_seconds * 0.45
	if too_slow or _trip_time > expected_trip * 1.4:
		stars -= 1
	if pace in ["steady", "gentle"] and _moving_seconds >= 10.0 and _fast_seconds > _moving_seconds * 0.35:
		stars -= 1
	var expected_pickup := float(_request["pickup_m"]) / EXPECTED_SPEED + 30.0
	if _pickup_time > expected_pickup * 2.0:
		stars -= 1
	return clampi(stars, 1, 5)


func _back_to_searching() -> void:
	_request = {}
	_marker.hide_marker()
	_hide_nav()
	phone.set_toggle_enabled(true)
	stage = Stage.SEARCHING
	_refresh_last_ride_button()
	_schedule_next_request(false)
	phone.show_message("Looking for passengers...", "Stay near the roads. Bookings come faster when your rating is high.")


# --- Helpers -----------------------------------------------------------------

func _say(line_type: String, allow_reply: bool = true) -> void:
	if _request.is_empty():
		return
	var person: Dictionary = _request["personality"]
	if person.is_empty():
		return
	var lines: Dictionary = person["lines"]
	var by_lang: Dictionary = lines.get(line_type, {})
	var options: Variant = by_lang.get("hil", "")
	var text := ""
	if options is Array and not (options as Array).is_empty():
		text = str((options as Array).pick_random())   # several lines per situation: pick one
	elif options is String:
		text = options
	if line_type == "ride" and not ride_lines.is_empty():
		text = str(ride_lines.pick_random())
	if text != "":
		var replies := PackedStringArray()
		if allow_reply:
			_pending_reply_type = line_type
			var topic := line_type
			if line_type == "ride" and _rider_replies.has(person.get("id", "")):
				topic = str(person["id"])
			var translations: Dictionary = _rider_replies.get(topic, {})
			replies = PackedStringArray(translations.get("hil", []))
		hud.show_dialog(str(_request["name"]), text, 8.0 if replies.size() == 2 else 4.5, replies)


func _on_passenger_reply_selected(_index: int) -> void:
	if _request.is_empty() or stage != Stage.TO_DROPOFF:
		return
	_reply_sequence += 1
	var sequence := _reply_sequence
	var response_type := "ride" if _pending_reply_type == "greeting" else _pending_reply_type
	await get_tree().create_timer(2.0).timeout
	if sequence == _reply_sequence and not _request.is_empty() and stage == Stage.TO_DROPOFF:
		_say(response_type, false)


func _update_nav(target: Vector3, text: String, color: Color) -> void:
	var to := target - motor.global_position if player.state == Player.State.RIDING else target - player.global_position
	var target_yaw := atan2(-to.x, -to.z)
	var rel := wrapf(target_yaw - cam.get_yaw(), -PI, PI)
	var dist := Vector2(to.x, to.z).length()
	var dist_text := "%d m" % int(dist) if dist < 1000.0 else "%.1f km" % (dist / 1000.0)
	hud.set_nav("%s   %s" % [text, dist_text], color, rel)
	phone.set_trip_detail(dist_text)


func _hide_nav() -> void:
	hud.hide_nav()


func _motor_stopped_near(point: Vector3, radius: float) -> bool:
	return player.state == Player.State.RIDING \
		and absf(motor.speed) < STOP_SPEED \
		and _flat_dist(motor.global_position, point) < radius


func _nearest_sidewalk(from: Vector3) -> Vector3:
	var best := from
	var best_d := INF
	for p in world.address_points:
		var pos: Vector3 = p["pos"]
		var d := _flat_dist(from, pos)
		if d < best_d:
			best_d = d
			best = pos
	return best


func _close_peek_later() -> void:
	await get_tree().create_timer(2.5).timeout
	if not phone.has_mouse:
		phone.close()


func _play(stream: AudioStream) -> void:
	_sfx.stream = stream
	_sfx.play()


static func _city_dist(a: Vector3, b: Vector3) -> float:
	return absf(a.x - b.x) + absf(a.z - b.z)


static func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
