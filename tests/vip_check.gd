extends Node
## Windowless check of the billionaire's VIP booking:
##   godot --headless --path . res://tests/vip_check.tscn

var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	GameState.debug_skip_story()
	var game := (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	await get_tree().create_timer(2.0).timeout
	var booking: BookingSystem = game.booking
	_check(not booking.office.is_empty() and game.world.get_node_or_null("AcqronOffice") != null,
		"the Acqron office stands (%s)" % str(booking.office.get("label", "")))
	booking.rich_chance = 1.0
	booking.vip_chance = 1.0
	booking.go_online_now()
	booking._make_request()
	var req: Dictionary = booking._request
	_check(str(req.get("job", {}).get("id", "")) == "vip" and str(req["name"]).contains("Billionaire"), "he books a VIP drive")
	_check(req["dropoff"]["label"] == booking.office["label"] and float(req["trip_m"]) >= BookingSystem.VIP_MIN_TRIP,
		"drop-off is the office, a long drive (%d m, fare P%d)" % [int(req["trip_m"]), int(req["fare"])])
	booking._comfort = 100.0
	_check(booking._job_bonus(int(req["fare"]), 5) == Economy.VIP_BONUS + Economy.VIP_SMOOTH_BONUS, "smooth 5 stars pays the full bonus")
	_check(booking._job_bonus(int(req["fare"]), 3) == 0, "a bad ride pays no bonus")
	print("vip check done, %d problem(s)" % _fails)
	get_tree().quit(_fails)


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
