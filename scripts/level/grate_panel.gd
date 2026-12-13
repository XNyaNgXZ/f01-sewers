@tool
extends RefCounted
## Железная решётка. Рисунок и физические полосы привязаны к одной сетке.

const MATERIAL := preload("res://white.tres")
const HALF_DEPTH := 0.035

## Замок и обод изображены прямо на полотне створки.
var has_rim := false
var cell: Vector2
var origin: Vector2
var contours: Array[PackedVector2Array] = []


func _init(pitch := Vector2(0.52, 0.58), grid_origin := Vector2.ZERO) -> void:
	cell = pitch
	origin = grid_origin


static func rectangle(box: Rect2) -> PackedVector2Array:
	return PackedVector2Array([box.position, Vector2(box.end.x, box.position.y),
			box.end, Vector2(box.position.x, box.end.y)])


func set_leaf(bounds: Rect2, crown := PackedVector2Array()) -> void:
	has_rim = true
	var outline := PackedVector2Array()
	var corners := rectangle(bounds)
	if not crown.is_empty():
		var bevel := 0.03
		outline.append_array([corners[0] + Vector2.DOWN * bevel, corners[0] + Vector2.RIGHT * bevel,
				corners[1] + Vector2.LEFT * bevel, corners[1] + Vector2.DOWN * bevel])
		outline.append_array(crown)
		contours.append(outline)
		return
	var radius := 0.17
	for i in 4:
		var center := corners[i]
		center += (bounds.get_center() - center).sign() * radius
		for j in 7:
			var angle := PI + (i + j / 6.0) * PI / 2
			outline.append(center + Vector2.from_angle(angle) * radius)
	contours.append(outline)


func build_mesh(target: ArrayMesh = null, plane_z := 0.0) -> ArrayMesh:
	# Те же объёмные прутья образуют сетку и её коллизию.
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(MATERIAL)
	var faces := fixed_shape().get_faces()
	for i in range(0, faces.size(), 3):
		var normal := (faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i]).normalized()
		for j in 3:
			surface.set_normal(normal)
			surface.add_vertex(faces[i + j] + Vector3.BACK * plane_z)
	surface.index()
	return surface.commit(target)


func _strips() -> Array[PackedVector2Array]:
	var result: Array[PackedVector2Array] = []
	for polygon in contours:
		var box := Rect2(polygon[0], Vector2.ZERO)
		for p in polygon:
			box = box.expand(p)
		if has_rim:
			for i in polygon.size():
				var a := polygon[i]
				var b := polygon[(i + 1) % polygon.size()]
				var inset := -a.direction_to(b).orthogonal() * 0.09
				var rim := PackedVector2Array([a, b, b + inset, a + inset])
				result.append_array(Geometry2D.intersect_polygons(polygon, rim))
		for axis in 2:
			var first := floori((box.position[axis] - origin[axis]) / cell[axis])
			var last := ceili((box.end[axis] - origin[axis]) / cell[axis])
			for i in range(first, last + 1):
				var half_width := 5.0 / 32 if axis == 0 else (7.0 if i % 4 == 0 else 5.0) / 36
				half_width *= cell[axis]
				var band := box.grow(0.001)
				band.position[axis] = origin[axis] + i * cell[axis] - half_width
				band.size[axis] = 2 * half_width
				result.append_array(Geometry2D.intersect_polygons(polygon, rectangle(band)))
	return result


func fixed_shape() -> ConcavePolygonShape3D:
	var faces := PackedVector3Array()
	for strip in _strips():
		if Geometry2D.is_polygon_clockwise(strip):
			strip.reverse()
		var triangles := Geometry2D.triangulate_polygon(strip)
		for j in triangles:
			var p := strip[j]
			faces.append(Vector3(p.x, p.y, -HALF_DEPTH))
		for j in range(triangles.size() - 1, -1, -1):
			var p := strip[triangles[j]]
			faces.append(Vector3(p.x, p.y, HALF_DEPTH))
		for i in strip.size():
			var a := strip[i]
			var b := strip[(i + 1) % strip.size()]
			var low := Vector3(a.x, a.y, -HALF_DEPTH)
			var next := Vector3(b.x, b.y, -HALF_DEPTH)
			var depth := Vector3.BACK * (2 * HALF_DEPTH)
			faces.append_array([low, low + depth, next + depth, low, next + depth, next])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	return shape


func add_fixed_body(panel: MeshInstance3D) -> void:
	var body := StaticBody3D.new()
	body.name = "Bars"
	body.set_meta(&"surface", "metal")
	var collider := CollisionShape3D.new()
	collider.name = "Shape"
	collider.shape = fixed_shape()
	body.add_child(collider)
	panel.add_child(body)
