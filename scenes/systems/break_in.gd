class_name BreakIn
extends Node
## Keys & ownership. Every home belongs to the person living behind its front door, and every
## NPC vehicle to its driver (or, for a motorbike parked by a house, to that house's resident).
## Only the owner has the key: they walk in and out of their own door and ride their own bike.
##
## You can try to break in: stand at a home's door / next to a locked vehicle and HOLD E. A bar
## fills up (a few seconds). While you work:
##   - anyone who can see you (or the owner, if they're out) notices: they come at you (FIGHT)
##     or run off and call the police (WANTED stars, police chase);
##   - forcing the lock can make noise that people nearby hear.
## Nobody saw? The house: you search it for cash (if they're home, they may wake up...).
## A motorbike: unlocked, F to ride it off. A car: unlocked, E to search the glovebox.
## Beat an owner who then runs off, or scare a driver into running: their vehicle stays open.

var game: Node
var parked: Array[TrafficVehicle] = []
var target := {}           # {"kind": "house"/"bike"/"car", "pos", "door" or "vehicle"}
var _hold := 0.0
var _need := 1.0
var _tick := 0.0
var _witness_tick := 0.0
var _noise_tick := 0.0
var _busy := false          # in the middle of searching a house
var _robbed := {}           # door id -> day (one search per house per day)
var _taken := {}            # door id -> true: their bike was stolen (not parked there again)
var _parked_at := {}        # door id -> TrafficVehicle
var _rng := RandomNumberGenerator.new()
var _bar_layer: CanvasLayer
var _bar: ProgressBar
var _bar_label: Label


func setup(p_game: Node) -> void:
	game = p_game
	_rng.randomize()
	_bar_layer = CanvasLayer.new()
	_bar_layer.layer = 5
	add_child(_bar_layer)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	box.position.y -= 190.0
	box.custom_minimum_size = Vector2(320, 0)
	box.position.x -= 160.0
	_bar_layer.add_child(box)
	_bar_label = Label.new()
	_bar_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar_label.add_theme_font_size_override("font_size", 18)
	_bar_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_bar_label.add_theme_constant_override("outline_size", 6)
	box.add_child(_bar_label)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(320, 18)
	_bar.show_percentage = false
	_bar.max_value = 1.0
	box.add_child(_bar)
	_bar_layer.visible = false


func _physics_process(delta: float) -> void:
	if game == null or not GameState.story_done:
		return
	_tick -= delta
	if _tick <= 0.0:
		_tick = 1.0
		_update_parked()
	if _busy:
		return
	target = _find_target()
	var holding := Input.is_action_pressed("interact") and not target.is_empty() and _can_act() \
		and bool(target.get("locked", true))
	if not holding:
		if _hold > 0.0:
			_hold = 0.0
		_bar_layer.visible = false
		return
	if _hold == 0.0:
		_need = {"house": WorldRules.BREAK_IN_HOUSE_SECONDS, "bike": WorldRules.BREAK_IN_BIKE_SECONDS}.get(
			str(target["kind"]), WorldRules.BREAK_IN_CAR_SECONDS)
		_witness_tick = 0.3
		_noise_tick = 1.0
	_hold += delta
	_bar_layer.visible = true
	_bar.value = _hold / _need
	_bar_label.text = {"house": "Forcing the door...", "bike": "Hotwiring the motorbike..."}.get(str(target["kind"]),
		"Forcing the car door...")
	game.player.velocity = Vector3.ZERO
	_witness_tick -= delta
	if _witness_tick <= 0.0:
		_witness_tick = 0.5
		if _check_witnesses(false):
			_stop()
			return
	_noise_tick -= delta
	if _noise_tick <= 0.0:
		_noise_tick = 1.0
		if _rng.randf() < WorldRules.NOISE_CHANCE_PER_SEC and _check_witnesses(true):
			_stop()
			return
	if _hold >= _need:
		_stop()
		_success()


func _stop() -> void:
	_hold = 0.0
	_bar_layer.visible = false


