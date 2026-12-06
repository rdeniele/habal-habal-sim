class_name ItemArt
extends RefCounted
## Small low-poly models of the things you carry and buy. ModelThumb turns them (and
## furniture and motorcycles) into the pictures shown in the inventory and the shops.


static func build(key: String) -> Node3D:
	var parts := key.split(":")
	match parts[0]:
		"furniture":
			return HomeLot.make_furniture(parts[1])
		"motor":
			return _motor(parts[1], Color(parts[2]))
	var n := Node3D.new()
	match key:
		"water":
			_cyl(n, 0.17, 0.62, "#9fd6f5", Vector3(0, 0.31, 0))
			_cyl(n, 0.175, 0.2, "#1f6fd0", Vector3(0, 0.3, 0))
			_cyl(n, 0.09, 0.1, "#9fd6f5", Vector3(0, 0.67, 0))
			_cyl(n, 0.1, 0.09, "#1f6fd0", Vector3(0, 0.76, 0))
		"softdrinks":
			_cyl(n, 0.2, 0.55, "#d63a32", Vector3(0, 0.275, 0))
			_cyl(n, 0.205, 0.14, "#f4f4f4", Vector3(0, 0.3, 0))
			_cyl(n, 0.17, 0.05, "#c9ccd2", Vector3(0, 0.575, 0))
			_box(n, Vector3(0.1, 0.02, 0.06), "#8d9199", Vector3(0.02, 0.61, 0.02))
		"coffee":
			_box(n, Vector3(0.42, 0.62, 0.1), "#7a4a24", Vector3(0, 0.31, 0))
			_box(n, Vector3(0.43, 0.08, 0.11), "#d9b26a", Vector3(0, 0.6, 0))
			_box(n, Vector3(0.43, 0.2, 0.11), "#f0dfbc", Vector3(0, 0.24, 0))
			_cyl(n, 0.07, 0.02, "#4a2a12", Vector3(0, 0.24, 0.062)).rotation.x = PI * 0.5
		"pandesal":
			for at: Vector3 in [Vector3(-0.24, 0.13, 0), Vector3(0.24, 0.13, 0.02), Vector3(0, 0.34, -0.04)]:
				var bun := _ball(n, 0.19, "#d9a050", at)
				bun.scale = Vector3(1.25, 0.75, 0.9)
				_box(n, Vector3(0.24, 0.03, 0.05), "#f2cd86", at + Vector3(0, 0.14, 0))
		"piaya":
			for i in 3:
				_cyl(n, 0.34 - i * 0.015, 0.09, "#d99a45" if i % 2 == 0 else "#c9873a", Vector3(i * 0.04 - 0.04, 0.05 + i * 0.1, 0))
			_cyl(n, 0.17, 0.02, "#8a4f1e", Vector3(0.04, 0.3, 0))
		"rice_meal":
			_cyl(n, 0.46, 0.08, "#e9edf0", Vector3(0, 0.04, 0))
			var rice := _ball(n, 0.2, "#fbfaf2", Vector3(-0.17, 0.12, 0))
			rice.scale.y = 0.8
			for at: Vector3 in [Vector3(0.14, 0.14, -0.08), Vector3(0.24, 0.14, 0.12), Vector3(0.05, 0.13, 0.15)]:
				_box(n, Vector3(0.18, 0.13, 0.15), "#8a4a22", at).rotation.y = at.x * 3.0
			_ball(n, 0.06, "#4f9d4a", Vector3(0.28, 0.14, -0.14))
		"phone":
			_box(n, Vector3(0.38, 0.72, 0.07), "#23252b", Vector3(0, 0.36, 0))
			_box(n, Vector3(0.32, 0.62, 0.02), "#48c3d8", Vector3(0, 0.36, 0.04))
			_box(n, Vector3(0.24, 0.08, 0.02), "#f2f7fa", Vector3(0, 0.55, 0.05))
		"wallet":
			_box(n, Vector3(0.68, 0.46, 0.14), "#6e4022", Vector3(0, 0.23, 0))
			_box(n, Vector3(0.68, 0.13, 0.16), "#86522d", Vector3(0, 0.39, 0))
			_box(n, Vector3(0.2, 0.15, 0.06), "#d8a93c", Vector3(0.24, 0.24, 0.08))
			_box(n, Vector3(0.5, 0.08, 0.04), "#6fbf73", Vector3(-0.04, 0.49, 0))
		"key":
			var ring := _cyl(n, 0.2, 0.07, "#d8b13c", Vector3(-0.22, 0.3, 0))
			ring.rotation.x = PI * 0.5
			_cyl(n, 0.07, 0.08, "#3a2f14", Vector3(-0.22, 0.3, 0)).rotation.x = PI * 0.5
			_box(n, Vector3(0.52, 0.09, 0.07), "#d8b13c", Vector3(0.18, 0.3, 0))
			_box(n, Vector3(0.08, 0.14, 0.07), "#d8b13c", Vector3(0.28, 0.21, 0))
			_box(n, Vector3(0.08, 0.11, 0.07), "#d8b13c", Vector3(0.42, 0.22, 0))
			n.rotation.z = 0.5
		_:
			_box(n, Vector3(0.6, 0.5, 0.6), "#b58a55", Vector3(0, 0.25, 0))
	return n


static func _motor(id: String, paint: Color) -> Node3D:
	var path := Motorcycle._path_for(Motors.get_motor(id))
	var model := (load(path) as PackedScene).instantiate() as Node3D
	var mat := StandardMaterial3D.new()
	mat.albedo_color = paint
	mat.roughness = 0.4
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			if m != null and m.resource_name == "Paint":
				mi.set_surface_override_material(i, mat)
	return model


static func _box(parent: Node, size: Vector3, color: String, at: Vector3) -> MeshInstance3D:
	return LowPoly.box(parent, size, Color(color), at)


static func _cyl(parent: Node, radius: float, height: float, color: String, at: Vector3) -> MeshInstance3D:
	return LowPoly.cylinder(parent, radius, height, Color(color), at, 9)


## A faceted ball (few sides, flat shaded by the low polygon count).
static func _ball(parent: Node, radius: float, color: String, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 8
	mesh.rings = 4
	mi.mesh = mesh
	mi.material_override = LowPoly.mat(Color(color))
	mi.position = at
	parent.add_child(mi)
	return mi
