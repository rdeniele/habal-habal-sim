class_name HouseEditor
extends Node
## Edit Mode for your house: press B inside your house.
## The camera looks down into the room (the ceiling goes away), a grid shows on the floor and
## the mouse moves your furniture:
##   Click   pick up a piece / put it down (green = fits, red = in the way)
##   R       turn it a quarter turn
##   Del/X   put it in storage (you can place it again for free)
##   N       add a piece: from storage (free) or buy one (cheap, see Homes.house_price)
##   Esc     put back what you hold, or leave edit mode;  B  leave edit mode
## The layout is saved in GameState.house_layout (it goes into your save file).

signal changed

var active := false
var held: Node3D = null              # the piece following the mouse
var hovered: Node3D = null

var _game: Node
var _room: InteriorRoom
var _cam: Camera3D
var _grid: MeshInstance3D
var _marker: MeshInstance3D
var _marker_mat: StandardMaterial3D
var _held_from := {}                 # where the held piece was: {"pos", "r"}, or {"new": true}
var _mouse := Vector2.ZERO


func setup(game: Node) -> void:
	_game = game
	game.hud.home_menu.chosen.connect(_on_menu_chosen)


## B pressed: only inside your house, on foot, with nothing else open.
func can_start() -> bool:
	var rooms: Interiors = _game.interiors
	return rooms.inside and not rooms.busy and rooms.room != null and rooms.room.kind == "house" \
		and _game.player.state == Player.State.ON_FOOT and not _game.hud.is_menu_open()


func start() -> void:
	if active or not can_start():
		return
	_room = _game.interiors.room
	active = true
	_room.ceiling.visible = false
	_game.player.visible = false
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = _room.size.y + 1.6
	_room.add_child(_cam)
	_cam.position = Vector3(0, 14.0, 3.2)
	_cam.look_at(_room.to_global(Vector3(0, 0, 0.3)))
	_cam.make_current()
	_make_grid()
	_marker = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1, 0.03, 1)
	_marker.mesh = box
	_marker_mat = StandardMaterial3D.new()
	_marker_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_marker_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_marker.material_override = _marker_mat
	_marker.visible = false
	_room.add_child(_marker)
	_game.hud.show_toast("EDIT MODE: Klik para kuhaon / ibutang · R liko · Del tago · N dugang · B tapos", 5.0)


func stop() -> void:
	if not active:
		return
	if held != null:
		_cancel_held()
	_save()
	active = false
	hovered = null
	_room.ceiling.visible = true
	_game.player.visible = true
	_game.player.teleport(_room.to_global(_room.spawn))   # out of the way of the furniture
	_cam.queue_free()
	_grid.queue_free()
	_marker.queue_free()
	_game.cam.camera.make_current()
	_game.hud.show_toast("Nasave ang imo balay. (House saved.)", 2.0)


## What the prompt line says while editing.
func help_text() -> String:
	if held != null:
		return "[Klik] Ibutang   [R] Liko   [Del] Tago   [Esc] Balik"
	return "[Klik] Kuha   [R] Liko   [Del] Tago   [N] Dugang   [B] Tapos"


## Keys and mouse while editing. Returns true if used (the game then ignores the event).
func handle_input(event: InputEvent) -> bool:
	if not active:
		if event.is_action_pressed("edit_mode") and can_start():
			start()
			return true
		return false
	if _game.hud.home_menu.visible:
		return false
	if event is InputEventMouseMotion:
		_mouse = (event as InputEventMouseMotion).position
		_update_pointer()
		return true
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
			and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_mouse = (event as InputEventMouseButton).position
		_update_pointer()
		click()
		return true
	if event.is_action_pressed("edit_rotate"):
		rotate_piece()
	elif event.is_action_pressed("edit_delete"):
		store_piece()
	elif event.is_action_pressed("edit_add"):
		open_add_menu()
	elif event.is_action_pressed("edit_mode"):
		stop()
	elif event.is_action_pressed("pause"):
		if held != null:
			_cancel_held()
		else:
			stop()
	else:
		return event is InputEventKey or event is InputEventMouseButton   # nothing else while editing
	return true


