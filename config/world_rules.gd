class_name WorldRules
extends RefCounted
## Numbers for the living city: people's days, crossings, crime, police and the helmet.
## (Lanes per road are in data/map/road_lanes.json. Prices are in economy.gd.)

# --- People walking ------------------------------------------------------------
const JAYWALK_CHANCE := 0.0          # 0..1 per block: crossing the road away from a zebra crossing
const MIDBLOCK_CROSS_CHANCE := 0.35  # walking past a zebra crossing in the middle of a block: cross it
const CROSS_WAIT_MAX := 6.0          # seconds a person waits at the curb for cars before stepping out anyway
const NPC_DESPAWN_FAR := 190.0       # people only disappear this far away AND out of the camera view...
const NPC_DESPAWN_HARD := 320.0      # ...or this far away, whatever
const NPC_SPAWN_MIN := 35.0          # people step out of doors this far from you
const NPC_SPAWN_MAX := 160.0
const HOMES_PER_PERSON := 1          # (one person living behind each door, picked from its seed)

# --- People's needs (0..100, per in-game hour) --------------------------------
const NPC_HUNGER_PER_HOUR := 7.0
const NPC_THIRST_PER_HOUR := 9.0
const NPC_SLEEP_PER_HOUR := 4.5      # sleepiness while awake
const NPC_HUNGRY_AT := 35.0          # go eat below this
const NPC_THIRSTY_AT := 30.0         # go drink below this
const NPC_SLEEPY_AT := 15.0          # go home to sleep below this
const NPC_EAT_SECONDS := Vector2(14.0, 26.0)   # how long they stand at the stall (real seconds)
const NPC_SEARCH_RADIUS := 260.0     # how far they walk for food or a drink

## Occupations: how many of each, and the hours they are out on the street.
## "out" = list of [from, to] hours (to < from wraps past midnight). Outside those hours they
## are at home (or at work), indoors: not on the street.
const OCCUPATIONS := {
	"day_worker": {"weight": 0.32, "out": [[5.8, 9.0], [11.5, 13.5], [16.5, 19.5]], "sleep": [22.0, 5.5]},
	"student": {"weight": 0.17, "out": [[6.3, 8.0], [11.0, 13.0], [15.5, 18.5]], "sleep": [21.5, 5.8]},
	"vendor": {"weight": 0.14, "out": [[4.5, 19.0]], "sleep": [20.5, 4.2]},
	"homebody": {"weight": 0.13, "out": [[6.5, 10.5], [15.0, 18.0]], "sleep": [21.0, 5.5]},
	"night_shift": {"weight": 0.12, "out": [[13.0, 15.0], [19.5, 22.5], [3.0, 7.0]], "sleep": [7.5, 13.0]},
	"party_goer": {"weight": 0.12, "out": [[11.0, 16.0], [19.5, 3.0]], "sleep": [3.5, 10.5]},
}
## How busy the streets are hour by hour (0..1), on top of who is out. The city wakes up slowly.
const STREET_LIFE := [0.12, 0.1, 0.1, 0.12, 0.18, 0.3, 0.55, 0.85, 1.0, 0.95, 0.9, 0.95,
	1.0, 0.95, 0.9, 0.9, 0.95, 1.0, 0.95, 0.8, 0.6, 0.45, 0.3, 0.18]

# --- Keys, ownership & breaking in ---------------------------------------------
const BREAK_IN_HOUSE_SECONDS := 6.0  # hold E this long to force a door
const BREAK_IN_BIKE_SECONDS := 4.0   # ...a parked motorbike's ignition
const BREAK_IN_CAR_SECONDS := 5.0    # ...a car door
const BREAK_IN_RANGE := 2.2
const WITNESS_RANGE := 24.0          # people this close who can see you notice
const WITNESS_NEAR := 7.0            # this close they notice even with their back turned
const NOISE_CHANCE_PER_SEC := 0.05   # forcing a lock can make noise...
const NOISE_RANGE := 30.0            # ...that people this close hear (and come out to look)
const WITNESS_FIGHT_CHANCE := 0.4    # a witness (or the owner) confronts you; otherwise calls the police
const OWNER_FIGHT_CHANCE := 0.7
const OWNER_FLEES_CHANCE := 0.7      # beaten owner runs off (vehicle left open) instead of going back to it
const PARKED_BIKE_CHANCE := 0.25     # how many homes have a motorbike parked out front
const HOUSE_LOOT := Vector2i(120, 900)   # pesos found inside a house
const CAR_LOOT := Vector2i(40, 450)      # pesos in a glovebox
const OWNER_HOME_WAKES := 0.55       # breaking in while they are home: they wake up

