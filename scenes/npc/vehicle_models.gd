class_name VehicleModels
extends RefCounted
## Traffic vehicle models (original, no real brands), made in Blender by
## tools/blender/make_traffic.py -> assets/vehicles/traffic.glb. All face -Z, origin on the ground.
## Each kind/variant gets its own paint colors (and a rider on two-wheelers).

const CAR_COLORS := ["#e63946", "#f1faee", "#1d3557", "#adb5bd", "#2a9d8f", "#222222", "#ffb703", "#6d6875"]
const JEEP_COLORS := ["#e63946", "#3a86ff", "#ffbe0b", "#8338ec", "#2a9d8f", "#fb5607"]
const MODEL_PATH := "res://assets/vehicles/traffic.glb"
const CAR_MODELS := ["car_sedan", "car_hatch", "car_pickup"]
## Traffic motorbikes use the same low-poly models as the player's bikes (assets/vehicles/<name>.glb).
const TRAFFIC_BIKES := ["scooter", "scooter", "sport", "underbone", "underbone", "classic", "maxi"]
## model -> [collision box size, top speed m/s, kind]
const SPECS := {
	"car_sedan": [Vector3(1.9, 1.5, 4.5), 13.0, "car"],
	"car_hatch": [Vector3(1.85, 1.5, 4.0), 13.0, "car"],
	"car_pickup": [Vector3(2.0, 1.75, 5.0), 12.5, "car"],
	"jeepney": [Vector3(2.1, 2.2, 6.3), 10.0, "jeepney"],
	"tricycle": [Vector3(2.0, 2.0, 2.4), 8.5, "tricycle"],
	"motorbike": [Vector3(0.7, 1.6, 1.9), 12.0, "motorbike"],
	"van": [Vector3(1.9, 2.1, 4.7), 12.0, "van"],
	"multicab": [Vector3(1.6, 2.0, 3.4), 11.0, "multicab"],
	"truck": [Vector3(2.3, 2.9, 6.4), 9.5, "truck"],
	"bus": [Vector3(2.45, 3.0, 8.6), 9.5, "bus"],
}
## How often each kind shows up (adds up to 1).
const MIX := {"car": 0.28, "jeepney": 0.15, "tricycle": 0.18, "motorbike": 0.2, "van": 0.07, "multicab": 0.06,
	"truck": 0.03, "bus": 0.03}


const VARIANTS := 8   # different color/rider versions per vehicle kind
static var _cache: Dictionary = {}   # "kind_variant" -> {"mesh", "size", "speed", "kind"}
static var _glow: Dictionary = {}    # shared glowing light materials
static var _passengers: Dictionary = {}   # shared seated meshes, independent of jeepney paint


## A random traffic vehicle. Performance: each kind/variant is built and merged into ONE mesh
## only once, then reused (new vehicles appear instantly).
static func random_vehicle(rng: RandomNumberGenerator) -> Dictionary:
	var r := rng.randf()
	var kind := "car"
	for k: String in MIX:
		r -= float(MIX[k])
		if r <= 0.0:
			kind = k
			break
	return of_kind(kind, rng)


## A traffic vehicle of one kind ("motorbike", "car", "tricycle"...).
static func of_kind(kind: String, rng: RandomNumberGenerator) -> Dictionary:
	var key := "%s_%d" % [kind, rng.randi() % VARIANTS]
	if not _cache.has(key):
		_cache[key] = _build_cached(kind, rng)
	var c: Dictionary = _cache[key]
	var mi := MeshInstance3D.new()
	mi.mesh = c["mesh"]
	mi.visibility_range_end = 260.0
	mi.visibility_range_end_margin = 10.0
	if c.has("bare_mesh"):
		mi.set_meta("full_mesh", c["mesh"])
		mi.set_meta("bare_mesh", c["bare_mesh"])
		mi.set_meta("rider_look", c["rider_look"])
	for seat: Dictionary in c["seats"]:
		var passenger := MeshInstance3D.new()
		passenger.mesh = seat["mesh"]
		passenger.position = seat["position"]
		passenger.rotation.y = seat["yaw"]
		passenger.visibility_range_end = 75.0
		mi.add_child(passenger)
	return {"node": mi, "size": c["size"], "speed": c["speed"], "kind": c["kind"], "bike_model": c.get("bike_model", "")}


