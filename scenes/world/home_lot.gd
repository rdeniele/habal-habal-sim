class_name HomeLot
extends Node3D
## Your own lot: ground, plan board, gate, the house as far as you've built it, garage
## add-ons and the furniture you placed. Rebuilt from GameState.home when it changes.
## The gate is at +Z; the house stands in the middle.

var exit_point := Vector3(0, 0.2, 11.0)
var board_point := Vector3(-5.0, 0.2, 8.0)
var _built: Node3D


func _ready() -> void:
	var half := Homes.LOT_HALF
	_solid(self, Vector3(half * 2.0, 0.5, half * 2.0), Color("#8fae6a"), Vector3(0, -0.25, 0))
	var fence := Color("#d8d2c2")
	for sx: float in [-1.0, 1.0]:
		_solid(self, Vector3(0.2, 1.1, half * 2.0), fence, Vector3(sx * half, 0.55, 0))
		_solid(self, Vector3(half - 1.6, 1.1, 0.2), fence, Vector3(sx * (half + 1.6) * 0.5, 0.55, half))
	_solid(self, Vector3(half * 2.0, 1.1, 0.2), fence, Vector3(0, 0.55, -half))
	_solid(self, Vector3(3.2, 1.1, 0.2), Color("#6b4226"), Vector3(0, 0.55, half))
	LowPoly.label(self, "GATE", exit_point + Vector3(0, 2.0, 0), 0.4)
	LowPoly.box(self, Vector3(0.12, 1.2, 0.12), Color("#6b4226"), board_point + Vector3(0, 0.4, 0))
	LowPoly.box(self, Vector3(1.4, 0.8, 0.1), Color("#f2e8d0"), board_point + Vector3(0, 1.2, 0))
	LowPoly.label(self, "PLANS", board_point + Vector3(0, 2.0, 0), 0.4)
	rebuild()


func rebuild() -> void:
	if _built != null:
		_built.free()
	_built = Node3D.new()
	add_child(_built)
	var home: Dictionary = GameState.home
	var design: Dictionary = Homes.design(str(home["design"]))
	if not design.is_empty():
		_build_house(design, int(home["step"]))
	if bool(home["parking"]):
		LowPoly.box(_built, Vector3(5, 0.04, 4), Color("#8d9399"), Vector3(8, 0.02, 8))
		LowPoly.label(_built, "PARKING", Vector3(8, 1.4, 6.2), 0.35)
	if bool(home["repair"]):
		_solid(_built, Vector3(1.8, 0.9, 0.8), Color("#e9ad42"), Vector3(-9, 0.45, 5))
		LowPoly.box(_built, Vector3(1.8, 1.0, 0.1), Color("#444e54"), Vector3(-9, 1.4, 4.65))
		LowPoly.label(_built, "REPAIR STATION", Vector3(-9, 2.4, 5), 0.3)
	if bool(home["driver"]):
		LowPoly.box(_built, Vector3(0.35, 0.5, 1.3), Color("#d64545"), Vector3(8, 0.65, 8))
		for z: float in [-0.6, 0.6]:
			LowPoly.box(_built, Vector3(0.16, 0.5, 0.5), Color("#17191d"), Vector3(8, 0.25, 8 + z))
		LowPoly.label(_built, "Motor of your driver", Vector3(8, 1.8, 8), 0.28)
	for item: Dictionary in home["placed"]:
		var piece := make_furniture(str(item["id"]))
		piece.position = Vector3(float(item["x"]), floor_height(), float(item["z"]))
		piece.rotation.y = float(item["r"])
		_built.add_child(piece)


## Furniture stands on the house floor once there is a foundation.
func floor_height() -> float:
	return 0.12 if int(GameState.home["step"]) > 0 else 0.0


static func make_furniture(id: String) -> Node3D:
	var node := Node3D.new()
	for part: Array in Homes.furniture(id).get("parts", []):
		LowPoly.box(node, part[0], Color(str(part[2])), part[1])
	return node


func _build_house(design: Dictionary, step: int) -> void:
	var size: Vector2 = design["size"]
	var w := size.x
	var d := size.y
	var wall := Color(str(design["wall"]))
	var roof := Color(str(design["roof"]))
	var floors := int(design["floors"])
	var center := Vector3(0, 0, -2.0)
	if step >= 1:   # foundation: low enough to walk onto
		LowPoly.box(_built, Vector3(w + 0.4, 0.12, d + 0.4), Color("#a7a9a8"), center + Vector3(0, 0.06, 0))
	if step >= 2:
		for floor_i in floors:
			var y := 0.12 + floor_i * 2.8
			_wall(Vector3(w, 2.8, 0.18), wall, center + Vector3(0, y + 1.4, -d * 0.5))
			for sx: float in [-1.0, 1.0]:
				_wall(Vector3(0.18, 2.8, d), wall, center + Vector3(sx * w * 0.5, y + 1.4, 0))
				if floor_i == 0:   # the front, with a doorway in the middle
					_wall(Vector3(w * 0.5 - 0.8, 2.8, 0.18), wall, center + Vector3(sx * (w * 0.25 + 0.4), y + 1.4, d * 0.5))
					LowPoly.box(_built, Vector3(1.1, 0.9, 0.05), Color("#9fd4e8"), center + Vector3(sx * w * 0.3, 1.6, d * 0.5 + 0.1))
			if floor_i > 0:
				_wall(Vector3(w, 2.8, 0.18), wall, center + Vector3(0, y + 1.4, d * 0.5))
				LowPoly.box(_built, Vector3(w, 0.15, d), Color("#b9b2a4"), center + Vector3(0, y, 0))
				for sx: float in [-1.0, 1.0]:
					LowPoly.box(_built, Vector3(1.4, 1.0, 0.05), Color("#9fd4e8"), center + Vector3(sx * w * 0.25, y + 1.5, d * 0.5 + 0.1))
	if step >= 3:
		var top := 0.12 + floors * 2.8
		if bool(design["flat"]):
			LowPoly.box(_built, Vector3(w + 0.8, 0.25, d + 0.8), roof, center + Vector3(0, top + 0.12, 0))
		else:
			for sz: float in [-1.0, 1.0]:
				var slope := LowPoly.box(_built, Vector3(w + 0.8, 0.16, d * 0.62), roof, center + Vector3(0, top + 0.75, sz * d * 0.27))
				slope.rotation.x = sz * 0.45
			# close the triangles under the two slopes (stacked boxes, low-poly style)
			var y := top
			while true:
				var half := minf(d * 0.5, d * 0.27 - (y + 0.2 - top - 0.66) / tan(0.45))
				if half < 0.1:
					break
				for sx: float in [-1.0, 1.0]:
					LowPoly.box(_built, Vector3(0.18, 0.2, half * 2.0), wall, center + Vector3(sx * w * 0.5, y + 0.1, 0))
				y += 0.2
	if step >= 4:   # rooms: a bedroom wall with its own doorway
		_wall(Vector3(0.14, 2.8, d * 0.5 - 0.6), wall.darkened(0.12), center + Vector3(w * 0.12, 1.52, -d * 0.25 - 0.3))
		_wall(Vector3(w * 0.38 - 1.2, 2.8, 0.14), wall.darkened(0.12), center + Vector3(w * 0.31 + 0.6, 1.52, 0.0))


func _wall(size: Vector3, color: Color, at: Vector3) -> void:
	_solid(_built, size, color, at)


func _solid(parent: Node3D, size: Vector3, color: Color, at: Vector3) -> void:
	LowPoly.box(parent, size, color, at)
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = at
	body.add_child(shape)
	parent.add_child(body)