func _can_act() -> bool:
	var p: Player = game.player
	return p.state == Player.State.ON_FOOT and p.input_enabled and not game.hud.is_menu_open() \
		and not game.combat.is_in_combat() and not game.interiors.inside


# --- What's next to you ---------------------------------------------------------------

## The thing you could break into (or use, when it's open) right where you stand.
func _find_target() -> Dictionary:
	var p: Player = game.player
	if p.state != Player.State.ON_FOOT:
		return {}
	var here := p.global_position
	# vehicles first: parked bikes, then stopped traffic
	var best: TrafficVehicle = null
	var best_d := WorldRules.BREAK_IN_RANGE
	var pool: Array = parked.duplicate()
	if game.traffic != null:
		pool.append_array(game.traffic.vehicles)
	for item: Variant in pool:
		if not is_instance_valid(item):
			continue
		var v := item as TrafficVehicle
		if v == null or not v.is_inside_tree():
			continue
		if not v.parked and not v.abandoned and not (v.stopped_for_rage and v.speed < 0.3):
			continue
		if v.kind not in ["motorbike", "car", "van", "multicab", "tricycle"]:
			continue
		var d := _box_distance(v, here)
		if d < best_d:
			best_d = d
			best = v
	if best != null:
		var kind := "bike" if best.kind == "motorbike" else "car"
		return {"kind": kind, "vehicle": best, "pos": best.global_position, "locked": best.locked}
	# a home's front door (not a shop or your own place)
	if game.world == null:
		return {}
	for d: Dictionary in game.world.doors_near(here, WorldRules.BREAK_IN_RANGE):
		var door_pos: Vector3 = d["pos"]
		if _near_place(door_pos):
			continue
		return {"kind": "house", "door": d, "pos": door_pos, "locked": _robbed.get(int(d["id"]), -1) != GameState.day}
	return {}


func _near_place(pos: Vector3) -> bool:
	for place: Dictionary in game.world.places:
		if Vector2(pos.x - place["door"].x, pos.z - place["door"].z).length() < 6.0:
			return true
	return false


static func _box_distance(v: TrafficVehicle, p: Vector3) -> float:
	var local := v.to_local(p)
	var dx := maxf(absf(local.x) - v.box.x * 0.5, 0.0)
	var dz := maxf(absf(local.z) - v.box.z * 0.5, 0.0)
	return Vector2(dx, dz).length()


## For the HUD prompt ("" = nothing here).
func prompt() -> String:
	if target.is_empty() or _busy:
		return ""
	match str(target["kind"]):
		"house":
			if _robbed.get(int(target["door"]["id"]), -1) == GameState.day:
				return "Locked.  (You already searched this house today)"
			return "[Hold E]  Break in  (Locked: not your house)"
		"bike":
			return "[Hold E]  Hotwire  (Locked: not your motorbike)" if target["locked"] else "[F]  Ride this motorbike  (Open)"
		"car":
			var v: TrafficVehicle = target["vehicle"]
			if not target["locked"]:
				return "[E]  Search the glovebox  (Open)" if not v.has_meta("searched") else "Open.  (Nothing left inside)"
			return "[Hold E]  Break in  (Locked: not your %s)" % v.kind
	return ""


## E pressed: true when this is ours to handle (the hold itself happens every frame).
func try_interact() -> bool:
	if target.is_empty() or _busy:
		return false
	if str(target["kind"]) == "car" and not bool(target["locked"]):
		_search_car(target["vehicle"])
		return true
	return bool(target.get("locked", false))


## F pressed next to an open motorbike: ride it. Returns true if handled.
func try_ride() -> bool:
	if target.is_empty() or str(target["kind"]) != "bike" or bool(target["locked"]):
		return false
	game.take_npc_bike(target["vehicle"])
	return true


# --- Witnesses ---------------------------------------------------------------------------

