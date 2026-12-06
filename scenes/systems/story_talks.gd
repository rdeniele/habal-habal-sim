extends Node
## Phase 6: short talks that unlock at milestones. Lines are in data/dialog/milestones.json
## (Hiligaynon only). Nanay waits beside your door, Manong Dodo beside the Motor Shop, and
## Tita Neneng talks to you at any food stall. People only appear when they have news.

const PATH := "res://data/dialog/milestones.json"
const NAMES := {"nanay": "Nanay", "rider": "Manong Dodo", "vendor": "Tita Neneng"}
const WHERE := {"nanay": "at home", "rider": "beside the Motor Shop", "vendor": "at any food stall"}
const RANGE := 2.2

var game: Node3D
var talks: Array = []
var _people: Dictionary = {}    # "nanay" / "rider" -> Passenger
var _told: Array = []           # talks already announced
var _talking := false
var _timer := 0.0


func _ready() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if parsed is Dictionary:
		talks = parsed.get("talks", [])
	if talks.is_empty():
		push_warning("No milestone talks loaded from %s" % PATH)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or _talking or not GameState.story_done:
		return
	_timer = 1.0
	for who: String in NAMES:
		var talk := pending(who)
		if not talk.is_empty() and not _told.has(talk["id"]):
			_told.append(talk["id"])
			game.hud.show_toast("%s wants to talk to you (%s)." % [NAMES[who], WHERE[who]], 4.0)
		if who != "vendor":
			_show_person(who, not talk.is_empty())


## The next talk this character has for you, or {}.
func pending(who: String) -> Dictionary:
	for talk: Dictionary in talks:
		if talk["who"] != who or GameState.story_seen.has(talk["id"]):
			continue
		return talk if _met(str(talk["need"])) else {}
	return {}


func _met(need: String) -> bool:
	if need.begins_with("rides:"):
		return GameState.total_rides + int(GameState.today["rides"]) >= int(need.get_slice(":", 1))
	match need:
		"upgrade":
			return not GameState.upgrades.is_empty()
		"lot":
			return bool(GameState.home["lot"])
		"house":
			return int(GameState.home["step"]) >= Homes.STEPS.size()
		"driver":
			return bool(GameState.home["driver"])
	return false


func _show_person(who: String, on: bool) -> void:
	if not on:
		if _people.has(who):
			_people[who].queue_free()
			_people.erase(who)
		return
	if _people.has(who):
		return
	var place: Dictionary = game.world.get_place("home" if who == "nanay" else "motor_shop")
	var door: Vector3 = place["door"]
	var front: Vector3 = place["front"]
	var person := Passenger.new()
	add_child(person)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(who)
	var look: Dictionary = CharacterModel.random_look(rng, who != "rider", "")
	if who == "nanay":
		look["model"] = "res://assets/characters/npc/nanay_v2.glb"
	elif who == "rider":
		look["model"] = "res://assets/characters/npc/dodo_v2.glb"   # tools/blender/make_dodo_lowpoly.py
	elif who == "vendor":
		look["model"] = "res://assets/characters/npc/neneng_v2.glb"
	look["helmet"] = Color(0, 0, 0, 0)
	person.build_with_look(NAMES[who], look)
	person.add_name_tag(NAMES[who] + "  (!)")
	person.global_position = door + Vector3(-front.z, 0, front.x) * -3.5 + front * 0.6
	person.face(door + front * 4.0)
	_people[who] = person


## Who you could talk to right now ("" = nobody).
func _near() -> String:
	if _talking or not GameState.story_done or game.player.state != Player.State.ON_FOOT or game.booking.is_busy():
		return ""
	for who: String in _people:
		if game.player.global_position.distance_to(_people[who].global_position) < RANGE and not pending(who).is_empty():
			return who
	if game._near_stall() and not pending("vendor").is_empty():
		return "vendor"
	return ""


func prompt() -> String:
	var who := _near()
	return "" if who == "" else "[E]  Talk to %s" % NAMES[who]


## E pressed. Returns true if a talk started.
func try_interact() -> bool:
	var who := _near()
	if who == "":
		return false
	_play_talk(pending(who))
	return true


func _play_talk(talk: Dictionary) -> void:
	_talking = true
	for line: Array in talk["lines"]:
		await game.hud.dialog_box.say(str(line[0]), str(line[1]))
	GameState.story_seen.append(talk["id"])
	_talking = false
	_timer = 0.0
