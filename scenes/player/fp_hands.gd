class_name FpHands
extends Node3D
## Your own fists in first person (attached to the camera). In first person your body is
## hidden so it doesn't block the view; these two arms show up when you punch, block or
## fight, so you can see what you're doing. They fade away when you stop fighting.

const SHOW_AFTER_ACTION := 2.0   # seconds the hands stay up after your last punch/block
const ARM_ROLL := PI * 0.5   # each cut-out arm is turned this far about its length: back of the hand up, thumbs inward
const FIST_SIZE := Vector3(1.7, 1.45, 1.35)   # chunky fists in a fight (they read from your eyes)

var _arms: Array[Node3D] = []    # [left, right] pivots
var _visible_time := 0.0
var _item: Node3D = null       # what you are eating or drinking, held in the right hand
var _item_art := ""
var _bob := 0.0


## Build the two arms. With a rider look, they are cut out of that very character model;
## otherwise the simple forearm + fist in the skin and shirt colors.
func build(skin: Color, sleeve: Color, look: Dictionary = {}) -> void:
	if look.has("model") and _build_from_model(look):
		return
	for side: float in [-1.0, 1.0]:
		var pivot := Node3D.new()   # at the wrist
		add_child(pivot)
		var skin_mat := LowPoly.mat(skin)
		var forearm := MeshInstance3D.new()
		forearm.mesh = CharacterModel.kit_mesh("forearm")
		forearm.material_override = LowPoly.mat(sleeve)
		forearm.rotation.x = PI * 0.5       # the kit forearm hangs down from the elbow; here: elbow (back) -> wrist (front)
		forearm.position = Vector3(0, 0, CharacterModel.FOREARM)
		pivot.add_child(forearm)
		var fist := MeshInstance3D.new()
		fist.mesh = CharacterModel.kit_mesh("fist" if side > 0.0 else "fist_l")
		fist.material_override = skin_mat
		fist.rotation.x = PI * 0.5          # knuckles forward
		pivot.add_child(fist)
		for mi: MeshInstance3D in [forearm, fist]:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pivot.set_meta("side", side)
		_arms.append(pivot)
	visible = false


func _build_from_model(look: Dictionary) -> bool:
	var person := CharacterModel.new()
	person.build_look(look)
	var skel: Skeleton3D = person.get("_skel")
	if skel == null:
		person.free()
		return false
	for side: float in [-1.0, 1.0]:
		var pivot := Node3D.new()   # at the wrist
		add_child(pivot)
		for node in (person.get("_skin_root") as Node3D).find_children("*", "MeshInstance3D", true, false):
			var body := node as MeshInstance3D
			if body.skin == null:
				continue
			var mesh := SkinCut.arm(body, skel, "Left" if side < 0.0 else "Right", side * ARM_ROLL)
			if mesh.get_surface_count() == 0:
				continue
			var arm := MeshInstance3D.new()
			arm.mesh = mesh
			arm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			pivot.add_child(arm)
			_add_upper_sleeve(pivot, mesh)
		pivot.set_meta("side", side)
		_arms.append(pivot)
	person.free()
	visible = false
	return true


## The model's arm is cut at the elbow, which leaves a ragged edge that shows when a punch
## reaches out. Carry the sleeve on past it, in the same color, to below the view.
func _add_upper_sleeve(pivot: Node3D, mesh: ArrayMesh) -> void:
	var length := CharacterModel.FOREARM
	var middle := Vector2.ZERO
	var color := Color(0, 0, 0, 0)
	var near: Array[Vector3] = []
	var material: Material = null
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var colors := PackedColorArray()
		if arrays[Mesh.ARRAY_COLOR] != null:
			colors = arrays[Mesh.ARRAY_COLOR]
		# only the corners really used (the cut keeps the whole body's list of points)
		var used: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for v in used:
			if verts[v].z > length * 0.4 and verts[v].z < length * 0.7:
				near.append(verts[v])
				middle += Vector2(verts[v].x, verts[v].y)
				color += colors[v] if v < colors.size() else Color.WHITE
				material = mesh.surface_get_material(s)
	if near.is_empty():
		return
	middle /= near.size()
	color /= float(near.size())
	var radius := 0.0
	for p in near:
		radius += Vector2(p.x, p.y).distance_to(middle) / near.size()
	radius = minf(radius, 0.055)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)   # flat faces, like the rest of the model
	# rings from inside the forearm back to well past the elbow
	var rings := [[length * 0.45, radius * 0.92], [length * 1.0, radius * 1.08], [length * 2.4, radius * 1.2]]
	for i in rings.size() - 1:
		for k in 7:
			var corners: Array[Vector3] = []
			for at: Array in [[i, k], [i, k + 1], [i + 1, k + 1], [i + 1, k]]:
				var a := TAU * float(at[1]) / 7.0
				var ring: Array = rings[at[0]]
				corners.append(Vector3(middle.x + cos(a) * float(ring[1]), middle.y + sin(a) * float(ring[1]), ring[0]))
			for c: int in [0, 1, 2, 0, 2, 3]:
				st.set_color(color)
				st.add_vertex(corners[c])
	st.generate_normals()
	var sleeve := MeshInstance3D.new()
	sleeve.mesh = st.commit()
	sleeve.material_override = material
	sleeve.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(sleeve)