## Did anyone see (or, after a noise, hear) you? They confront you or call the police.
## Returns true if you were caught in the act.
func _check_witnesses(noise: bool) -> bool:
	var here: Vector3 = game.player.global_position
	var owner_id := _owner_of_target()
	var peds: Pedestrians = game.pedestrians
	# the owner nearby always notices their own house / bike being forced
	var owner_p: Pedestrian = peds.person(owner_id) if owner_id != 0 else null
	if owner_p != null and owner_p.knocked <= 0.0 and owner_p.global_position.distance_to(here) < 40.0:
		_caught_by(owner_p, true)
		return true
	# the driver right there (a stopped car with someone in it)
	if str(target["kind"]) != "house":
		var v: TrafficVehicle = target["vehicle"]
		if not v.parked and not v.abandoned:
			game.combat.start_road_rage(v, true)
			game.hud.show_toast("The driver saw you!", 2.5)
			return true
	# police or an enforcer close by: straight to wanted
	if game.police.sees(here, 45.0):
		game.police.add_wanted(2, "break_in")
		return true
	for p in peds.people:
		if not is_instance_valid(p) or p.entered or p.knocked > 0.0 or p.dead or p.chatting:
			continue
		var to := here - p.global_position
		var d := Vector2(to.x, to.z).length()
		if d > (WorldRules.NOISE_RANGE if noise else WorldRules.WITNESS_RANGE):
			continue
		if not noise:
			var facing := -p.global_transform.basis.z
			if d > WorldRules.WITNESS_NEAR and facing.dot(to.normalized()) < 0.1:
				continue   # looking the other way
			if not NpcMover.can_see(game.player, p.global_position, here):
				continue
		_caught_by(p, false)
		return true
	return false


func _owner_of_target() -> int:
	match str(target.get("kind", "")):
		"house":
			return int(target["door"]["id"])
		"bike", "car":
			return int((target["vehicle"] as TrafficVehicle).owner_id)
	return 0


## `p` saw you: fight, or run off and call the police.
func _caught_by(p: Pedestrian, is_owner: bool) -> void:
	var fight := _rng.randf() < (WorldRules.OWNER_FIGHT_CHANCE if is_owner else WorldRules.WITNESS_FIGHT_CHANCE)
	var vehicle: TrafficVehicle = target.get("vehicle", null)
	if fight:
		var f: Fighter = game.combat.confront(p, ["Kawatan! Ano ginahimo mo?!", "Hoy! Akon ina!", "Indi mo pagtandugon ina!"][
			_rng.randi() % 3] if is_owner else ["Hoy! Kawatan!", "Ano ginahimo mo dira?!"][_rng.randi() % 2])
		if is_owner and vehicle != null:
			f.home_vehicle = vehicle   # beaten and running off, they leave it open
		game.hud.show_toast("%s caught you in the act!" % ("The owner" if is_owner else "Someone"), 3.0)
	else:
		game.combat.scare(p, ["Pulis! May kawatan!", "Tabang! Kawatan!"][_rng.randi() % 2], false)
		game.police.add_wanted(1, "break_in")
		game.hud.show_toast("Someone saw you and called the police!", 3.0)


# --- Success -----------------------------------------------------------------------------

func _success() -> void:
	match str(target["kind"]):
		"house":
			_search_house(target["door"])
		"bike":
			var v: TrafficVehicle = target["vehicle"]
			v.locked = false
			game.hud.show_toast("Hotwired!  [F] to ride it off.\n(It's not yours: police who catch you will take it.)", 4.0)
		"car":
			var v: TrafficVehicle = target["vehicle"]
			v.locked = false
			game.hud.show_toast("The door is open.  [E] Search the glovebox.", 3.0)