static func _build_cached(kind: String, rng: RandomNumberGenerator) -> Dictionary:
	var model: String = kind
	if kind == "car":
		model = CAR_MODELS[rng.randi() % CAR_MODELS.size()]
	var n := Node3D.new()
	var palette: Array = JEEP_COLORS if kind in ["jeepney", "tricycle", "bus"] else CAR_COLORS
	var paint := Color(palette[rng.randi() % palette.size()])
	var part: MeshInstance3D
	var bare: Mesh
	var bike_model := ""
	if kind == "motorbike":
		# one of the player's bike models, painted and merged into a single mesh
		var holder := Node3D.new()
		bike_model = TRAFFIC_BIKES[rng.randi() % TRAFFIC_BIKES.size()]
		var bike := (load("res://assets/vehicles/%s.glb" % bike_model) as PackedScene).instantiate()
		holder.add_child(bike)
		Motorcycle.dress_model(bike, Motorcycle.paint_material(paint))
		part = MeshMerger.merge(holder, [], 260.0)
		holder.remove_child(part)
		holder.free()
		part.transform = Transform3D.IDENTITY
		n.add_child(part)
		bare = part.mesh   # the bike with nobody on it, for when the rider gets off
	else:
		var src := (load(MODEL_PATH) as PackedScene).instantiate()
		part = src.find_child(model, true, false) as MeshInstance3D
		part.owner = null
		part.get_parent().remove_child(part)
		part.transform = Transform3D.IDENTITY
		n.add_child(part)
		src.free()
		var accent := Color(JEEP_COLORS[rng.randi() % JEEP_COLORS.size()])
		var accent2 := Color(JEEP_COLORS[rng.randi() % JEEP_COLORS.size()])
		if accent2 == accent or accent2 == paint:
			accent2 = Color("#f1faee")
		_paint_part(part, {"Paint": paint, "Accent": accent, "Accent2": accent2})
	var riders: Array = []
	var rider_look := {}
	var seats: Array[Dictionary] = []
	if kind in ["motorbike", "tricycle"]:
		var saddle := Vector3(-0.45 if kind == "tricycle" else 0.0, 0.845, 0.14)
		if kind == "tricycle":
			# the same vehicle with nobody on it, for when the rider gets off
			bare = part.mesh.duplicate()
			for i in bare.get_surface_count():
				var override := part.get_surface_override_material(i)
				if override != null:
					(bare as ArrayMesh).surface_set_material(i, override)
		riders = _seated_person(n, rng, saddle, true, rider_look)
	elif kind == "jeepney":
		# Two passengers per longitudinal bench. Each spot lines up with an open window.
		for side: float in [-1.0, 1.0]:
			var empty_seat := rng.randi_range(0, 2)
			for i in 3:
				if i != empty_seat:
					seats.append({"mesh": _passenger_mesh(rng.randi_range(0, 5)),
						"position": Vector3(side * 0.72, 0.97, -0.37 + 1.16 * i), "yaw": side * PI * 0.5})
	var merged := MeshMerger.merge(n, [], 260.0)   # (a range > 0 makes it merge even one part)
	var mesh: Mesh = merged.mesh if merged != null else part.mesh
	if not riders.is_empty():
		mesh = _with_surfaces(mesh, riders)
	n.free()
	var spec: Array = SPECS[model]
	var built := {"mesh": mesh, "size": spec[0], "speed": spec[1], "kind": spec[2], "seats": seats,
		"bike_model": bike_model}
	if bare != null:
		built["bare_mesh"] = bare
		built["rider_look"] = rider_look
	return built


## Give the model's named materials their colors for this variant; make the lights glow.
static func _paint_part(mi: MeshInstance3D, colors: Dictionary) -> void:
	for i in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(i)
		if m == null:
			continue
		var name := m.resource_name
		if colors.has(name):
			var pm := StandardMaterial3D.new()
			pm.albedo_color = colors[name]
			pm.roughness = 0.35
			pm.metallic = 0.2
			mi.set_surface_override_material(i, pm)
		elif name in ["HeadLight", "TailLight", "Signal"]:
			mi.set_surface_override_material(i, _glow_mat(name))


static func _glow_mat(name: String) -> Material:
	if not _glow.has(name):
		match name:
			"HeadLight":
				_glow[name] = LowPoly.glow(Color("#fff6d5"), 1.5)
			"TailLight":
				_glow[name] = LowPoly.glow(Color("#ff2a2a"), 1.5)
			_:
				_glow[name] = LowPoly.glow(Color("#ff9a1a"), 0.5)
	return _glow[name]


static func clear_cache() -> void:
	_cache.clear()
	_passengers.clear()


## Build every vehicle variant ahead of time (call during loading).
static func prewarm() -> void:
	var rng := RandomNumberGenerator.new()
	for kind: String in MIX:
		for i in VARIANTS:
			rng.seed = hash(kind) + i
			var key := "%s_%d" % [kind, i]
			if not _cache.has(key):
				_cache[key] = _build_cached(kind, rng)


## Share the same posed passenger geometry across seats and vehicles.
static func _passenger_mesh(variant: int) -> Mesh:
	if not _passengers.has(variant):
		var rng := RandomNumberGenerator.new()
		rng.seed = 7703 + variant
		var root := Node3D.new()
		var surfaces := _seated_person(root, rng, Vector3.ZERO, false)
		var base: Mesh
		if root.get_child_count() > 0:
			base = MeshMerger.merge(root, [], 75.0).mesh
		_passengers[variant] = _with_surfaces(base, surfaces) if not surfaces.is_empty() else base
		root.free()
	return _passengers[variant]


