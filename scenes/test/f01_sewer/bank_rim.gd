@tool
extends RefCounted
## Один ряд кирпича вдоль обрыва временного макета F01.

const COPING_MATERIAL := preload("res://white.tres")

const LENGTH := 0.58
const BANK_WIDTH := 0.29
const OVERHANG := 0.045
const JOINT := 0.023
const BEVEL := 0.03
const TOP := 0.052
const BASE := -0.19

var _next: Dictionary[Vector2, Vector2] = {}
var _previous: Dictionary[Vector2, Vector2] = {}
class Cell:
	var straight: Array[Transform3D] = []
	var ends := SurfaceTool.new()
	var has_ends := false

	func _init() -> void:
		ends.begin(Mesh.PRIMITIVE_TRIANGLES)
		ends.set_material(COPING_MATERIAL)

var _cells: Dictionary[Vector2i, Cell] = {}


func add_edge(a: Vector2, b: Vector2) -> void:
	_next[a] = b
	_previous[b] = a


func build(cell_size: float) -> Node3D:
	var runs: Dictionary[Vector2, Vector2] = {}
	var arrivals: Dictionary[Vector2, Vector2] = {}
	for start in _next:
		var end := _next[start]
		var direction := start.direction_to(end)
		if _previous.has(start) and _previous[start].direction_to(start).dot(direction) > 0.99999:
			continue
		while _next.has(end):
			if direction.dot(end.direction_to(_next[end])) < 0.99999:
				break
			end = _next[end]
		runs[start] = end
		arrivals[end] = start
	for a in runs:
		var b := runs[a]
		_row(a, b, _miter(arrivals.get(a, a), a, b), _miter(a, b, runs.get(b, b)), cell_size)

	var node := Node3D.new()
	node.name = "ChannelCoping"
	var template := SurfaceTool.new()
	template.begin(Mesh.PRIMITIVE_TRIANGLES)
	template.set_material(COPING_MATERIAL)
	_stone(template, Vector2.ZERO, Vector2.RIGHT * LENGTH, Vector2.UP, Vector2.UP)
	template.index()
	var brick_mesh := template.commit()
	for cell in _cells.values():
		if cell.has_ends:
			cell.ends.index()
			var corners := MeshInstance3D.new()
			corners.mesh = cell.ends.commit()
			node.add_child(corners)
		if cell.straight.is_empty():
			continue
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = brick_mesh
		batch.instance_count = cell.straight.size()
		for i in cell.straight.size():
			batch.set_instance_transform(i, cell.straight[i])
		var bricks := MultiMeshInstance3D.new()
		bricks.multimesh = batch
		node.add_child(bricks)
	return node


## Оба ряда делят один угловой шов. На узком уступе сужаем камень,
## чтобы задние кромки соседних швов не пересекались.
func _miter(a: Vector2, joint: Vector2, b: Vector2) -> Vector2:
	var before := a.direction_to(joint)
	var after := joint.direction_to(b)
	if a == joint:
		return after.orthogonal()
	if b == joint:
		return before.orthogonal()
	var miter := (before + after).orthogonal() / (1.0 + before.dot(after))
	var reach := BANK_WIDTH * absf(miter.dot(after))
	var limit := minf(LENGTH * 0.65, minf(a.distance_to(joint), joint.distance_to(b)) * 0.24)
	return miter * minf(1.0, limit / maxf(reach, 0.00001))


func _row(a: Vector2, b: Vector2, start_joint: Vector2, end_joint: Vector2, cell_size: float) -> void:
	var direction := a.direction_to(b)
	var distance := a.distance_to(b)
	var count := maxi(1, roundi(distance / LENGTH))
	var spacing := distance / count
	var water := direction.orthogonal()
	var start := a
	for i in count:
		var end := b
		if i + 1 < count:
			var joint_offset := sin(a.x + a.y + i * 2.4) * 0.07
			end = a + direction * spacing * (i + 1 + joint_offset)
		var gap := direction * minf(JOINT, start.distance_to(end) * 0.15) * 0.5
		var p := start + gap
		var q := end - gap
		var first := start_joint if i == 0 else water
		var last := end_joint if i == count - 1 else water
		var key := Vector2i(((p + q) / (2.0 * cell_size)).floor())
		if not _cells.has(key):
			_cells[key] = Cell.new()
		var cell := _cells[key]
		if not first.is_equal_approx(water) or not last.is_equal_approx(water):
			cell.has_ends = true
			_stone(cell.ends, p, q, first, last)
		else:
			var basis := Basis(_at(direction, 0) * (p.distance_to(q) / LENGTH), Vector3.UP, _at(-water, 0))
			cell.straight.append(Transform3D(basis, _at(p, 0)))
		start = end


func _at(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


func _stone(tool: SurfaceTool, a: Vector2, b: Vector2, first: Vector2, last: Vector2) -> void:
	var outline := _clip_corners([a + first * OVERHANG, b + last * OVERHANG,
			b - last * BANK_WIDTH, a - first * BANK_WIDTH], BEVEL)
	var inset := a.direction_to(b) * minf(BEVEL, a.distance_to(b) * 0.2)
	var cap := _clip_corners([a + inset + first * (OVERHANG - BEVEL), b - inset + last * (OVERHANG - BEVEL),
			b - inset - last * (BANK_WIDTH - BEVEL), a + inset - first * (BANK_WIDTH - BEVEL)], BEVEL * 0.5)
	for i in outline.size():
		var j := (i + 1) % outline.size()
		var shoulder_a := _at(outline[i], TOP - BEVEL)
		var shoulder_b := _at(outline[j], TOP - BEVEL)
		_quad(tool, _at(outline[i], BASE), _at(outline[j], BASE), shoulder_b, shoulder_a)
		_quad(tool, shoulder_a, shoulder_b, _at(cap[j], TOP), _at(cap[i], TOP))
	tool.set_normal(Vector3.UP)
	for index in Geometry2D.triangulate_polygon(cap):
		tool.add_vertex(_at(cap[index], TOP))
	tool.set_normal(Vector3.DOWN)
	var bottom := Geometry2D.triangulate_polygon(outline)
	bottom.reverse()
	for index in bottom:
		tool.add_vertex(_at(outline[index], BASE))


func _clip_corners(rect: PackedVector2Array, cut: float) -> PackedVector2Array:
	var ring := PackedVector2Array()
	for i in rect.size():
		var a := rect[i]
		var b := rect[(i + 1) % rect.size()]
		var bevel := a.direction_to(b) * minf(cut, a.distance_to(b) * 0.25)
		ring.append(a + bevel)
		ring.append(b - bevel)
	return ring


func _quad(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var normal := (c - a).cross(b - a).normalized()
	for p: Vector3 in [a, b, c, a, c, d]:
		tool.set_normal(normal)
		tool.add_vertex(p)
