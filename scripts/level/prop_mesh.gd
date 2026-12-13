@tool
extends RefCounted
## Сборка сетки предмета кодом: ящики, цилиндры, четырёхугольники и камни.
##
## Части собираются по материалам: у каждого материала своя поверхность сетки.
## Большие грани режутся на ячейки не крупнее GRID_STEP: свет по вершинам PS1
## ложится по ним плавно, как на гранях уровня.
## Лицевая сторона в Godot обходится по часовой стрелке, если смотреть со стороны
## нормали, порядок вершин подбирается по нормали автоматически.

const GRID_STEP := 0.5

var _parts: Dictionary = {}
## Все вершины сетки (для выпуклой коллизии и проверок).
var points := PackedVector3Array()


class Part:
	extends RefCounted
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()


func part(material_name: String) -> Part:
	if not _parts.has(material_name):
		_parts[material_name] = Part.new()
	return _parts[material_name]


func is_empty() -> bool:
	return _parts.is_empty()


## Треугольник с нормалями в вершинах. Порядок обхода выбирается по средней нормали.
func add_triangle(material_name: String, a: Vector3, b: Vector3, c: Vector3,
		na: Vector3, nb: Vector3, nc: Vector3) -> void:
	var p := part(material_name)
	var base := p.vertices.size()
	p.vertices.append_array([a, b, c])
	p.normals.append_array([na, nb, nc])
	points.append_array([a, b, c])
	if (b - a).cross(c - a).dot(na + nb + nc) < 0.0:
		p.indices.append_array([base, base + 1, base + 2])
	else:
		p.indices.append_array([base, base + 2, base + 1])


## Плоский треугольник: нормаль по стороне facing (если ноль, лицевая сторона та,
## с которой a, b, c идут по часовой стрелке). Большой треугольник режется на
## n x n одинаковых треугольников со стороной не длиннее GRID_STEP.
func add_flat_triangle(material_name: String, a: Vector3, b: Vector3, c: Vector3,
		facing := Vector3.ZERO, double_sided := false) -> void:
	var n := (b - a).cross(c - a).normalized()
	if facing == Vector3.ZERO:
		n = -n
	elif n.dot(facing) < 0.0:
		n = -n
	var longest := maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a)))
	var k := maxi(1, ceili(longest / GRID_STEP - 0.01))
	var u := (b - a) / k
	var v := (c - a) / k
	for i in k:
		for j in k - i:
			var p0 := a + u * i + v * j
			_flat(material_name, p0, p0 + u, p0 + v, n, double_sided)
			if j < k - i - 1:
				_flat(material_name, p0 + u, p0 + u + v, p0 + v, n, double_sided)


func _flat(material_name: String, a: Vector3, b: Vector3, c: Vector3, n: Vector3, double_sided: bool) -> void:
	add_triangle(material_name, a, b, c, n, n, n)
	if double_sided:
		add_triangle(material_name, a, b, c, -n, -n, -n)


## Четырёхугольник p0, p1, p2, p3 (по кругу) с нормалью normal, разрезанный на ячейки
## не крупнее GRID_STEP. double_sided добавляет обратную сторону.
func add_quad(material_name: String, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3,
		normal: Vector3, double_sided := false) -> void:
	var nu := maxi(1, ceili(maxf(p0.distance_to(p1), p3.distance_to(p2)) / GRID_STEP - 0.01))
	var nv := maxi(1, ceili(maxf(p0.distance_to(p3), p1.distance_to(p2)) / GRID_STEP - 0.01))
	for i in nu:
		for j in nv:
			var q00 := _bilinear(p0, p1, p2, p3, float(i) / nu, float(j) / nv)
			var q10 := _bilinear(p0, p1, p2, p3, float(i + 1) / nu, float(j) / nv)
			var q11 := _bilinear(p0, p1, p2, p3, float(i + 1) / nu, float(j + 1) / nv)
			var q01 := _bilinear(p0, p1, p2, p3, float(i) / nu, float(j + 1) / nv)
			add_triangle(material_name, q00, q10, q11, normal, normal, normal)
			add_triangle(material_name, q00, q11, q01, normal, normal, normal)
			if double_sided:
				add_triangle(material_name, q00, q10, q11, -normal, -normal, -normal)
				add_triangle(material_name, q00, q11, q01, -normal, -normal, -normal)


static func _bilinear(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, u: float, v: float) -> Vector3:
	return p0.lerp(p1, u).lerp(p3.lerp(p2, u), v)


## Ящик: центр, размеры и поворот.
func add_box(material_name: String, center: Vector3, size: Vector3, basis := Basis.IDENTITY) -> void:
	var h := size * 0.5
	for axis in 3:
		for sign_value in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[axis] = sign_value
			var u := Vector3.ZERO
			var v := Vector3.ZERO
			u[(axis + 1) % 3] = h[(axis + 1) % 3]
			v[(axis + 2) % 3] = h[(axis + 2) % 3]
			var c := n * h[axis]
			add_quad(material_name,
				center + basis * (c - u - v), center + basis * (c + u - v),
				center + basis * (c + u + v), center + basis * (c - u + v),
				(basis * n).normalized())


