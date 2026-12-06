class_name CityDay
extends Node3D
## What is happening in Bacolod today: rain, flood, roadworks, heavy traffic or MassKara.
## The condition comes from the day number alone, so tomorrow's forecast is always right.
## It slows roads (you and NPC traffic), changes grip, fares and passenger comfort,
## makes the GPS go around bad areas, and sends the phone notifications.

const PATH := "res://data/dialog/city_days.json"
const ZONE_COLORS := {"flood": Color(0.25, 0.55, 0.95, 0.45), "roadworks": Color(1.0, 0.55, 0.1, 0.5),
	"traffic": Color(0.95, 0.2, 0.2, 0.3), "festival": Color(0.85, 0.3, 0.9, 0.35)}
const PEEK_SECONDS := 10.0       # how long the phone stays up for news

var game: Node3D
var kind := "normal"
var zones: Array[Dictionary] = []   # {"pos": Vector3, "radius": float}
var forced := ""                    # tests / debugging: use this condition instead
var notice := ""                    # text of the last phone notification

var _text: Dictionary = {}
var _day := -1
var _decor: Node3D
var _rain: CPUParticles3D
var _rain_sound: AudioStreamPlayer
var _unread := ""                   # news waiting for the phone to be free
var _peek_time := 0.0               # > 0 while the phone popped up by itself for news
var _morning_wait := 0.0
var _warned_day := -1


## Which condition a day has. Day 1 is always calm (you're still learning).
static func kind_for(day: int) -> String:
	if Economy.CITY_DAY_FORCE != "":
		return Economy.CITY_DAY_FORCE
	if day <= 1:
		return "normal"
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("city day %d" % day)
	var total := 0
	for w: int in Economy.CITY_DAY_WEIGHTS.values():
		total += w
	var roll := rng.randi() % total
	for k: String in Economy.CITY_DAY_WEIGHTS:
		roll -= int(Economy.CITY_DAY_WEIGHTS[k])
		if roll < 0:
			return k
	return "normal"


func setup(p_game: Node3D) -> void:
	game = p_game
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if parsed is Dictionary:
		_text = parsed
	_decor = Node3D.new()
	add_child(_decor)
	_build_rain()
	game.hud.phone.news_pressed.connect(show_news)
	apply()


func title(k: String) -> String:
	return str(_text.get(k, {}).get("title", k))


func _alert(k: String) -> String:
	return str(_text.get(k, {}).get("alert", ""))


func report() -> String:
	var next := forced if forced != "" else kind_for(GameState.day + 1)
	return "SUBONG: %s\n%s\n\nBUWAS: %s\n%s" % [title(kind), _alert(kind), title(next), _alert(next)]


## Phone button "BALITA".
func show_news() -> void:
	_show_on_phone(report())


func _show_on_phone(text: String) -> void:
	game.hud.phone.show_app("Balita", Color("#3a78d8"), "Balita sa Bacolod", text)


func _phone_busy() -> bool:
	return game.booking.stage == BookingSystem.Stage.REQUEST or game.booking.is_busy()


## Set up today's condition: zones, decorations, GPS weights, traffic and fares.
func apply() -> void:
	_day = GameState.day
	kind = forced if forced != "" else kind_for(_day)
	zones = _make_zones()
	var graph: RoadGraph = game.world.road_graph
	graph.clear_penalties()
	for z in zones:
		graph.add_penalty(z["pos"], z["radius"], float(Economy.ZONE_GPS_PENALTY[kind]))
	for c in _decor.get_children():
		c.queue_free()
	for z in zones:
		_decorate(z)
	var wet := kind in ["rain", "flood"]
	_rain.emitting = wet
	_rain.visible = wet
	if wet:
		_rain_sound.play()
	else:
		_rain_sound.stop()
	game.day_cycle.overcast = 1.0 if wet else 0.0
	game.booking.fare_multiplier = float(Economy.CITY_DAY_FARE.get(kind, 1.0))
	game.booking.wait_multiplier = float(Economy.CITY_DAY_BOOKING_WAIT.get(kind, 1.0))
	game.booking.raining = wet
	game.booking.ride_lines = _text.get(kind, {}).get("ride", [])
	game.hud.set_map_zones(zones, ZONE_COLORS.get(kind, Color.TRANSPARENT))
	_morning_wait = 6.0   # let the morning messages show first


