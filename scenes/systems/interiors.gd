class_name Interiors
extends Node
## Doors you can walk through. Near the door of an enterable place you see "[E]  Enter":
## E fades to black and puts you in that place's room (an InteriorRoom, built the first time
## and kept far outside the city). E at the door inside ("[E]  Exit") brings you back out,
## standing in front of the door.
##
## Which places have a room: ROOMS below (place type -> room kind). Things to use inside a
## room send `action` ("sleep", "buy:<store name>", "motor_shop") for the game to handle.

signal action(name: String)
signal entered(place: Dictionary)
signal left(place: Dictionary)

const ROOMS := {
	"home": "house",
	"motor_shop": "motor_shop",
	"sari_sari": "sari_sari",
	"karinderya": "karinderya",
}

var inside := false
var place: Dictionary = {}          # the place you're inside (or {})
var room: InteriorRoom = null
var busy := false                   # fading in or out

var _world: Node
var _player: Player
var _cam: Node
var _hud: Node
var _rooms := {}                    # room kind -> InteriorRoom
var _base := Vector3.ZERO           # where the rooms are kept


func setup(world: Node, player: Player, cam: Node, hud: Node) -> void:
	_world = world
	_player = player
	_cam = cam
	_hud = hud
	var rect: Rect2 = world.get_map_rect()
	# up in the air too: out there the city's ground plane is at the same height as a room's floor,
	# and the two fight over the pixels (the grass flashing through the shop floor)
	_base = Vector3(rect.end.x + 900.0, 40.0, rect.get_center().y)


## The enterable place whose door you're standing at (or {}).
func door_near(pos: Vector3) -> Dictionary:
	if _world == null:
		return {}
	for p: Dictionary in _world.places:
		if not ROOMS.has(str(p["type"])):
			continue
		var door: Vector3 = p["door"]
		if Vector2(door.x - pos.x, door.z - pos.z).length() < Tuning.DOOR_RADIUS:
			return p
	return {}


## What the HUD should say: inside, the exit or the thing next to you; outside, "Enter".
func prompt() -> String:
	if busy:
		return ""
	if inside:
		var local := room.to_local(_player.global_position)
		if room.at_exit(local):
			return "[E]  Exit"
		var spot := room.spot_at(local)
		return str(spot["prompt"]) if not spot.is_empty() else ""
	var p := door_near(_player.global_position)
	if p.is_empty() or _player.state != Player.State.ON_FOOT:
		return ""
	return "[E]  Enter  (%s)" % p["name"]


## E: go in, come out, or use the thing next to you. True if it did something.
func try_interact() -> bool:
	if busy:
		return true
	if inside:
		var local := room.to_local(_player.global_position)
		if room.at_exit(local):
			leave()
			return true
		var spot := room.spot_at(local)
		if not spot.is_empty():
			action.emit(str(spot["action"]))
		return true   # inside, E never does anything out in the city
	if _player.state != Player.State.ON_FOOT:
		return false
	var p := door_near(_player.global_position)
	if p.is_empty():
		return false
	enter(p)
	return true


func enter(p: Dictionary) -> void:
	if busy or inside:
		return
	busy = true
	await _hud.fade_out(Tuning.DOOR_FADE)
	room = _room(ROOMS[str(p["type"])])
	room.visible = true
	place = p
	inside = true
	_player.teleport(room.to_global(room.spawn))
	_player.face_yaw(room.rotation.y)
	_cam.set_target(_player, false)
	_cam.snap_to(room.rotation.y)
	entered.emit(p)
	await get_tree().create_timer(0.15).timeout
	await _hud.fade_in(Tuning.DOOR_FADE)
	busy = false


func leave() -> void:
	if busy or not inside:
		return
	busy = true
	await _hud.fade_out(Tuning.DOOR_FADE)
	var p := place
	var door: Vector3 = p["door"]
	var front: Vector3 = p["front"]
	room.visible = false
	inside = false
	place = {}
	var out_yaw := atan2(-front.x, -front.z)   # facing away from the door, toward the street
	_player.teleport(door + front * 0.6 + Vector3(0, 0.2, 0))
	_player.face_yaw(out_yaw)
	_world.update_streaming(door, true)
	_cam.set_target(_player, false)
	_cam.snap_to(out_yaw)
	room = null
	left.emit(p)
	await get_tree().create_timer(0.15).timeout
	await _hud.fade_in(Tuning.DOOR_FADE)
	busy = false


## Throw you out without a fade (e.g. a new day starts while you're inside).
func leave_now() -> void:
	if not inside:
		return
	room.visible = false
	inside = false
	var p := place
	place = {}
	room = null
	left.emit(p)


func _room(kind: String) -> InteriorRoom:
	if not _rooms.has(kind):
		var r := InteriorRoom.make(kind)
		r.position = _base + Vector3(0, 0, _rooms.size() * 60.0)
		add_child(r)
		_rooms[kind] = r
	return _rooms[kind]