func _process(_delta: float) -> void:
	if active and held == null and hovered != null and not is_instance_valid(hovered):
		hovered = null


# --- Actions (also used by tests) -----------------------------------------------------

## Click: put down what you hold, or pick up the piece under the mouse.
func click() -> void:
	if held != null:
		if fits(held):
			_drop()
		else:
			_game._play(Sfx.error())
		return
	if hovered != null:
		held = hovered
		_held_from = {"pos": held.position, "r": int(held.get_meta("r"))}
		_update_pointer()


func rotate_piece() -> void:
	var piece := held if held != null else hovered
	if piece == null:
		return
	var r := (int(piece.get_meta("r")) + 1) % 4
	piece.set_meta("r", r)
	piece.rotation.y = r * PI * 0.5
	if held == null and not fits(piece):   # turned in place into something: turn back
		piece.set_meta("r", (r + 3) % 4)
		piece.rotation.y = ((r + 3) % 4) * PI * 0.5
		_game._play(Sfx.error())
		return
	if held == null:
		_save()
	_update_marker()


## Del: the piece goes to storage (except your bed: you need somewhere to sleep).
func store_piece() -> void:
	var piece := held if held != null else hovered
	if piece == null:
		return
	if str(piece.get_meta("id")) == "bed" and _count("bed") <= 1:
		_game.hud.show_toast("Indi pwede: kinahanglan mo ang imo higdaan. (You need your bed.)", 2.5)
		return
	GameState.house_storage.append(str(piece.get_meta("id")))
	if piece == held:
		held = null
	hovered = null
	piece.get_parent().remove_child(piece)
	piece.queue_free()
	_save()
	_update_marker()


## N: the menu with your stored pieces (free) and the catalogue (cheap).
func open_add_menu() -> void:
	if held != null:
		return
	var rows: Array = []
	var seen := {}
	for id: String in GameState.house_storage:
		if seen.has(id):
			continue
		seen[id] = true
		rows.append({"text": "Ibutang: %s  (naka-tago x%d)" % [Homes.furniture(id)["name"], GameState.house_storage.count(id)],
			"action": "hplace:" + id})
	for f: Dictionary in Homes.FURNITURE:
		var price := Homes.house_price(str(f["id"]))
		rows.append({"text": "Bakal: %s  -  %s" % [f["name"], Economy.format_peso(price)], "action": "hbuy:" + str(f["id"]),
			"enabled": price <= GameState.money})
	_game.hud.home_menu.open_menu("Furniture", "Dugang sa imo balay. Ang ginbakal mo diri, ara dayon. (Bought pieces arrive right away.)", rows)


## Take a stored piece out, or buy a new one: it starts in your hands.
func take_new(id: String, bought: bool) -> void:
	if bought:
		var price := Homes.house_price(id)
		if price > GameState.money:
			_game.hud.show_toast("Kulang ang kwarta! (Not enough money)", 2.5)
			return
		GameState.add_money(-price)
		_game._play(Sfx.cash())
	else:
		var i := GameState.house_storage.find(id)
		if i < 0:
			return
		GameState.house_storage.remove_at(i)
	held = _room.add_piece(id, Vector3.ZERO, 0)
	_held_from = {"new": true}
	_update_pointer()


## True when the piece is inside the room, not on another piece and not in the doorway.
func fits(piece: Node3D) -> bool:
	var rect := InteriorRoom.piece_rect(piece).grow(-0.02)
	var room := Rect2(-_room.size * 0.5, _room.size)
	if not room.encloses(rect):
		return false
	for zone: Rect2 in _room.keep_clear:
		if zone.intersects(rect):
			return false
	for other: Node3D in _room.furniture_root.get_children():
		if other != piece and not other.is_queued_for_deletion() and InteriorRoom.piece_rect(other).intersects(rect):
			return false
	return true


