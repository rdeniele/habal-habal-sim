extends Node3D
## Posed check of the character-sheet people inside the game's rig:
##   godot --path . res://tests/sheet_look.tscn   -> user://screenshots/sheet_*.png
## Rows: standing, walking, sitting (passenger), riding with a helmet.

const NAMES := ["rider_male", "rider_female", "nanay", "vendor_m", "vendor_f", "enforcer_m", "enforcer_f",
	"customer_m", "customer_f", "pedestrian_m", "pedestrian_f", "fellow_rider_m", "fellow_rider_f",
	"billionaire"]

var cam: Camera3D


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("#d8cfc6")
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color("#d0d4da")
	env.environment.ambient_light_energy = 0.7
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 28, 0)
	sun.light_energy = 0.9
	add_child(sun)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child(cam)
	_run()


func _run() -> void:
	for pose: String in ["stand", "walk", "sit", "helmet"]:
		var models: Array[CharacterModel] = []
		for i in NAMES.size():
			var n: String = NAMES[i]
			var path: String = "res://assets/characters/%s%s.glb" % ["" if n.begins_with("rider_") else "npc/", n]
			var m := CharacterModel.new()
			add_child(m)
			m.build_look({"body": "male" if n.ends_with("_m") or n in ["rider_male", "billionaire"] else "female", "height": 1.0,
				"helmet": Color(0, 0, 0, 0), "model": path})
			assert(m.has_skin())
			@warning_ignore("integer_division")
			m.position = Vector3(-3.5 + (i % 7) * 1.17, 0.0 if i < 7 else -2.15, 0)
			m.rotation.y = PI * (0.88 if pose == "stand" else 0.62)
			match pose:
				"walk":
					m.walk(1.1, 0.5)
				"sit":
					m.pose_sit(0.7)
				"helmet":
					m.set_helmet(true)
					m.pose_sit()
			if pose != "stand":
				m.set_process(false)
				m._sync_skin()
			models.append(m)
		cam.size = 4.5
		cam.position = Vector3(0, -0.15, 8)
		for f in 8:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("user://screenshots/sheet_%s.png" % pose)
		print("saved sheet_", pose)
		for m in models:
			m.queue_free()
		await get_tree().process_frame
	get_tree().quit()
