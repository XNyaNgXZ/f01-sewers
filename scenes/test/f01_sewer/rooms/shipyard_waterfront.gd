@tool
extends MeshInstance3D
## Берега, мост и дома за решёткой временной верфи. Начало координат у арки.

const BANKS := [
	[Vector2(-32, 38), Vector2(-24, 41), Vector2(-15, 50), Vector2(-7, 64),
		Vector2(-5, 66), Vector2(-5, 79), Vector2(-32, 79)],
	[Vector2(32, 51), Vector2(21, 56), Vector2(13, 61), Vector2(6, 65),
		Vector2(6, 79), Vector2(32, 79)]]
const BRIDGE := Rect2(-7, 67, 15, 2.4)
# Контуры домов заданы от левого ближнего угла в метрах.
const HOUSES := [
	Rect2(-30, 46, 5.2, 6.5), Rect2(-24, 51, 4.4, 6.2), Rect2(-18.5, 57, 4.6, 5.8),
	Rect2(-14, 64, 4.1, 5.7), Rect2(-11, 71, 4.2, 5.8), Rect2(-24, 66, 5.4, 7),
	Rect2(9.4, 69.6, 4.6, 6), Rect2(15, 65.2, 5, 6.5), Rect2(21, 62.2, 4.4, 6),
	Rect2(26.4, 59.2, 4.7, 5.8), Rect2(19.1, 71, 5, 6.8)]
const WALLS := ["#666775", "#555e74", "#716b78", "#62697a"]
const ROOFS := ["#393f55", "#494658", "#475064"]
var surface := SurfaceTool.new()

func _ready() -> void:
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for bank: Array in BANKS:
		_solid(PackedVector2Array(bank), -1.72, -0.13, Color("#454e64"), Color("#8a8490"))
	for i in HOUSES.size():
		_house(HOUSES[i], i)
	_bridge()
	# Уцелевшие сваи связывают сухой док с открытой водой.
	for at: Vector2 in [Vector2(-5.8, 5.9), Vector2(-6.2, 8.4), Vector2(-6.65, 10.9),
			Vector2(5.7, 7.4), Vector2(6.3, 11.0)]:
		var height := -0.62 + fposmod(at.x, 0.55)
		_solid(_corners(Rect2(at, Vector2(0.27, 0.29))), -1.65, height,
				Color("#3e444b"), Color("#777677"))
	for point: Vector2 in [Vector2(-23, 43.8), Vector2(-15.5, 52.4), Vector2(-8.3, 64.8),
			Vector2(7.8, 66), Vector2(17, 59.7), Vector2(29, 54.2)]:
		_lamp(point)
	var rng := RandomNumberGenerator.new()
	rng.seed = 164
	for center: Vector2 in [Vector2(-3.9, 0.85), Vector2(3.85, 1.1), Vector2(4.7, 2.2),
			Vector2(-5.5, 2.7)]:
		_reeds(center, rng)
	# На каждом берегу свои заросли и свободные виды между ними.
	_riverside_patch(0, 0, 0.42, 2.8, 4, 6, 2, rng)
	_riverside_patch(0, 2, 0.26, 2.1, 2, 3, 0, rng)
	_riverside_patch(0, 2, 0.88, 0.8, 0, 1, 3, rng)
	_riverside_patch(1, 0, 0.34, 3.2, 5, 4, 1, rng)
	_riverside_patch(1, 1, 0.78, 1.3, 0, 4, 4, rng)
	_riverside_patch(1, 2, 0.64, 1.4, 2, 1, 0, rng)
	surface.set_material(preload("res://white.tres"))
	surface.index()
	mesh = surface.commit()
	surface.clear()