func _search_house(door: Dictionary) -> void:
	var id := int(door["id"])
	if _robbed.get(id, -1) == GameState.day:
		return
	_busy = true
	_robbed[id] = GameState.day
	var res := Pedestrians.resident_for(door)
	var h := GameState.hour_of_day()
	var home := game.pedestrians.person(id) == null and not Pedestrians.is_out_time(str(res["job"]), h)
	await game.hud.fade_out(0.35)
	if home and _rng.randf() < WorldRules.OWNER_HOME_WAKES:
		await game.hud.fade_in(0.3)
		_owner_comes_out(door, res)
		_busy = false
		return
	var cash := _rng.randi_range(WorldRules.HOUSE_LOOT.x, WorldRules.HOUSE_LOOT.y)
	GameState.add_money(cash)
	var found := "₱%d" % cash
	if _rng.randf() < 0.4 and GameState.backpack.size() < GameState.BACKPACK_SIZE:
		var item: Dictionary = Economy.FOOD_ITEMS[_rng.randi() % Economy.FOOD_ITEMS.size()].duplicate(true)
		WorldRules.stamp(item, -_rng.randf_range(0.0, 40.0))   # not brand new
		GameState.backpack.append(item)
		found += " and %s" % str(item["name"])
	await get_tree().create_timer(0.8).timeout
	await game.hud.fade_in(0.35)
	game.hud.show_toast("You sneaked in and searched the house.\nFound %s." % found, 3.5)
	_busy = false


## They were home and heard you: they come out at the door, angry or screaming for help.
func _owner_comes_out(door: Dictionary, res: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(res["seed"])
	var model := CharacterModel.make(rng, rng.randf() < 0.5, "", 90.0, false)
	var f: Fighter = game.combat.spawn_person(model, door["pos"])
	if _rng.randf() < WorldRules.OWNER_FIGHT_CHANCE:
		f.brave = 0.9
		f.set_mood(Fighter.Mood.HOSTILE)
		f.say("Kawatan! Gwa ka diri sa balay ko!", 3.0)
		game.combat.focus = f
		game.hud.show_toast("Somebody was home!", 2.5)
	else:
		f.set_mood(Fighter.Mood.FLEEING)
		f.say("Tabang! Pulis! May kawatan!", 3.0)
		game.police.add_wanted(2, "break_in")
		game.hud.show_toast("Somebody was home, and screamed for the police!", 3.0)


func _search_car(v: TrafficVehicle) -> void:
	if v.has_meta("searched"):
		game.hud.show_toast("Nothing left inside.", 2.0)
		return
	v.set_meta("searched", true)
	if _rng.randf() < 0.3:
		game.hud.show_toast("Just receipts and an old umbrella. Nothing worth taking.", 2.5)
		return
	var cash := _rng.randi_range(WorldRules.CAR_LOOT.x, WorldRules.CAR_LOOT.y)
	GameState.add_money(cash)
	game.hud.show_toast("Found ₱%d in the glovebox." % cash, 2.5)


# --- Motorbikes parked by houses ------------------------------------------------------------

## Some homes have the resident's motorbike parked out front (locked; theirs).
func _update_parked() -> void:
	var center: Vector3 = game.traffic.player_pos()
	for i in range(parked.size() - 1, -1, -1):
		var v := parked[i]
		if not is_instance_valid(v):
			parked.remove_at(i)
			continue
		if v.global_position.distance_to(center) > 170.0:
			_parked_at.erase(int(v.get_meta("door_id", 0)))
			parked.remove_at(i)
			v.queue_free()
	if game.world == null:
		return
	for d: Dictionary in game.world.doors_near(center, 130.0):
		var id := int(d["id"])
		if _parked_at.has(id) or _taken.has(id) or posmod(id, 100) >= int(WorldRules.PARKED_BIKE_CHANCE * 100.0):
			continue
		if _near_place(d["pos"]):
			continue
		var front: Vector3 = d["front"]
		var along := Vector3(-front.z, 0, front.x)
		var at: Vector3 = d["wall"] + along * 1.7 + front * 0.65
		if NpcMover.spot_blocked(game, at, 0.5, NpcMover.MASK_SOLID):
			_parked_at[id] = null   # no room: no bike here
			continue
		var v := TrafficVehicle.new()
		game.add_child(v)
		var rng := RandomNumberGenerator.new()
		rng.seed = id
		v.setup_parked("motorbike", rng, at, atan2(-along.x, -along.z), id)
		v.set_meta("door_id", id)
		parked.append(v)
		_parked_at[id] = v


## The bike at this door was taken (by you): don't put it back.
func mark_taken(v: TrafficVehicle) -> void:
	if v.has_meta("door_id"):
		_taken[int(v.get_meta("door_id"))] = true
	parked.erase(v)
