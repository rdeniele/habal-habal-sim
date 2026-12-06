class_name SkinCut
extends RefCounted
## Cuts pieces out of a person's skinned model: a raincoat that lies on their body, and the
## arms you see in first person.


## The triangles of `mi` whose corners mostly follow the bones named in `bones` (and pass
## `keep`, given the rest position). Returns one {"arrays", "material"} per surface used.
static func cut(mi: MeshInstance3D, skel: Skeleton3D, bones: Array, keep: Callable = Callable(),
		corners: int = 2) -> Array:
	var skin := mi.skin
	var bind_bone: Array[String] = []
	for i in skin.get_bind_count():
		var n := str(skin.get_bind_name(i))
		bind_bone.append(n if n != "" else skel.get_bone_name(skin.get_bind_bone(i)))
	var out: Array = []
	for s in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var ids: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		@warning_ignore("integer_division")
		var per := ids.size() / verts.size()
		var wanted := PackedByteArray()
		wanted.resize(verts.size())
		for v in verts.size():
			var best := 0
			for k in per:
				if weights[v * per + k] > weights[v * per + best]:
					best = k
			var ok: bool = bind_bone[ids[v * per + best]] in bones
			wanted[v] = 1 if ok and (not keep.is_valid() or keep.call(verts[v])) else 0
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if index.is_empty():
			index = PackedInt32Array(range(verts.size()))
		var picked := PackedInt32Array()
		for t in range(0, index.size(), 3):
			if wanted[index[t]] + wanted[index[t + 1]] + wanted[index[t + 2]] >= corners:
				picked.append_array([index[t], index[t + 1], index[t + 2]])
		if picked.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = picked
		out.append({"arrays": arrays, "material": mi.mesh.surface_get_material(s), "per": per})
	return out


## `height` gives how far a point is above the hem; it is stored in UV2.x so the shader can
## cut a straight edge there.
## A copy of the chosen parts, pushed out a little along the surface: clothing that moves with
## the body because it keeps the same bones. `puff` is a fraction of the person's height.
static func shell(mi: MeshInstance3D, skel: Skeleton3D, bones: Array, height: Callable, puff: float, material: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var push := mi.mesh.get_aabb().get_longest_axis_size() * puff
	var above := func(p: Vector3) -> bool: return float(height.call(p)) > 0.0
	for piece: Dictionary in cut(mi, skel, bones, above, 1):
		var arrays: Array = piece["arrays"]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		# faceted models repeat each corner per face: average them so the coat has no cracks
		var sums := {}
		for v in verts.size():
			var key := verts[v].snapped(Vector3.ONE * push * 0.05)
			sums[key] = (sums.get(key, Vector3.ZERO) as Vector3) + norms[v]
		var moved := verts.duplicate()
		for v in verts.size():
			moved[v] = verts[v] + (sums[verts[v].snapped(Vector3.ONE * push * 0.05)] as Vector3).normalized() * push
		var made := []
		made.resize(Mesh.ARRAY_MAX)
		for slot in [Mesh.ARRAY_NORMAL, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS, Mesh.ARRAY_INDEX]:
			made[slot] = arrays[slot]
		made[Mesh.ARRAY_VERTEX] = moved
		var heights := PackedVector2Array()
		heights.resize(verts.size())
		for v in verts.size():
			heights[v] = Vector2(float(height.call(verts[v])), 0)
		made[Mesh.ARRAY_TEX_UV2] = heights
		var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if int(piece["per"]) == 8 else 0
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, made, [], {}, flags)
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)
	return mesh


## One arm from the elbow down, as a still mesh with the wrist at the origin and the fingers
## pointing forward (-Z). `side` is "Left" or "Right".
static func arm(mi: MeshInstance3D, skel: Skeleton3D, side: String, roll: float = 0.0) -> ArrayMesh:
	var elbow := skel.get_bone_global_rest(skel.find_bone(side + "ForeArm")).origin
	var wrist := skel.get_bone_global_rest(skel.find_bone(side + "Hand")).origin
	var length := elbow.distance_to(wrist)
	var turn := Basis(Quaternion((wrist - elbow).normalized(), Vector3.FORWARD))
	# `roll` turns the arm about its own length (the plain turn above leaves that to chance)
	turn = Basis(Vector3.FORWARD, roll) * turn
	var to_hand := Transform3D(turn, Vector3.ZERO).translated_local(-wrist)
	to_hand = Transform3D(Basis.from_scale(Vector3.ONE * (CharacterModel.FOREARM / length)), Vector3.ZERO) * to_hand
	# mesh space -> skeleton space at rest (the bind pose of any one bone says how)
	var bind := 0
	var bone := skel.find_bone(str(mi.skin.get_bind_name(bind)))
	if bone < 0:
		bone = mi.skin.get_bind_bone(bind)
	var xf := to_hand * skel.get_bone_global_rest(bone) * mi.skin.get_bind_pose(bind)
	var mesh := ArrayMesh.new()
	for piece: Dictionary in cut(mi, skel, [side + "ForeArm", side + "Hand"], Callable(), 3):
		var arrays: Array = piece["arrays"]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX].duplicate()
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL].duplicate()
		for v in verts.size():
			verts[v] = xf * verts[v]
			norms[v] = (xf.basis * norms[v]).normalized()
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_BONES] = null
		arrays[Mesh.ARRAY_WEIGHTS] = null
		arrays[Mesh.ARRAY_TANGENT] = null
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, piece["material"])
	return mesh