func _riverside_patch(bank: int, edge: int, station: float, spread: float, trees: int,
		shrubs: int, reeds: int, rng: RandomNumberGenerator) -> void:
	var a: Vector2 = BANKS[bank][edge]
	var b: Vector2 = BANKS[bank][edge + 1]
	var shore := a.lerp(b, station)
	var along := a.direction_to(b)
	var inland := Vector2(-along.y, along.x) if bank == 0 else Vector2(along.y, -along.x)
	for i in trees:
		var at := shore + along * rng.randf_range(-spread, spread) + inland * rng.randf_range(1.0, 3.4)
		_tree(at, rng.randf_range(0.65, 1.35), rng.randf_range(0.8, 1.55))
	for i in shrubs:
		var at := shore + along * rng.randf_range(-spread, spread) + inland * rng.randf_range(0.45, 1.75)
		_shrub(at, -0.13, rng.randf_range(0.38, 1.05), rng)
	for i in reeds:
		var at := shore + along * rng.randf_range(-spread, spread) - inland * rng.randf_range(0.45, 1.2)
		_reeds(at, rng, rng.randi_range(5, 13), rng.randf_range(1.25, 2.1))

func _face(points: PackedVector3Array, color: Color) -> void:
	for i in range(1, points.size() - 1):
		for point: Vector3 in [points[0], points[i], points[i + 1]]:
			surface.set_color(color)
			surface.add_vertex(point)

func _at(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)

func _corners(rect: Rect2) -> PackedVector2Array:
	return PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y),
			rect.end, Vector2(rect.position.x, rect.end.y)])

func _solid(outline: PackedVector2Array, bottom: float, top: float, wall: Color, cap: Color) -> void:
	var indices := Geometry2D.triangulate_polygon(outline)
	for i in range(0, indices.size(), 3):
		_face([_at(outline[indices[i]], top), _at(outline[indices[i + 1]], top),
				_at(outline[indices[i + 2]], top)], cap)
	for i in outline.size():
		var a := outline[i]
		var b := outline[(i + 1) % outline.size()]
		var shade := absf(a.direction_to(b).y) * 0.22
		_face([_at(a, bottom), _at(b, bottom), _at(b, top), _at(a, top)], wall.darkened(shade))

func _house(base: Rect2, index: int) -> void:
	var a := base.position
	var b := base.end
	var x := base.get_center().x
	var eaves := 2.6 + (index * 7 % 5) * 0.34
	var peak := eaves + base.size.x * 0.57
	var wall := Color(WALLS[index % WALLS.size()])
	var slate := Color(ROOFS[index % ROOFS.size()])
	_solid(_corners(base), -0.13, eaves, wall, slate)
	for z: float in [a.y, b.y]:
		_face([Vector3(a.x, eaves, z), Vector3(b.x, eaves, z), Vector3(x, peak, z)], wall)
	for side: int in [-1, 1]:
		var lip := x + side * (base.size.x * 0.5 + 0.22)
		_face([Vector3(lip, eaves - 0.09, a.y - 0.24), Vector3(x, peak + 0.12, a.y - 0.24),
				Vector3(x, peak + 0.12, b.y + 0.24), Vector3(lip, eaves - 0.09, b.y + 0.24)],
				slate.lightened(0.07) if side < 0 else slate)
	_solid(_corners(Rect2(x - 1.1, b.y - 1.8, 0.53, 0.67)), eaves, peak + 0.45, Color("#545365"), slate)
	for j in 3:
		var left := x + (j - 1) * base.size.x * 0.26 - 0.26
		var z := a.y - 0.015
		var lamp := Color("#f1c78a") if (index * 3 + j * 5) % 7 < 3 else Color("#353d50")
		_face([Vector3(left, eaves - 1.6, z), Vector3(left + 0.5, eaves - 1.6, z),
				Vector3(left + 0.5, eaves - 0.73, z), Vector3(left, eaves - 0.73, z)], lamp)
	_face([Vector3(x - 0.24, eaves + 0.24, a.y - 0.02), Vector3(x + 0.24, eaves + 0.24, a.y - 0.02),
			Vector3(x + 0.24, eaves + 0.88, a.y - 0.02), Vector3(x - 0.24, eaves + 0.88, a.y - 0.02)], Color("#444758"))