## Цилиндр (или усечённый конус) от точки a до точки b, радиусы ra и rb.
## Боковые нормали гладкие. cap_material: материал торцов (пусто: без торцов).
## ring_step: шаг колец вдоль оси, метры.
func add_cylinder(material_name: String, a: Vector3, b: Vector3, ra: float, rb: float, sides: int,
		cap_material := "", ring_step := GRID_STEP, twist := 0.0) -> void:
	var axis := b - a
	var length := axis.length()
	if length < 0.0001:
		return
	var dir := axis / length
	var u := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	var v := dir.cross(u).normalized()
	var rings := maxi(1, ceili(length / ring_step - 0.01))
	var slope := (ra - rb) / length
	for i in rings:
		var t0 := float(i) / rings
		var t1 := float(i + 1) / rings
		var r0 := lerpf(ra, rb, t0)
		var r1 := lerpf(ra, rb, t1)
		for j in sides:
			var a0 := TAU * j / sides + twist
			var a1 := TAU * (j + 1) / sides + twist
			var d00 := u * cos(a0) + v * sin(a0)
			var d01 := u * cos(a1) + v * sin(a1)
			var n0 := (d00 + dir * slope).normalized()
			var n1 := (d01 + dir * slope).normalized()
			var p00 := a + axis * t0 + d00 * r0
			var p01 := a + axis * t0 + d01 * r0
			var p10 := a + axis * t1 + d00 * r1
			var p11 := a + axis * t1 + d01 * r1
			add_triangle(material_name, p00, p01, p11, n0, n1, n1)
			add_triangle(material_name, p00, p11, p10, n0, n1, n0)
	if cap_material.is_empty():
		return
	for end in [[a, ra, -dir], [b, rb, dir]]:
		var center: Vector3 = end[0]
		var radius: float = end[1]
		var n: Vector3 = end[2]
		if radius < 0.005:
			continue
		for j in sides:
			var a0 := TAU * j / sides + twist
			var a1 := TAU * (j + 1) / sides + twist
			add_triangle(cap_material, center, center + (u * cos(a0) + v * sin(a0)) * radius,
				center + (u * cos(a1) + v * sin(a1)) * radius, n, n, n)


## Камень: искажённая сфера с плоскими гранями. radii: полуоси, низ срезан плоско
## на высоте flat_bottom (доля полуоси y ниже центра), чтобы камень лежал на земле.
func add_rock(material_name: String, center: Vector3, radii: Vector3, seed_value: int,
		rings := 4, segments := 7, roughness := 0.22, flat_bottom := 0.55) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var grid: Array[PackedVector3Array] = []
	var twist := rng.randf() * TAU
	for i in rings + 1:
		var row := PackedVector3Array()
		var lat := PI * float(i) / rings - PI * 0.5
		for j in segments:
			var lon := TAU * float(j) / segments + twist + (rng.randf() - 0.5) * 0.35
			var k := 1.0 + (rng.randf() - 0.5) * 2.0 * roughness
			if i == 0 or i == rings:
				k = 1.0
			var p := Vector3(cos(lat) * cos(lon) * radii.x, sin(lat) * radii.y, cos(lat) * sin(lon) * radii.z) * k
			p.y = maxf(p.y, -radii.y * flat_bottom)
			row.append(center + p)
		grid.append(row)
	for i in rings:
		for j in segments:
			var j1 := (j + 1) % segments
			var q00 := grid[i][j]
			var q01 := grid[i][j1]
			var q10 := grid[i + 1][j]
			var q11 := grid[i + 1][j1]
			for tri in [[q00, q01, q11], [q00, q11, q10]]:
				var t0: Vector3 = tri[0]
				var t1: Vector3 = tri[1]
				var t2: Vector3 = tri[2]
				if t0.distance_squared_to(t1) < 1e-8 or t1.distance_squared_to(t2) < 1e-8 \
						or t0.distance_squared_to(t2) < 1e-8:
					continue
				var outward := (t0 + t1 + t2) / 3.0 - center
				add_flat_triangle(material_name, t0, t1, t2, outward)


## Готовая сетка. material_lookup: функция, которая по имени материала даёт Material.
func build(material_lookup: Callable, vertex_color := Color.WHITE, map_uv := Callable()) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var names := _parts.keys()
	names.sort()
	for material_name: String in names:
		var p: Part = _parts[material_name]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = p.vertices
		arrays[Mesh.ARRAY_NORMAL] = p.normals
		arrays[Mesh.ARRAY_INDEX] = p.indices
		if map_uv.is_valid():
			var uv := PackedVector2Array()
			uv.resize(p.vertices.size())
			for i in uv.size():
				uv[i] = map_uv.call(material_name, p.vertices[i], p.normals[i])
			arrays[Mesh.ARRAY_TEX_UV] = uv
		if vertex_color != Color.WHITE:
			var colors := PackedColorArray()
			colors.resize(p.vertices.size())
			colors.fill(vertex_color)
			arrays[Mesh.ARRAY_COLOR] = colors
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var surface := mesh.get_surface_count() - 1
		mesh.surface_set_name(surface, material_name)
		mesh.surface_set_material(surface, material_lookup.call(material_name) as Material)
	return mesh


## Число треугольников по всем материалам.
func triangle_count() -> int:
	var total := 0
	for p: Part in _parts.values():
		total += p.indices.size() / 3
	return total
