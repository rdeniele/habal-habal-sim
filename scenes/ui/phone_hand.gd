class_name PhoneHand
extends SubViewportContainer
## The low-poly gloved 3D hand that holds your phone when you're on foot, drawn in its own little
## 3D scene laid over the screen: one layer behind the phone and one in front.
## 1 unit = 1 screen pixel. (On the motor the phone is the real one in the holder.)

const GLOVE := Color("#26272b")
const GLOVE_SEAM := Color("#44464e")
## The pointing glove's wrist (in its own pixel units; the fingertip is at zero).
const WRIST := Vector3(72, -312, -6)
const SLEEVE := Color("#465a35")

var front := false          # true = the layer in front of the phone

var _view: SubViewport
var _camera: Camera3D
var _hold: Node3D


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	stretch = true
	visible = false
	_view = SubViewport.new()
	_view.own_world_3d = true
	_view.transparent_bg = true
	_view.msaa_3d = Viewport.MSAA_4X
	_view.gui_disable_input = true
	_view.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(_view)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#c9d3e6")
	env.ambient_light_energy = 0.55
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_view.add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-35.0), deg_to_rad(-30.0), 0)
	_view.add_child(sun)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.position.z = 1000.0
	_camera.far = 3000.0
	_view.add_child(_camera)


## Show around the phone. `phone` is the phone's rectangle on the screen.
func follow(phone: Rect2) -> void:
	_camera.size = size.y
	if _hold == null:
		_hold = Node3D.new()
		_view.add_child(_hold)
		_build_hold(phone.size)
	# the hand starts at the phone's bottom-left corner
	_hold.position = _to_3d(Vector2(phone.position.x, phone.end.y))


func _to_3d(p: Vector2) -> Vector3:
	return Vector3(p.x - size.x * 0.5, size.y * 0.5 - p.y, 0)


# --- On foot: holding the phone ----------------------------------------------

func _build_hold(phone: Vector2) -> void:
	var w := phone.x
	var g := _hold
	if front:
		# thumb: thick base at the lower right, going up along the right edge
		_finger(g, [Vector3(w + 62, 60, 5), Vector3(w + 30, 160, 22), Vector3(w + 6, 250, 24), Vector3(w + 2, 300, 22)],
			[42.0, 28.0, 21.0, 13.0], GLOVE)
		_tube(g, Vector3(w + 32, 150, 24), Vector3(w + 27, 172, 25), 31.0, 30.0, GLOVE_SEAM)   # thumb stitching
		# fingertips peeking round the left edge
		for i in 3:
			var y := 300.0 - i * 66.0
			_finger(g, [Vector3(-30, y - 12, -20), Vector3(-13, y - 3, 16), Vector3(12, y + 1, 18)], [24.0, 22.0, 16.0], GLOVE)
		return
	# fingers running behind the phone to the left edge
	for i in 3:
		var y := 300.0 - i * 66.0
		_finger(g, [Vector3(w * 0.7, y - 110, -70), Vector3(-30, y - 12, -40)], [34.0, 23.0], GLOVE)
	# palm: a flat faceted slab with the big ball of the thumb
	_slab(g, [Vector2(w * 0.45, -35), Vector2(w * 0.52, 120), Vector2(w * 0.8, 175), Vector2(w + 45, 165),
		Vector2(w + 88, 75), Vector2(w + 55, -35), Vector2(w * 0.82, -80)], -80, -25, GLOVE)
	# wrist, forearm and jacket sleeve toward the bottom right
	_tube(g, Vector3(w * 0.82, 0, -60), Vector3(w + 70, -105, -45), 100.0, 80.0, GLOVE)
	_tube(g, Vector3(w + 50, -78, -45), Vector3(w + 80, -115, -43), 108.0, 108.0, GLOVE_SEAM)   # cuff
	_tube(g, Vector3(w + 74, -106, -45), Vector3(w + 250, -330, -30), 100.0, 130.0, SLEEVE)


# --- Riding: the pointing glove that taps the holder -------------------------