## First person eating / drinking: the right hand holds the food and brings it up to your mouth,
## stays there, then lowers it again. `p` 0..1, `art` is the item's picture key.
func eat(p: float, drink: bool, art: String) -> void:
	if _arms.is_empty():
		return
	visible = true
	_visible_time = 0.0
	_arms[0].visible = false
	var hand: Node3D = _arms[1]
	if _item == null or _item_art != art:
		if _item != null:
			_item.queue_free()
		_item = ItemArt.build(art)
		_item.scale = Vector3.ONE * 0.11
		_item.position = Vector3(0.0, 0.015, -0.09)
		hand.add_child(_item)
		_item_art = art
	_item.visible = true
	var up := smoothstep(0.0, 0.25, p) * (1.0 - smoothstep(0.82, 1.0, p))
	var chew := 0.0 if drink else sin(p * 38.0) * 0.012 * up
	hand.scale = Vector3.ONE
	hand.position = Vector3(0.16, -0.24, -0.45).lerp(Vector3(0.04, -0.07 + chew, -0.24), up)
	hand.rotation = Vector3(-0.35, 0.25, 0.0).lerp(Vector3(0.75 if drink else 0.45, 0.1, 0.0), up)


## First person petting: only the right hand, moving back and forth over the animal.
func stroke(t: float) -> void:
	if _arms.is_empty():
		return
	visible = true
	_visible_time = 0.0
	_arms[0].visible = false
	_arms[1].scale = Vector3.ONE
	_arms[1].position = Vector3(0.1 + sin(t * 7.0) * 0.07, -0.2 + absf(cos(t * 7.0)) * 0.015, -0.52)
	_arms[1].rotation = Vector3(-0.35, 0.25, 0.0)


## Petting an animal on the ground: the right hand on its head (dog) or cheek (cat).
## `at` is that spot as seen from the camera.
func stroke_at(at: Vector3, t: float, cheek: bool) -> void:
	if _arms.is_empty():
		return
	visible = true
	_visible_time = 0.0
	_arms[0].visible = false
	_arms[1].scale = Vector3.ONE
	var rub := sin(t * 6.0) * 0.035
	if cheek:
		_arms[1].position = at + Vector3(0.07, -0.05 + rub, 0.07)
		_arms[1].rotation = Vector3(0.35, 0.65, 1.2)    # palm turned in against the face
	else:
		_arms[1].position = at + Vector3(0.05, 0.06, 0.1 + rub * 1.5)
		_arms[1].rotation = Vector3(-0.4, 0.3, 0.0)     # coming down from above, front to back


## Called every frame. punch_t: 0..1 while punching (-1 = not), right: which hand punches,
## hook: a swing from the side instead of a straight punch.
## Boxing from your own eyes: fists high at the lower corners of the view, a punch drives from
## there to the middle and turns the knuckles over, and the other fist stays up at your chin.
func update_pose(allowed: bool, in_fight: bool, punch_t: float, right: bool, blocking: bool, delta: float,
		hook: bool = false) -> void:
	if _arms.is_empty():
		return
	_arms[0].visible = true
	if _item != null:
		_item.visible = false
	if not allowed:
		visible = false
		_visible_time = 0.0
		return
	if punch_t >= 0.0 or blocking or in_fight:
		_visible_time = SHOW_AFTER_ACTION
	_visible_time -= delta
	visible = _visible_time > 0.0
	if not visible:
		return
	_bob += delta * 5.0
	var punching := punch_t >= 0.0 and not blocking
	# quick while punching, so the fist really snaps out
	var k := 1.0 - exp(-(34.0 if punching else 16.0) * delta)
	for arm in _arms:
		var side: float = arm.get_meta("side")
		# guard: forearms coming up from the lower corners, left hand leading, bouncing
		var lead := 0.05 if side < 0.0 else 0.0
		var pos := Vector3(side * 0.19 + sin(_bob * 0.5) * 0.008, -0.16 + sin(_bob + side) * 0.012, -0.34 - lead)
		var rot := Vector3(0.62, side * 0.3, side * 0.25)
		var size := FIST_SIZE
		if blocking:
			# block: both forearms up in front of the face
			pos = Vector3(side * 0.08, -0.07, -0.28)
			rot = Vector3(1.25, -side * 0.35, side * 0.2)
		elif punching:
			var t := clampf(punch_t, 0.0, 1.0)
			var ext := sin(t * PI)
			if (side > 0.0) != right:
				# the other hand covers your chin
				pos = pos.lerp(Vector3(side * 0.12, -0.13, -0.3), ext)
			elif hook:
				# out wide, then across the view with the forearm lying flat
				var across := smoothstep(0.1, 0.75, t)
				var swing := Vector3(side * lerpf(0.34, -0.12, across), -0.07, -0.44 - sin(across * PI) * 0.1)
				var turned := Vector3(0.3, side * lerpf(0.4, 1.0, across), side * 0.7)
				var weight := minf(1.0, ext * 1.8)
				pos = pos.lerp(swing, weight)
				rot = rot.lerp(turned, weight)
				size.z += weight * 0.25  # keep the elbow end out of view
			else:
				# straight: to the middle of the view, knuckles turning over
				# the forearm trails back to the lower corner it came from
				pos = pos.lerp(Vector3(side * 0.02, -0.08, -0.62), ext)
				rot = rot.lerp(Vector3(0.46, side * 0.62, side * 0.75), ext)
				size.z += ext * 0.35
		arm.position = arm.position.lerp(pos, k)
		arm.rotation = arm.rotation.lerp(rot, k)
		arm.scale = arm.scale.lerp(size, k)
