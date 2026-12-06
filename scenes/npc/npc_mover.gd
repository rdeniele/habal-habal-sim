class_name NpcMover
extends RefCounted
## Moving people (and police) by code without walking through things: before each step a ray
## checks the way ahead at waist height. A wall (building, post, parked vehicle...) in the way
## makes them slide along it instead of going through it.

const MASK_WORLD := 1           # buildings, walls, posts, stalls (static world)
const MASK_SOLID := 1 | 8       # ...plus vehicles and other people
const WAIST := 0.9
const EYES := 1.55


## Where `body` ends up after trying to move up to `dist` meters toward `goal`.
## Slides along whatever blocks the way (two tries), or stays put in a corner.
static func step(body: Node3D, goal: Vector3, dist: float, mask: int = MASK_WORLD, radius: float = 0.32) -> Vector3:
	var from := body.global_position
	var delta := Vector3(goal.x - from.x, 0.0, goal.z - from.z)
	var length := delta.length()
	if length < 0.0001 or dist <= 0.0 or not body.is_inside_tree():
		return from
	var move := delta / length * minf(dist, length)
	var space := body.get_world_3d().direct_space_state
	var exclude: Array[RID] = []
	if body is CollisionObject3D:
		exclude.append((body as CollisionObject3D).get_rid())
	var up := Vector3.UP * WAIST
	for attempt in 3:
		var dir := move.normalized()
		var q := PhysicsRayQueryParameters3D.create(from + up, from + up + move + dir * radius, mask, exclude)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return from + move
		var n: Vector3 = hit["normal"]
		n.y = 0.0
		if n.length() < 0.01:
			return from
		n = n.normalized()
		move -= n * move.dot(n)      # keep only the part along the wall
		if move.length() < 0.002:
			return from
	return from


## Is the way from `a` to `b` free of walls? (eye height: "can they see each other")
static func can_see(node: Node3D, a: Vector3, b: Vector3, mask: int = MASK_WORLD) -> bool:
	if not node.is_inside_tree():
		return true
	var q := PhysicsRayQueryParameters3D.create(Vector3(a.x, EYES, a.z), Vector3(b.x, EYES, b.z), mask)
	return node.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## Is something solid standing at `p` (to pick a free spot)?
static func spot_blocked(node: Node3D, p: Vector3, radius: float = 0.35, mask: int = MASK_SOLID) -> bool:
	if not node.is_inside_tree():
		return false
	var shape := SphereShape3D.new()
	shape.radius = radius
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, WAIST, p.z))
	q.collision_mask = mask
	return not node.get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()