## A right-hand glove with the index finger out. The origin is the fingertip, the finger
## points along +Y and the back of the hand faces +Z. Units are pixels: scale it down.
static func pointing_glove() -> Node3D:
	var g := Node3D.new()
	_finger(g, [Vector3(0, -10, 0), Vector3(3, -72, 7), Vector3(10, -142, 0)], [15.0, 21.0, 27.0], GLOVE)
	for i in 3:   # the other fingers, curled into the palm
		var x := 52.0 + i * 36.0
		var y := -138.0 - i * 18.0
		_finger(g, [Vector3(x - 6, y - 44, -56), Vector3(x + 4, y + 14, -14), Vector3(x, y - 20, 8)], [24.0, 25.0, 18.0], GLOVE)
	_finger(g, [Vector3(2, -235, -18), Vector3(-34, -182, -24), Vector3(-6, -148, -44)], [34.0, 24.0, 17.0], GLOVE)   # thumb
	_slab(g, [Vector2(-14, -138), Vector2(50, -134), Vector2(142, -178), Vector2(128, -270), Vector2(112, -308),
		Vector2(34, -306), Vector2(-6, -250)], -34, 20, GLOVE)
	_slab(g, [Vector2(30, -185), Vector2(112, -206), Vector2(108, -220), Vector2(28, -200)], 18, 25, GLOVE_SEAM)
	_tube(g, Vector3(70, -292, -6), Vector3(76, -328, -6), 55.0, 57.0, GLOVE_SEAM)   # cuff
	return g


# --- Low-poly shapes ----------------------------------------------------------

## Faceted finger: six-sided segments through `points`, thinner toward the tip.
static func _finger(parent: Node3D, points: Array, radii: Array, color: Color) -> void:
	for i in points.size() - 1:
		_tube(parent, points[i], points[i + 1], radii[i], radii[i + 1], color)


static func _tube(parent: Node3D, from: Vector3, to: Vector3, r_from: float, r_to: float, color: Color) -> void:
	var axis := (to - from).normalized()
	var u := axis.cross(Vector3.BACK).normalized()
	var v := axis.cross(u)
	# a short pointed cap past each end keeps the joints closed
	var rings := [[from - axis * r_from * 0.7, r_from * 0.45], [from, r_from], [to, r_to], [to + axis * r_to * 0.7, r_to * 0.45]]
	var loops: Array = []
	for ring: Array in rings:
		var loop: Array[Vector3] = []
		for k in 6:
			var a := TAU * k / 6.0 + 0.3
			loop.append(ring[0] + (u * cos(a) + v * sin(a)) * float(ring[1]))
		loops.append(loop)
	_solid(parent, loops, color)


## A flat shape with bevelled faces: `outline` (x, y) from depth z0 to z1.
static func _slab(parent: Node3D, outline: Array, z0: float, z1: float, color: Color) -> void:
	var middle := Vector2.ZERO
	for p: Vector2 in outline:
		middle += p / outline.size()
	var loops: Array = []
	for layer: Array in [[z0, 0.88], [(z0 + z1) * 0.5, 1.0], [z1, 0.88]]:
		var loop: Array[Vector3] = []
		for p: Vector2 in outline:
			var q := middle.lerp(p, layer[1])
			loop.append(Vector3(q.x, q.y, layer[0]))
		loops.append(loop)
	_solid(parent, loops, color)


## Join loops of points into a closed shape with flat (faceted) faces.
static func _solid(parent: Node3D, loops: Array, color: Color) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var middle := Vector3.ZERO
	var count: int = loops[0].size()
	for loop: Array in loops:
		for p: Vector3 in loop:
			middle += p / float(loops.size() * count)
	for i in loops.size() - 1:
		for k in count:
			var n := (k + 1) % count
			_face(st, loops[i][k], loops[i][n], loops[i + 1][n], middle)
			_face(st, loops[i][k], loops[i + 1][n], loops[i + 1][k], middle)
	for end: Array in [loops[0], loops[loops.size() - 1]]:
		for k in range(1, count - 1):
			_face(st, end[0], end[k], end[k + 1], middle)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	parent.add_child(mi)


static func _face(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, middle: Vector3) -> void:
	var normal := (b - a).cross(c - a).normalized()
	if normal.dot((a + b + c) / 3.0 - middle) < 0.0:
		normal = -normal
	# Godot's front faces are clockwise seen from outside
	if (b - a).cross(c - a).dot(normal) > 0.0:
		var swap := b
		b = c
		c = swap
	for p: Vector3 in [a, b, c]:
		st.set_normal(normal)
		st.add_vertex(p)
