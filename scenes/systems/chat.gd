class_name Chat
extends Node
## Talk to people on the street: stand next to someone and press E. They stop and turn to you,
## say hello, and you pick what to ask from a few topics (Hiligaynon only, see
## data/dialog/chat.json). Choose "End conversation" any time to walk away. Your hands are busy
## while you talk, like with the phone, petting or eating (see Game._busy_with).

const PATH := "res://data/dialog/chat.json"
const RANGE := 2.4         # how close you must stand to someone to talk
const END_TEXT := "End conversation"
const TOPICS_SHOWN := 3

var game: Node3D
var _data: Dictionary = {}
var _talking := false
var _rng := RandomNumberGenerator.new()


func setup(p_game: Node3D) -> void:
	game = p_game
	_rng.randomize()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if parsed is Dictionary:
		_data = parsed
	if _data.is_empty():
		push_warning("No street talk loaded from %s" % PATH)


func is_talking() -> bool:
	return _talking


## The person you could talk to right now, or null.
func nearest() -> Pedestrian:
	if game == null or _talking or _data.is_empty() or game.player.state != Player.State.ON_FOOT:
		return null
	var at: Vector3 = game.player.global_position
	var best: Pedestrian = null
	var best_d := RANGE
	for p: Pedestrian in game.pedestrians.people:
		if not is_instance_valid(p) or p.knocked > 0.0 or p.dead or p.chatting:
			continue
		var d := Vector2(p.global_position.x - at.x, p.global_position.z - at.z).length()
		if d < best_d:
			best = p
			best_d = d
	return best


func prompt() -> String:
	return "[E]  Talk" if nearest() != null and str(game._busy_with()) == "" else ""


## E: start a talk with whoever is next to you. True if there was someone.
func try_interact() -> bool:
	var person := nearest()
	if person == null:
		return false
	var busy: String = game._busy_with()
	if busy != "":
		game.hud.show_toast("Not now, you're %s!" % busy, 1.5)
		return true
	_talk(person)
	return true


func _talk(person: Pedestrian) -> void:
	_talking = true
	person.start_chat(game.player.global_position)
	var topics: Array = (_data.get("topics", []) as Array).duplicate()
	topics.shuffle()
	var names: Array = _data.get("names", ["Manong"])
	var name: String = names[person.get_instance_id() % names.size()]
	var dialog: DialogBox = game.hud.dialog_box
	var line: String = _pick(_data.get("greetings", ["Maayong adlaw!"]))
	while true:
		if topics.is_empty():
			await dialog.say(name, str(_data.get("no_more", "")))
			break
		var shown: Array = topics.slice(0, TOPICS_SHOWN)
		var options: Array = shown.map(func(t: Dictionary) -> String: return str(t["ask"]))
		options.append(END_TEXT)
		var pick: int = await dialog.choose(name, line, options)
		if pick < 0 or pick >= shown.size():
			await dialog.say(name, _pick(_data.get("farewells", ["Sige, ingat!"])))
			break
		var topic: Dictionary = shown[pick]
		topics.erase(topic)
		var lines: Array = _pick(topic["replies"])
		# all but the last line are said one by one; the last stays on screen above your options
		for i in lines.size() - 1:
			await dialog.say(name, _fill(str(lines[i]), name))
		line = _fill(str(lines[lines.size() - 1]), name)
	person.end_chat()
	_talking = false


func _pick(list: Array) -> Variant:
	return list[_rng.randi() % list.size()]


func _fill(text: String, name: String) -> String:
	return text.replace("{name}", name).replace("{player}", GameState.player_name)