## Move the held piece to a spot in the room (snapped to the grid). Used by the mouse and tests.
func move_held_to(local: Vector3) -> void:
	if held == null:
		return
	var g := Tuning.HOUSE_GRID
	held.position = Vector3(snappedf(local.x, g), 0, snappedf(local.z, g))
	_update_marker()


# --- Inside ---------------------------------------------------------------------------

func _drop() -> void:
	held = null
	_save()
	_update_pointer()


func _cancel_held() -> void:
	if bool(_held_from.get("new", false)):
		GameState.house_storage.append(str(held.get_meta("id")))
		held.get_parent().remove_child(held)
		held.queue_free()
	else:
		held.position = _held_from["pos"]
		held.set_meta("r", int(_held_from["r"]))
		held.rotation.y = int(_held_from["r"]) * PI * 0.5
	held = null
	_save()
	_update_pointer()


func _save() -> void:
	GameState.house_layout = _room.get_layout()
	_room.refresh_spots()
	changed.emit()


func _count(id: String) -> int:
	var n := 0
	for p: Node3D in _room.furniture_root.get_children():
		if not p.is_queued_for_deletion() and str(p.get_meta("id")) == id:
			n += 1
	return n


## Where the mouse points on the floor (room space), or null.
func _floor_point() -> Variant:
	if _cam == null:
		return null
	var from := _cam.project_ray_origin(_mouse)
	var dir := _cam.project_ray_normal(_mouse)
	var hit: Variant = Plane(Vector3.UP, _room.global_position.y).intersects_ray(from, dir)
	return null if hit == null else _room.to_local(hit)


func _update_pointer() -> void:
	var p: Variant = _floor_point()
	if held != null:
		if p != null:
			move_held_to(p)
		return
	hovered = null
	if p != null:
		var at := Vector2((p as Vector3).x, (p as Vector3).z)
		for piece: Node3D in _room.furniture_root.get_children():
			if not piece.is_queued_for_deletion() and InteriorRoom.piece_rect(piece).has_point(at):
				hovered = piece
				break
	_update_marker()


## The colored square under the piece you point at / hold.
func _update_marker() -> void:
	if _marker == null:
		return
	var piece := held if held != null else hovered
	_marker.visible = piece != null and is_instance_valid(piece)
	if not _marker.visible:
		return
	var rect := InteriorRoom.piece_rect(piece)
	_marker.position = Vector3(rect.get_center().x, 0.02, rect.get_center().y)
	_marker.scale = Vector3(rect.size.x + 0.1, 1, rect.size.y + 0.1)
	if held != null:
		_marker_mat.albedo_color = Color(0.3, 0.9, 0.4, 0.55) if fits(held) else Color(1.0, 0.3, 0.3, 0.6)
	else:
		_marker_mat.albedo_color = Color(1.0, 0.76, 0.11, 0.5)


## Faint lines every grid step (thicker every meter) on the floor.
func _make_grid() -> void:
	var im := ImmediateMesh.new()
	var hw := _room.size.x * 0.5
	var hd := _room.size.y * 0.5
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var step := Tuning.HOUSE_GRID * 2.0
	var x := -hw
	while x <= hw + 0.001:
		im.surface_add_vertex(Vector3(x, 0.015, -hd))
		im.surface_add_vertex(Vector3(x, 0.015, hd))
		x += step
	var z := -hd
	while z <= hd + 0.001:
		im.surface_add_vertex(Vector3(-hw, 0.015, z))
		im.surface_add_vertex(Vector3(hw, 0.015, z))
		z += step
	im.surface_end()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1, 1, 1, 0.3)
	_grid = MeshInstance3D.new()
	_grid.mesh = im
	_grid.material_override = mat
	_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_room.add_child(_grid)


func _on_menu_chosen(action: String) -> void:
	if not active:
		return
	var parts := action.split(":")
	if parts.size() < 2 or not parts[0] in ["hplace", "hbuy"]:
		return
	_game.hud.home_menu.close_menu()
	take_new(parts[1], parts[0] == "hbuy")