func _bridge() -> void:
	var stone := Color("#66677b")
	var span := BRIDGE.size.x / 3.0
	var pier_width := 0.48
	for arch in 3:
		var start := BRIDGE.position.x + span * arch
		var pier := Rect2(start, BRIDGE.position.y, pier_width, BRIDGE.size.y)
		_solid(_corners(pier), -1.72, 1.06, stone, stone)
		var spring := start + pier_width
		var opening := span - pier_width
		for i in 9:
			var angle_a := PI * i / 9.0
			var angle_b := PI * (i + 1) / 9.0
			var a := Vector2(spring + opening * (1.0 - cos(angle_a)) * 0.5, -1.65 + 2.36 * sin(angle_a))
			var b := Vector2(spring + opening * (1.0 - cos(angle_b)) * 0.5, -1.65 + 2.36 * sin(angle_b))
			for z: float in [BRIDGE.position.y, BRIDGE.end.y]:
				_face([Vector3(a.x, a.y, z), Vector3(b.x, b.y, z), Vector3(b.x, 1.06, z), Vector3(a.x, 1.06, z)], stone)
			_face([Vector3(a.x, a.y, BRIDGE.position.y), Vector3(b.x, b.y, BRIDGE.position.y),
					Vector3(b.x, b.y, BRIDGE.end.y), Vector3(a.x, a.y, BRIDGE.end.y)], stone.darkened(0.28))
	_solid(_corners(BRIDGE), 1.06, 1.23, Color("#a8a0a0"), stone)

func _lamp(point: Vector2) -> void:
	_solid(_corners(Rect2(point - Vector2.ONE * 0.08, Vector2.ONE * 0.16)), -0.13, 1.85,
			Color("#34394c"), Color("#65647a"))
	_solid(_corners(Rect2(point - Vector2.ONE * 0.17, Vector2.ONE * 0.34)), 1.85, 2.26,
			Color("#ffd79a"), Color("#6e6770"))

func _tree(point: Vector2, height: float, breadth: float) -> void:
	var trunk := Color("#444454")
	_solid(_corners(Rect2(point - Vector2.ONE * 0.16, Vector2.ONE * 0.32)), -0.13, 1.9 * height, trunk, trunk)
	# Вытянутая крона с неровными гранями напоминает тополь у воды.
	var top := 3.9 + fposmod(point.x, 1.5)
	for i in 7:
		var a := point + Vector2.from_angle(TAU * i/7.0) * 0.91 * breadth
		var b := point + Vector2.from_angle(TAU * (i + 1)/7.0) * 0.91 * breadth
		var green := Color("#526464").darkened(0.045 * (i % 4))
		_face([_at(point, 1.23 * height), _at(a, 2.65 * height), _at(b, 2.65 * height)], green.darkened(0.12))
		_face([_at(a, 2.65 * height), _at(point + Vector2(0.16, 0.04), top * height), _at(b, 2.65 * height)], green)

func _shrub(center: Vector2, ground: float, size: float, rng: RandomNumberGenerator) -> void:
	for crown in 2:
		var at := center + Vector2(crown * size * 0.65, 0)
		var radius := size * rng.randf_range(0.78, 1.0)
		var tip := _at(at + Vector2(0.12, -0.04) * radius, ground + radius * 1.35)
		var ring := PackedVector2Array()
		for i in 6:
			ring.append(at + Vector2.from_angle(i * TAU / 6 + crown) * radius * rng.randf_range(0.8, 1.0))
		for i in 6:
			var a := _at(ring[i], ground + radius * 0.4)
			var b := _at(ring[(i + 1) % 6], a.y)
			var green := Color("#50684f").darkened(rng.randf_range(0.0, 0.24))
			_face([a, tip, b], green)
			_face([a, b, _at(at, ground)], green.darkened(0.22))

func _reeds(center: Vector2, rng: RandomNumberGenerator, count := 29, width_scale := 1.0) -> void:
	for i in count:
		var root := center + Vector2(rng.randf_range(-0.55, 0.55), rng.randf_range(-0.29, 0.29))
		var h := rng.randf_range(0.38, 1.04)
		var foot := _at(root, -1.57)
		var bend := foot + Vector3(rng.randf_range(-0.15, 0.15), h * 0.62, 0.05)
		var blade := Vector3(rng.randf_range(0.023, 0.045) * width_scale, 0, 0)
		var green := Color("#647353").darkened(rng.randf_range(0.0, 0.30))
		_face([foot - blade, bend - blade, bend + blade, foot + blade], green)
		_face([bend - blade, bend + blade, bend + Vector3((bend.x - foot.x) * 1.7, h * 0.38, 0.06)], green.lightened(0.08))