func _make_zones() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not Economy.ZONE_SIZE.has(kind):
		return out
	var radius: float = Economy.ZONE_SIZE[kind][1]
	if kind == "festival":
		out.append({"pos": Vector3.ZERO, "radius": radius})   # the Public Plaza is at (0, 0)
		return out
	var graph: RoadGraph = game.world.road_graph
	var home: Vector3 = game.world.get_place("home")["door"]
	var ids := graph.point_ids_near(home, 900.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("zones %d" % _day)
	for attempt in 200:
		if out.size() >= int(Economy.ZONE_SIZE[kind][0]) or ids.is_empty():
			break
		var id: int = ids[rng.randi() % ids.size()]
		var p := graph.get_point(id)
		if p.distance_to(Vector3(home.x, 0, home.z)) < radius + 60.0:
			continue
		if attempt < 100 and not graph.is_major_point(id):
			continue   # prefer main roads, so it matters for your routes
		if out.any(func(z: Dictionary) -> bool: return p.distance_to(z["pos"]) < radius * 2.0 + 60.0):
			continue
		out.append({"pos": p, "radius": radius})
	return out


func in_zone(pos: Vector3) -> bool:
	for z in zones:
		var c: Vector3 = z["pos"]
		if Vector2(pos.x - c.x, pos.z - c.z).length() < float(z["radius"]):
			return true
	return false


func _physics_process(delta: float) -> void:
	if game == null:
		return
	if GameState.day != _day:
		apply()
	var motor: Motorcycle = game.motor
	var here := motor.global_position
	var outside: bool = TrainingGround.contains(here) or game.is_indoors()
	var wet := kind in ["rain", "flood"] and not outside
	var inside := in_zone(here) and not outside

	motor.grip = Economy.WET_GRIP if wet else 1.0
	# you change into your raincoat (on foot and on the motor)
	motor.set_raincoat(wet)
	game.player.get_model().set_raincoat(wet)
	var cap := INF
	if inside and Economy.ZONE_SPEED_CAP_KMH.has(kind):
		cap = float(Economy.ZONE_SPEED_CAP_KMH[kind]) / 3.6
	motor.speed_cap = cap

	# passengers feel it: too fast on wet roads, or ploughing through a bad area
	var kmh := motor.get_speed_kmh()
	var rough := 0.0
	if wet and kmh > Economy.WET_SAFE_KMH:
		rough = Economy.ROUGH_COMFORT_PER_SECOND
	if inside and kind in ["flood", "roadworks"] and kmh > Economy.ZONE_SAFE_KMH:
		rough = Economy.ROUGH_COMFORT_PER_SECOND
	game.booking.rough_ride = rough

	var traffic: Traffic = game.traffic
	var jam := kind in ["traffic", "festival"]
	traffic.speed_scale = Economy.WET_TRAFFIC_SPEED if wet else 1.0
	traffic.count_scale = (1.6 if inside else 1.15) if jam else 1.0
	traffic.slow_zones = zones if jam or kind in ["flood", "roadworks"] else ([] as Array[Dictionary])


func _process(delta: float) -> void:
	if game == null:
		return
	if _rain.emitting:
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			_rain.global_position = cam.global_position + Vector3(0, 8, 0)
		_rain.visible = not game.is_indoors()
	_update_peek(delta)
	if not GameState.story_done or game._ending_day:
		return
	if _morning_wait > 0.0:
		_morning_wait -= delta
		if _morning_wait <= 0.0:
			_notify(report())
	elif _warned_day != _day and GameState.time_hours >= Economy.FORECAST_HOUR:
		_warned_day = _day
		var next := forced if forced != "" else kind_for(_day + 1)
		_notify("BUWAS: %s\n%s" % [title(next), _alert(next)])


## News arrives on the phone itself (no separate pop-up).
func _notify(text: String) -> void:
	notice = text
	_unread = text


## Write waiting news on the phone as soon as it's free, and let it peek for a moment.
func _update_peek(delta: float) -> void:
	var phone: Phone = game.hud.phone
	if _unread != "" and not _phone_busy() and not game._ending_day:
		_show_on_phone(_unread)
		_unread = ""
		game.booking._play(Sfx.ping())
		if not phone.is_open:
			phone.open(false)
			_peek_time = PEEK_SECONDS
	if _peek_time > 0.0:
		_peek_time -= delta
		if phone.has_mouse:
			_peek_time = 0.0   # you took the phone: it stays open
		elif _peek_time <= 0.0 and game.booking.stage != BookingSystem.Stage.REQUEST:
			phone.close()


# --- Building things ---------------------------------------------------------

func _build_rain() -> void:
	_rain = CPUParticles3D.new()
	var drop := BoxMesh.new()
	drop.size = Vector3(0.012, 0.45, 0.012)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.75, 0.82, 0.92, 0.45)
	drop.material = mat
	_rain.mesh = drop
	_rain.amount = 500 if Settings.graphics == "low" else 1300
	_rain.lifetime = 0.7
	_rain.preprocess = 0.7
	_rain.local_coords = false
	_rain.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_rain.emission_box_extents = Vector3(16, 1, 16)
	_rain.direction = Vector3.DOWN
	_rain.spread = 2.0
	_rain.initial_velocity_min = 17.0
	_rain.initial_velocity_max = 20.0
	_rain.gravity = Vector3.ZERO
	_rain.emitting = false
	add_child(_rain)
	# soft hiss made in code (no sound files)
	var rng := RandomNumberGenerator.new()
	var data := PackedByteArray()
	data.resize(44100)
	var low := 0.0
	for i in 22050:
		low = lerpf(low, rng.randf_range(-1.0, 1.0), 0.45)
		data.encode_s16(i * 2, int(low * 9000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = 22050
	wav.data = data
	_rain_sound = AudioStreamPlayer.new()
	_rain_sound.bus = "SFX"
	_rain_sound.stream = wav
	_rain_sound.volume_db = -14.0
	add_child(_rain_sound)


## Low-poly props along the roads inside a zone (visual only, nothing to bump into).
func _decorate(zone: Dictionary) -> void:
	if kind == "traffic":
		return   # the extra vehicles are the jam
	var graph: RoadGraph = game.world.road_graph
	var center: Vector3 = zone["pos"]
	var radius: float = zone["radius"]
	var water := StandardMaterial3D.new()
	water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water.albedo_color = Color(0.36, 0.42, 0.38, 0.72)
	water.roughness = 0.08
	var flags := ["#e63946", "#ffd166", "#06d6a0", "#3a86ff", "#c77dff"]
	for idx in graph.segments_near(center, radius):
		var seg: Dictionary = graph.segments[idx]
		var ends := graph.segment_ends(seg)
		var a := Geometry3D.get_closest_point_to_segment(center, ends[0], ends[1])
		if a.distance_to(center) >= radius:
			continue
		var dir := (ends[1] - ends[0]).normalized()
		var width: float = seg["width"]
		var side := Vector3(-dir.z, 0, dir.x)
		var yaw := atan2(-dir.x, -dir.z)
		var length := ends[0].distance_to(ends[1])
		var step := 4.0 if kind == "flood" else (7.0 if kind == "roadworks" else 14.0)
		var d := 0.0
		while d < length:
			var piece := minf(step, length - d)
			var p := ends[0] + dir * (d + piece * 0.5)
			d += step
			if p.distance_to(center) > radius:
				continue
			var prop := Node3D.new()
			_decor.add_child(prop)
			prop.position = p
			prop.rotation.y = yaw
			match kind:
				"flood":
					var sheet := LowPoly.box(prop, Vector3(width, 0.02, piece), Color.WHITE, Vector3(0, 0.09, 0))
					sheet.material_override = water
				"roadworks":
					var edge := width * 0.5 - 0.4
					LowPoly.box(prop, Vector3(0.9, 0.03, 2.4), Color("#7a5c3e"), Vector3(edge - 0.4, 0.05, 0))
					LowPoly.box(prop, Vector3(0.34, 0.06, 0.34), Color("#222222"), Vector3(edge - 1.0, 0.04, 2.0))
					LowPoly.box(prop, Vector3(0.2, 0.55, 0.2), Color("#ff7a1a"), Vector3(edge - 1.0, 0.33, 2.0))
					LowPoly.box(prop, Vector3(0.14, 0.4, 1.8), Color("#ffd23f"), Vector3(edge, 0.7, -1.0))
				"festival":
					LowPoly.box(prop, Vector3(width + 1.0, 0.04, 0.04), Color("#f4f1de"), Vector3(0, 5.2, 0))
					var n := int(width / 0.7)
					for i in n:
						LowPoly.box(prop, Vector3(0.34, 0.42, 0.03), Color(flags[i % flags.size()]),
							Vector3((i - n * 0.5 + 0.5) * 0.7, 4.95, 0))
	if kind == "festival":
		var sign := LowPoly.label(_decor, "MASSKARA FESTIVAL", center + Vector3(0, 7.5, 0), 1.4)
		sign.modulate = Color("#ffd166")