# --- Fights & police -------------------------------------------------------------
const FLEE_CALLS_POLICE := 0.3       # a person running from you calls the police
const GIVE_UP_CHANCE := 0.25         # beaten: just gives up and walks away (no running)
const FIGHT_LOST_CASH := 0.15        # losing a fight: the winner takes this much of your cash...
const FIGHT_LOST_CASH_MAX := 600     # ...at most
const POLICE_SIGHT := 70.0           # police see you this far (when no wall is in the way)
const SEARCH_RADIUS := [0.0, 70.0, 95.0, 120.0]   # search area on the map, by stars
const FOOT_COPS := [0, 1, 1, 2]      # officers on foot by stars (when you are on foot)
const POLICE_CARS := [0, 0, 1, 1]    # patrol cars by stars (plus one motorbike per star)

# --- Helmet ----------------------------------------------------------------------
const NO_HELMET_TICKET := true       # enforcers who see you ride without a helmet pull you over
const NO_HELMET_SIGHT := 28.0

# --- Food going bad (in-game hours) ------------------------------------------------
const FOOD_SHELF_HOURS := 72.0       # food: 3 days
const DRINK_SHELF_HOURS := 720.0     # bottled water / drinks: about a month
const EXPIRED_CAN_EAT := false       # expired: can't be eaten or drunk (throw it away)


# --- Freshness helpers ----------------------------------------------------------------

## In-game hours since the game began (keeps counting across days, sleep and jail).
static func now_hours() -> float:
	return (GameState.day - 1) * 24.0 + GameState.time_hours


## Is this food/drink item a drink? (more thirst than hunger, like water, softdrinks, coffee)
static func is_drink(item: Dictionary) -> bool:
	if item.has("drink"):
		return bool(item["drink"])
	return float(item.get("thirst", 0)) > float(item.get("hunger", 0))


static func shelf_hours(item: Dictionary) -> float:
	return DRINK_SHELF_HOURS if is_drink(item) else FOOD_SHELF_HOURS


## Mark an item as bought now (`age` = hours old already).
static func stamp(item: Dictionary, age: float = 0.0) -> void:
	item["bought_at"] = now_hours() + age if age < 0.0 else now_hours() - age


static func hours_left(item: Dictionary) -> float:
	if not item.has("bought_at"):
		return shelf_hours(item)
	return float(item["bought_at"]) + shelf_hours(item) - now_hours()


static func is_expired(item: Dictionary) -> bool:
	return item.has("hunger") and hours_left(item) <= 0.0


## "Fresh: 2 days 5 h" / "Expired" for the inventory.
static func freshness_text(item: Dictionary, short: bool = false) -> String:
	var left := hours_left(item)
	if left <= 0.0:
		return "EXP" if short else "Expired"
	var days := int(left / 24.0)
	var hours := int(left) % 24
	if short:
		return "%dd" % days if days > 0 else "%dh" % maxi(hours, 1)
	if days > 0:
		return "Good for %d day%s %d h" % [days, "s" if days > 1 else "", hours]
	return "Good for %d h  (eat it soon)" % maxi(hours, 1) if not is_drink(item) else "Good for %d h" % maxi(hours, 1)


## Is `hour` inside [from, to) (wrapping past midnight when to < from)?
static func in_window(hour: float, w: Array) -> bool:
	var a := float(w[0])
	var b := float(w[1])
	return (hour >= a and hour < b) if a <= b else (hour >= a or hour < b)


static func street_life(hour: float) -> float:
	var h := int(floor(fmod(hour, 24.0)))
	var t := fmod(hour, 1.0)
	return lerpf(float(STREET_LIFE[h]), float(STREET_LIFE[(h + 1) % 24]), t)
