@tool
extends MeshInstance3D
## Решётка временного макета F01. Лицевая сторона смотрит вдоль +Z, берег на Y=0.

const GratePanel := preload("res://scripts/level/grate_panel.gd")
const RADIUS := 1.10
const SPRING := -1.10
const RISE := 0.86
const RIM := 0.20
const DEPTH := 1.50
const GRILLE_INSET := 0.30
const STONES := 11
const BED := -3.40

static var _model: ArrayMesh
static var collision_faces: PackedVector3Array
var _surface := SurfaceTool.new()


func _init() -> void:
	if _model == null:
		_model = ArrayMesh.new()
		_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		_surface.set_material(preload("res://white.tres"))
		_archway()
		_finish_surface("Archway")
		var grille := GratePanel.new(Vector2(0.46, 0.59), Vector2(0, -0.48))
		var outline := PackedVector2Array([Vector2(-RADIUS, BED), Vector2(RADIUS, BED)])
		for i in range(STONES, -1, -1):
			outline.append(arch_point(i))
		grille.contours.append(outline)
		var placement := Transform3D(Basis.IDENTITY, Vector3.FORWARD * GRILLE_INSET)
		collision_faces = _model.get_faces()
		collision_faces.append_array(placement * grille.fixed_shape().get_faces())
		grille.build_mesh(_model, placement.origin.z)
	mesh = _model


static func arch_point(i: int) -> Vector2:
	var angle := PI * i / STONES
	return Vector2(-RADIUS * cos(angle), SPRING + RISE * sin(angle))


func _finish_surface(label: String) -> void:
	_surface.index()
	_surface.commit(_model)
	_model.surface_set_name(_model.get_surface_count() - 1, label)


func _face(points: PackedVector3Array, facing: Vector3) -> void:
	for i in range(1, points.size() - 1):
		var a := points[0]
		var b := points[i]
		var c := points[i + 1]
		var normal := (c - a).cross(b - a).normalized()
		if normal.dot(facing) < 0:
			var swap := b
			b = c
			c = swap
			normal = -normal
		for vertex: Vector3 in [a, b, c]:
			_surface.set_normal(normal)
			_surface.add_vertex(vertex)


func _at(p: Vector2, z: float) -> Vector3:
	return Vector3(p.x, p.y, z)


## Клинья и опорные камни имеют узкий шов, выступ и фаску по лицевой стороне.
func _stone(points: PackedVector2Array, front: float) -> void:
	var center := (points[0] + points[1] + points[2] + points[3]) / 4
	var face := PackedVector3Array()
	for i in 4:
		var a := points[i]
		var b := points[(i + 1) % 4]
		var bevel_a := _at(a.move_toward(center, 0.023), front)
		var bevel_b := _at(b.move_toward(center, 0.023), front)
		var side := _at((a + b) * 0.5 - center, 0)
		var lip_a := _at(a, front - 0.018)
		var lip_b := _at(b, front - 0.018)
		_face([_at(a, -0.01), _at(b, -0.01), lip_b, lip_a], side)
		_face([lip_a, lip_b, bevel_b, bevel_a], side + Vector3.BACK)
		face.append(bevel_a)
	_face(face, Vector3.BACK)


func _archway() -> void:
	var profile := PackedVector2Array([Vector2(-RADIUS, BED)])
	for i in STONES + 1:
		profile.append(arch_point(i))
	profile.append(Vector2(RADIUS, BED))
	# Внутренние косяки, свод и дно доходят до отдельной задней стенки.
	for i in range(1, profile.size()):
		var a := profile[i - 1]
		var b := profile[i]
		_face([_at(a, 0), _at(b, 0), _at(b, -DEPTH), _at(a, -DEPTH)],
				_at((b - a).orthogonal(), 0))
	var left := profile[0]
	var right := profile[-1]
	_face([_at(left, 0), _at(right, 0), _at(right, -DEPTH), _at(left, -DEPTH)], Vector3.UP)
	for i in STONES:
		var a := arch_point(i)
		var b := arch_point(i + 1)
		var outer_a := a + (a - Vector2(0, SPRING)).normalized() * RIM
		var outer_b := b + (b - Vector2(0, SPRING)).normalized() * RIM
		var key := i == STONES / 2
		var corners := PackedVector2Array([a.lerp(b, 0.022), b.lerp(a, 0.022),
				outer_b.lerp(outer_a, 0.022), outer_a.lerp(outer_b, 0.022)])
		_stone(corners, 0.13 if key else 0.09)
	for side: float in [-1, 1]:
		for row in 6:
			var low := lerpf(BED, SPRING, row / 6.0) + 0.008
			var high := lerpf(BED, SPRING, (row + 1) / 6.0) - 0.008
			var inside := side * RADIUS
			var outside := side * (RADIUS + RIM)
			_stone([Vector2(inside, low), Vector2(outside, low),
					Vector2(outside, high), Vector2(inside, high)], 0.09)
