class_name MallInterior
extends Node3D
## Small shared grocery interior entered from either of Bacolod's mall entrances.

var exit_point := Vector3(0, 0.2, 8.0)
var checkout_point := Vector3(0, 0.2, -1.5)
var furniture_point := Vector3(7.5, 0.2, -5.5)


func _ready() -> void:
	_build_box(Vector3(22, 0.5, 20), Color("#d8d7d2"), Vector3(0, -0.25, 0), true)
	_build_box(Vector3(22, 5, 0.5), Color("#ece8df"), Vector3(0, 2.5, -10), true)
	_build_box(Vector3(0.5, 5, 20), Color("#ece8df"), Vector3(-11, 2.5, 0), true)
	_build_box(Vector3(0.5, 5, 20), Color("#ece8df"), Vector3(11, 2.5, 0), true)
	# Open front wall, with a wide entry and clear signage.
	_build_box(Vector3(7, 5, 0.5), Color("#ece8df"), Vector3(-7.5, 2.5, 10), true)
	_build_box(Vector3(7, 5, 0.5), Color("#ece8df"), Vector3(7.5, 2.5, 10), true)
	LowPoly.box(self, Vector3(22, 0.25, 20), Color("#c9d7dc"), Vector3(0, 5.05, 0))
	LowPoly.box(self, Vector3(9, 0.35, 1.2), Color("#14a39a"), Vector3(0, 1.1, -2.0))
	LowPoly.label(self, "GROCERY  ·  CHECKOUT", Vector3(0, 4.0, -9.65), 0.7)
	for x in [-7.0, -3.5, 3.5, 7.0]:
		LowPoly.box(self, Vector3(1.4, 1.8, 5.5), Color("#b88758"), Vector3(x, 0.9, 2.0))
		LowPoly.box(self, Vector3(1.5, 0.12, 5.6), Color("#f2d7b6"), Vector3(x, 1.55, 2.0))
	LowPoly.box(self, Vector3(3.0, 1.1, 1.4), Color("#5d6b73"), checkout_point + Vector3(0, 0.55, 0))
	LowPoly.box(self, Vector3(2.4, 1.1, 1.0), Color("#a9743f"), Vector3(7.5, 0.55, -7.0))
	LowPoly.label(self, "FURNITURE", Vector3(7.5, 2.4, -7.0), 0.5)
	LowPoly.label(self, "EXIT", exit_point + Vector3(0, 2.1, 0), 0.5)


func _build_box(size: Vector3, color: Color, at: Vector3, solid: bool) -> void:
	LowPoly.box(self, size, color, at)
	if not solid:
		return
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = at
	body.add_child(shape)
	add_child(body)
