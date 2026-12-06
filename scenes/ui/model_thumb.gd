class_name ModelThumb
extends TextureRect
## A picture of a small 3D model (see ItemArt), drawn once in its own little scene.

var key := ""
var _view: SubViewport


static func make(art_key: String, size: Vector2) -> ModelThumb:
	var thumb := ModelThumb.new()
	thumb.key = art_key
	thumb.custom_minimum_size = size
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return thumb


func _ready() -> void:
	_view = SubViewport.new()
	_view.own_world_3d = true
	_view.transparent_bg = true
	_view.msaa_3d = Viewport.MSAA_4X
	var side := maxf(custom_minimum_size.x, custom_minimum_size.y)
	var aspect := custom_minimum_size.x / maxf(1.0, custom_minimum_size.y)
	_view.size = Vector2i(Vector2(side, side / aspect) * 2.0)
	_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_view)

	# warm light from one side, deep teal in the shadows (the game's art style)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#6f9aa6")
	env.ambient_light_energy = 0.7
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_view.add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-40.0), deg_to_rad(35.0), 0)
	sun.light_color = Color("#fff0d8")
	sun.light_energy = 1.15
	_view.add_child(sun)

	var model := ItemArt.build(key)
	_view.add_child(model)
	var bounds := _bounds(model)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	# motors are shown from the side, everything else from a little above and to the right
	var from := Vector3(1.0, 0.25, -0.35) if key.begins_with("motor:") else Vector3(0.45, 0.45, 1.0)
	var middle := bounds.get_center()
	cam.position = middle + from.normalized() * 20.0
	cam.size = maxf(0.1, bounds.size.length() * (0.55 if aspect > 1.2 else 0.92))
	_view.add_child(cam)
	cam.look_at(middle)
	texture = _view.get_texture()


func _bounds(model: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var at := mi.transform
		var parent: Node = mi.get_parent()
		while parent is Node3D:
			at = (parent as Node3D).transform * at
			parent = parent.get_parent()
		var box := at * mi.get_aabb()
		out = box if first else out.merge(box)
		first = false
	return out
