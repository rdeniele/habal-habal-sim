extends Node
## The low-poly motorcycles (tools/blender/make_bikes_lowpoly.py): every bike in the list loads
## its own model with all the parts the game moves, paint works, the showroom and traffic use them.

var game: Node3D
var _fails := 0


func _ready() -> void:
	GameState.reset_new_game()
	GameState.debug_skip_story()
	GameState.time_hours = 10.0
	game = (load("res://scenes/main/game.tscn") as PackedScene).instantiate()
	add_child(game)
	game.death_chance = 0.0
	await _wait(3.0)
	var motor: Motorcycle = game.motor

	# --- each bike in the list: its model and the parts the game needs ---
	var models_seen := {}
	for m: Dictionary in Motors.LIST:
		var id := str(m["id"])
		motor.setup(id, 1)
		await get_tree().process_frame
		var want := "res://assets/vehicles/%s.glb" % str(m["model"])
		models_seen[str(m["model"])] = true
		var model: Node3D = motor.get("_model")
		var ok_parts: bool = motor.get("_fork") != null and motor.get("_front_wheel") != null and motor.get("_rear_wheel") != null \
			and model.find_child("HeadlightMount", true, false) != null \
			and model.find_child("MirrorL", true, false) != null and model.find_child("MirrorR", true, false) != null
		var grips: Array = motor.get("_grips")
		var paint: ShaderMaterial = motor.get("_paint")
		var color_ok: bool = paint.get_shader_parameter("paint") == Color(str((m["colors"] as Array)[1]))
		_check(motor.get("_model_path") == want and ok_parts and grips.size() == 2 and color_ok,
			"%s: %s model, parts, grips, paint" % [id, m["model"]])
	_check(models_seen.size() == 5, "5 different bike shapes in the list (%s)" % ", ".join(models_seen.keys()))

	# the baked light on paint faces: light, normal and shadow steps, and real colors on the rest
	var scene := (load("res://assets/vehicles/scooter.glb") as PackedScene).instantiate()
	var steps := {}
	var body_colors := 0
	for node in scene.find_children("*", "MeshInstance3D", true, false):
		var mesh := (node as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			var mat_name := mesh.surface_get_material(s).resource_name
			var cols: PackedColorArray = mesh.surface_get_arrays(s)[Mesh.ARRAY_COLOR]
			if mat_name == "Paint":
				for c in cols:
					steps[snappedf(c.r, 0.05)] = true
			elif mat_name == "Body":
				body_colors += cols.size()
	scene.free()
	print("    paint light steps: ", steps.keys())
	_check(steps.size() == 3 and steps.has(0.0) and steps.has(1.0), "paint has light / normal / shadow steps")
	_check(body_colors > 0, "body parts carry their baked colors")

	# paint upgrade still recolors
	motor.setup("lakbay_pitik")
	motor.set_paint(Color("#00ff00"))
	_check((motor.get("_paint") as ShaderMaterial).get_shader_parameter("paint") == Color("#00ff00"), "set_paint changes the paint color")

	# --- ride the bike: it still drives ---
	motor.setup("sikad_kidlat")
	game.traffic.can_hit_player = false
	game.call("_mount")
	await _wait(0.5)
	_check(motor.is_ridden, "get on the underbone")
	var start := motor.global_position
	Input.action_press("accelerate")
	await _wait(2.0)
	Input.action_release("accelerate")
	_check(motor.global_position.distance_to(start) > 3.0, "it drives (%.1f m)" % motor.global_position.distance_to(start))
	game.call("_dismount")
	await _wait(0.5)

	# --- shop pictures and the showroom ---
	var art := ItemArt.build("motor:bughaw_alon:#1d3557")
	var shaded := 0
	for node in art.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for s in mi.mesh.get_surface_count():
			if mi.get_surface_override_material(s) is ShaderMaterial:
				shaded += 1
	art.free()
	_check(shaded >= 4, "shop picture uses the low-poly materials (%d surfaces)" % shaded)
	var rooms: Interiors = game.interiors
	rooms.enter(game.world.get_place("motor_shop"))
	await _wait(1.2)
	_check(rooms.inside and rooms.room != null, "showroom builds with the new bikes")
	rooms.leave_now()
	await _wait(0.5)

	# --- traffic motorbikes ---
	var rng := RandomNumberGenerator.new()
	var good := 0
	for i in 8:
		rng.seed = 100 + i
		var built: Dictionary = VehicleModels._build_cached("motorbike", rng)
		var mesh: Mesh = built["mesh"]
		var bare: Mesh = built.get("bare_mesh")
		if mesh != null and bare != null and mesh.get_surface_count() > bare.get_surface_count() and not built["rider_look"].is_empty():
			good += 1
	_check(good == 8, "traffic motorbikes: bike + rider, and a bare bike (%d/8)" % good)

	print("ALL PASSED" if _fails == 0 else "%d FAILED" % _fails)
	get_tree().quit()


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_fails += 1