## The seat is the cushion surface, in the vehicle's local space.
static func _seated_person(n: Node3D, rng: RandomNumberGenerator, seat: Vector3, driver: bool, out_look: Dictionary = {}) -> Array:
	var m := CharacterModel.new()
	var look := CharacterModel.random_look(rng, rng.randf() < 0.5, "" if driver else "pedestrian")
	if driver:
		look["helmet"] = Color(CAR_COLORS[rng.randi() % CAR_COLORS.size()])
	out_look.merge(look, true)
	m.build_look(look)
	n.add_child(m)
	var thigh_padding := 0.08 * m.scale.y
	if not m.has_skin():
		m.position = seat + Vector3.UP * (thigh_padding - CharacterModel.HIP_Y * m.scale.y)
		m.pose_sit(1.15 if driver else 0.42, not driver)
		return []
	var skel: Skeleton3D = m.get("_skel")
	var skel_local := m._rel(skel)
	var hip := skel_local * skel.get_bone_global_rest(skel.find_bone("LeftUpLeg")).origin
	m.position = seat + Vector3.UP * (thigh_padding - hip.y * m.scale.y)
	if driver:
		for side: float in [-1.0, 1.0]:
			var grip := Node3D.new()
			m.add_child(grip)
			grip.position = m.transform.affine_inverse() * Vector3(seat.x + side * 0.30, 1.025, -0.385)
			m.hand_targets["l" if side < 0.0 else "r"] = grip
	var poses := m.pose_sit(1.15 if driver else 0.42, not driver)
	var skel_xf := m.transform * skel_local
	var surfaces: Array = []
	for node in (m.get("_skin_root") as Node3D).find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.skin != null and mi.visible:
			surfaces.append_array(_posed_surfaces(mi, skel, poses, skel_xf))
	# the helmet rides on the head bone (bone attachments only update inside the scene tree)
	if driver:
		var helmet: Node3D = m.get("_helmet")
		var head := skel.find_bone("Head")
		var helmet_xf := skel_xf * poses[head] * helmet.transform
		helmet.get_parent().remove_child(helmet)
		n.add_child(helmet)
		helmet.transform = helmet_xf
	n.remove_child(m)
	m.free()
	return surfaces


## The skinned mesh's vertices moved to where the bones are now (done once per template).
static func _posed_surfaces(mi: MeshInstance3D, skel: Skeleton3D, poses: Array[Transform3D], to_vehicle: Transform3D) -> Array:
	var skin := mi.skin
	var bones: Array[Transform3D] = []
	for i in skin.get_bind_count():
		var bind_name := skin.get_bind_name(i)
		var bone := skel.find_bone(bind_name) if bind_name != &"" else skin.get_bind_bone(i)
		bones.append(to_vehicle * poses[bone] * skin.get_bind_pose(i))
	var out: Array = []
	for s in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var ids: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		@warning_ignore("integer_division")
		var per := ids.size() / verts.size()
		var new_verts := PackedVector3Array()
		var new_norms := PackedVector3Array()
		new_verts.resize(verts.size())
		new_norms.resize(verts.size())
		for v in verts.size():
			var p := Vector3.ZERO
			var nrm := Vector3.ZERO
			for k in per:
				var w := weights[v * per + k]
				if w > 0.0:
					var xf := bones[ids[v * per + k]]
					p += (xf * verts[v]) * w
					nrm += (xf.basis * norms[v]) * w
			new_verts[v] = p
			new_norms[v] = nrm.normalized()
		var posed := []
		posed.resize(Mesh.ARRAY_MAX)
		posed[Mesh.ARRAY_VERTEX] = new_verts
		posed[Mesh.ARRAY_NORMAL] = new_norms
		posed[Mesh.ARRAY_COLOR] = arrays[Mesh.ARRAY_COLOR]
		posed[Mesh.ARRAY_TEX_UV] = arrays[Mesh.ARRAY_TEX_UV]
		posed[Mesh.ARRAY_INDEX] = arrays[Mesh.ARRAY_INDEX]
		out.append({"arrays": posed, "material": mi.mesh.surface_get_material(s)})
	return out


## The vehicle mesh plus the rider's surfaces, with lighter versions for far away.
static func _with_surfaces(base: Mesh, extra: Array) -> Mesh:
	var builder := ImporterMesh.new()
	if base != null:
		for s in base.get_surface_count():
			builder.add_surface(Mesh.PRIMITIVE_TRIANGLES, base.surface_get_arrays(s), [], {}, base.surface_get_material(s))
	for item: Dictionary in extra:
		builder.add_surface(Mesh.PRIMITIVE_TRIANGLES, item["arrays"], [], {}, item["material"])
	builder.generate_lods(60.0, 25.0, [])
	return builder.get_mesh()
