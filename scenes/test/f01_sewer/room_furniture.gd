@tool
extends RefCounted
## Обстановка F01. Зерно каждой комнаты независимо от ключей и геометрии уровня.

const Plan := preload("plan.gd")
const Shell := preload("shell.gd")
const Network := preload("network.gd")
const Desk := preload("res://scenes/props/sewer/furniture/clerks_desk.tscn")
const Table := preload("res://scenes/props/sewer/furniture/trestle_table.tscn")
const Chair := preload("res://scenes/props/sewer/furniture/slat_chair.tscn")
const WorkChair := preload("res://scenes/props/sewer/furniture/work_chair.tscn")
const Bench := preload("res://scenes/props/sewer/furniture/chapel_bench.tscn")
const Shelf := preload("res://scenes/props/sewer/furniture/open_shelf.tscn")
const Cupboard := preload("res://scenes/props/sewer/furniture/two_door_cupboard.tscn")
const Drawers := preload("res://scenes/props/sewer/furniture/drawer_chest.tscn")
const Candle := preload("res://scenes/props/sewer/furniture/tallow_light.tscn")
const STORAGE := [Shelf, Cupboard, Drawers]
const FURNITURE_GROUPS := [&"desk", &"storage", &"dining"]
const ROOM_EMPTY_CHANCE := 0.06
const CARGO_EMPTY_CHANCE := 0.30
# Локальная ось +Z направлена от стены в комнату. В габарит входят и сиденья.
const DESK_BOUNDS := AABB(Vector3(-0.63, 0.01, -0.31), Vector3(1.26, 1.1, 1.52))
const STORAGE_BOUNDS := AABB(Vector3(-0.68, 0.01, -0.28), Vector3(1.36, 1.8, 0.58))
const DINING_BOUNDS := AABB(Vector3(-1.22, 0.01, -0.48), Vector3(2.44, 1.1, 1.73))
const CENTER_DINING_BOUNDS := AABB(Vector3(-1.22, 0.01, -1.25), Vector3(2.44, 1.1, 2.50))
# В этот радиус помещается и повёрнутый ящик, и бочка.
const CARGO_RADIUS := 0.42
const ROUTE_CARGO_MAX := 26
const ROUTE_CARGO_SPACING := 7.0
const ROUTE_EDGE_OFFSET := 0.98
const ROUTE_CLEARANCE := 0.76
const ROUTE_AREA_IDS := ["Passage", "Landing", "BranchSteps", "PrisonEntry", "CanalApproach",
		"CanalGallery", "CanalCorner"]

var cargo_factory := preload("cargo.gd").new()
var rng := RandomNumberGenerator.new()


func populate(root: Node3D, shell: Shell, reserved: Array[AABB]) -> void:
	var plan := shell.plan
	for torch: Node3D in root.get_node("Torches").get_children():
		reserved.append(AABB(torch.position - Vector3(0.65, 1.0, 0.65), Vector3(1.3, 2.0, 1.3)))
	for at: Vector3 in plan.marks.values():
		reserved.append(AABB(at - Vector3(1.4, 0.1, 1.4), Vector3(2.8, 2.1, 2.8)))
	reserved.append_array(shell.recess_bounds)

	# Оставляем свободными и входы без дверной рамы.
	for area in plan.areas:
		if area.id in ["SideDoor", "SideLink", "PrisonEntry", "LandmarkEntry", "PipeReturn"]:
			var entry := area.bounds.grow(1.7)
			reserved.append(AABB(Vector3(entry.position.x, area.base, entry.position.y),
					Vector3(entry.size.x, 2.1, entry.size.y)))

	var furnishings := Node3D.new()
	furnishings.name = "RoomFurniture"
	root.add_child(furnishings)
	for area in plan.areas:
		if not area.ordinary_room:
			continue
		if _use_room(plan.seed_value, "%s/%s" % [area.id, area.bounds.position], ROOM_EMPTY_CHANCE):
			_furnish_room(furnishings, area, shell, reserved)
	_populate_route_cargo(root, shell, reserved)


## Расставляет переносимый реквизит на берегах русла и в сухих переходах.
## Путь берётся из тех же ломаных, по которым ходит игрок, поэтому новая
## раскладка не перекрывает проходы и не появляется в уникальных комнатах.
func _populate_route_cargo(root: Node3D, shell: Shell, reserved: Array[AABB]) -> void:
	var cargo_root := Node3D.new()
	cargo_root.name = "RouteCargo"
	root.add_child(cargo_root)
	var paths: Array[Dictionary] = []
	for edge: Vector2i in shell.plan.walks:
		var canal: bool = shell.plan.network.edges.get(edge, Network.DRY) == Network.CANAL
		paths.append({"edge": edge, "path": shell.plan.walks[edge], "canal": canal})
		if shell.plan.opposite_banks.has(edge):
			paths.append({"edge": edge, "path": shell.plan.opposite_banks[edge], "canal": true})
	rng.seed = hash([shell.plan.seed_value, "route_cargo"])
	var placed: Array[Vector2] = []
	for route: Dictionary in paths:
		var path: PackedVector3Array = route.path
		for i in range(1, path.size()):
			if cargo_root.get_child_count() >= ROUTE_CARGO_MAX:
				return
			var a := path[i - 1]
			var b := path[i]
			var length := Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
			if length < 2.8:
				continue
			var count := maxi(1, floori(length / ROUTE_CARGO_SPACING))
			for station in count:
				if cargo_root.get_child_count() >= ROUTE_CARGO_MAX:
					return
				var chance := 0.52 if route.canal else 0.34
				if rng.randf() > chance:
					continue
				var t := (station + 0.5) / count
				var center := a.lerp(b, t)
				var tangent := Vector2(b.x - a.x, b.z - a.z).normalized()
				if tangent.length_squared() < 0.01:
					continue
				var normal := Vector2(-tangent.y, tangent.x)
				var signs := [-1.0, 1.0]
				if rng.randf() < 0.5:
					signs.reverse()
				for side: float in signs:
					var at := Vector2(center.x, center.z) + normal * side * ROUTE_EDGE_OFFSET
					var site := _route_site(shell, at, route.canal, reserved, placed)
					if site.is_empty():
						continue
					_place_route_item(cargo_root, site, route.canal)
					placed.append(at)
					reserved.append(site.bounds.grow(0.30))
					break


func _route_site(shell: Shell, at: Vector2, canal: bool, reserved: Array[AABB],
		placed: Array[Vector2]) -> Dictionary:
	var section := shell.section(at)
	if section.room == null or section.water != null or section.slip != null:
		return {}
	if not _route_area_allowed(section.room, canal):
		return {}
	for hall: Plan.Area in shell.plan.prisons:
		if hall.bounds.grow(0.95).has_point(at):
			return {}
	if placed.any(func(other: Vector2) -> bool: return other.distance_to(at) < ROUTE_CARGO_SPACING * 0.75):
		return {}
	if _near_route(shell.plan, at, ROUTE_CLEARANCE):
		return {}
	var kind := "barrel"
	var radius := 0.36
	var height := 0.85
	if rng.randf() < (0.52 if canal else 0.68):
		kind = "box"
		radius = 0.30
		height = 0.55
	elif rng.randf() < 0.45:
		kind = "pot"
		radius = 0.22
		height = 0.44
	var floor_y := section.floor_y(at)
	var bounds := AABB(Vector3(at.x - radius, floor_y, at.y - radius),
			Vector3(radius * 2.0, height, radius * 2.0))
	if reserved.any(func(obstacle: AABB) -> bool: return obstacle.intersects(bounds)):
		return {}
	for dx: float in [-radius * 0.8, 0.0, radius * 0.8]:
		for dz: float in [-radius * 0.8, 0.0, radius * 0.8]:
			var sample := at + Vector2(dx, dz)
			var check := shell.section(sample)
			if check.room != section.room or check.water != null or check.slip != null:
				return {}
			if absf(check.floor_y(sample) - floor_y) > 0.08:
				return {}
	return {"at": at, "floor_y": floor_y, "bounds": bounds, "kind": kind}


func _route_area_allowed(area: Plan.Area, canal: bool) -> bool:
	if canal and area.carries_stream:
		return true
	return area.id in ROUTE_AREA_IDS


func _near_route(plan: Plan, at: Vector2, limit: float) -> bool:
	for path: PackedVector3Array in plan.walks.values():
		if _near_path(path, at, limit):
			return true
	for path: PackedVector3Array in plan.opposite_banks.values():
		if _near_path(path, at, limit):
			return true
	return false


func _near_path(path: PackedVector3Array, at: Vector2, limit: float) -> bool:
	for i in range(1, path.size()):
		var a := Vector2(path[i - 1].x, path[i - 1].z)
		var b := Vector2(path[i].x, path[i].z)
		if Geometry2D.get_closest_point_to_segment(at, a, b).distance_to(at) < limit:
			return true
	return false


func _place_route_item(parent: Node3D, site: Dictionary, canal: bool) -> void:
	var item: StaticBody3D
	match site.kind:
		"box": item = cargo_factory.make_crate(0.55, rng.randi())
		"pot": item = cargo_factory.make_pot(0.44, rng.randi())
		_:
			item = cargo_factory.make_barrel(0.85, rng.randi())
	item.set_meta(&"route_kind", "bank" if canal else "corridor")
	item.position = Vector3(site.at.x, site.floor_y + 0.01, site.at.y)
	item.rotation.y = rng.randf_range(-PI, PI)
	parent.add_child(item, true)


func _use_room(layout_seed: int, room_id: String, empty_chance: float) -> bool:
	rng.seed = hash([layout_seed, room_id, "furniture"])
	return rng.randf() >= empty_chance


func _furnish_room(parent: Node3D, area: Plan.Area, shell: Shell, reserved: Array[AABB]) -> void:
	var remaining := rng.randi_range(1, 3)
	for attempt in 60:
		var kind: StringName = FURNITURE_GROUPS[rng.randi_range(0, FURNITURE_GROUPS.size()-1)]
		var footprint := STORAGE_BOUNDS
		var centered := kind == &"dining" and rng.randf() < 0.4
		if kind == &"desk":
			footprint = DESK_BOUNDS
		elif kind == &"dining":
			footprint = CENTER_DINING_BOUNDS if centered else DINING_BOUNDS

		var p := area.bounds.get_center()
		var yaw := 0.0 if area.bounds.size.x >= area.bounds.size.y else PI / 2
		if not centered:
			var edge := rng.randi_range(0, area.polygon.size()-1)
			var a := area.polygon[edge]
			var b := area.polygon[(edge + 1) % area.polygon.size()]
			var tangent := a.direction_to(b)
			var margin := footprint.size.x * 0.5 + 0.10
			if a.distance_to(b) < 2 * margin:
				continue
			var wall := a + tangent * rng.randf_range(margin, a.distance_to(b) - margin)
			var inward := tangent.orthogonal()
			if not area.contains(wall + inward * 0.03):
				inward = -inward
			if not _solid_backing(shell, wall, tangent, inward, margin):
				continue
			p = wall + inward * (0.07 - footprint.position.z)
			yaw = atan2(inward.x, inward.y)
		var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, area.height(p), p.y))
		var bounds := pose * footprint
		if not fits_floor(area, shell, bounds):
			continue
		if reserved.any(func(obstacle: AABB) -> bool: return obstacle.intersects(bounds)):
			continue
		if _on_route(shell.plan, bounds.grow(0.45)):
			continue
		var site := Node3D.new()
		site.name = "Site%03d" % parent.get_child_count()
		site.transform = pose
		parent.add_child(site)
		_fill(site, kind, centered)
		reserved.append(bounds.grow(0.65))
		remaining -= 1
		if remaining == 0:
			break


func _solid_backing(shell: Shell, wall: Vector2, tangent: Vector2, inward: Vector2, half_width: float) -> bool:
	for i in range(-2, 3):
		var behind := wall + tangent * (half_width * i / 2.0) - inward * 0.06
		if shell.section(behind).room != null:
			return false
	return true


func _point_in(rect: Rect2) -> Vector2:
	return Vector2(rng.randf_range(rect.position.x, rect.end.x), rng.randf_range(rect.position.y, rect.end.y))


static func fits_floor(area: Plan.Area, shell: Shell, bounds: AABB) -> bool:
	var middle := bounds.get_center()
	var footprint := Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z)
	# Вогнутый угол комнаты может попасть между проверяемыми точками.
	for vertex in area.polygon:
		if footprint.has_point(vertex):
			return false
	for x: float in [bounds.position.x, middle.x, bounds.end.x]:
		for z: float in [bounds.position.z, middle.z, bounds.end.z]:
			var p := Vector2(x, z)
			var section := shell.section(p)
			if section.room != area or section.water != null or section.slip != null:
				return false
			if area.ceiling(p) < bounds.end.y:
				return false
	return true


func populate_cargo(room: Node3D, layout_seed: int) -> void:
	var cargo := room.get_node("Cargo") as Node3D
	if not _use_room(layout_seed, room.scene_file_path, CARGO_EMPTY_CHANCE):
		return
	# В сцене размечены участки сухого пола в стороне от лестниц, корней и труб.
	var zones: Array[Rect2] = cargo.get_meta(&"floor_zones")
	var remaining := rng.randi_range(1, 3)
	var placed: Array[Vector2] = []
	for attempt in 24:
		var zone := zones[rng.randi_range(0, zones.size()-1)].grow(-CARGO_RADIUS)
		var at := _point_in(zone)
		if placed.any(func(p: Vector2) -> bool: return p.distance_to(at) < CARGO_RADIUS * 2.0 + 0.15):
			continue
		var item: StaticBody3D
		if rng.randf() < 0.5:
			item = cargo_factory.make_crate(0.55, rng.randi())
		else:
			item = cargo_factory.make_barrel(0.85, rng.randi())
		item.position = Vector3(at.x, 0.02, at.y)
		item.rotation.y = rng.randf_range(-PI, PI)
		cargo.add_child(item, true)
		placed.append(at)
		remaining -= 1
		if remaining == 0:
			break


func _on_route(plan: Plan, bounds: AABB) -> bool:
	for path: PackedVector3Array in plan.walks.values():
		for i in range(1, path.size()):
			if bounds.intersects_segment(path[i-1] + Vector3.UP, path[i] + Vector3.UP) != null:
				return true
	return false


func _fill(site: Node3D, kind: StringName, centered: bool) -> void:
	match kind:
		&"desk":
			var desk := _put(site, Desk, Vector3.ZERO)
			var seat := Vector3(rng.randf_range(-0.10, 0.10), 0.008, rng.randf_range(0.70, 0.90))
			_put(site, Chair if rng.randf() < 0.5 else WorkChair, seat, PI + rng.randf_range(-0.09, 0.09))
			var desk_bottles := _fill_table_bottles(desk, 0.805, Vector2(-0.40, 0.34), Vector2(-0.08, 0.18), 0.34)
			if desk_bottles.is_empty() and rng.randf() < 0.35:
				var candle_x := rng.randf_range(-0.36, 0.04)
				_put(desk, Candle, Vector3(candle_x, 0.805, 0.06))
		&"dining":
			var table := _put(site, Table, Vector3.ZERO)
			_put(site, Bench, Vector3(0, 0, 1.0))
			if centered:
				_put(site, Bench, Vector3(0, 0, -1.0))
			var table_bottles := _fill_table_bottles(table, 0.84, Vector2(-0.88, 0.88), Vector2(-0.24, 0.24), 0.34)
			if table_bottles.is_empty() and rng.randf() < 0.35:
				var candle_x := rng.randf_range(-0.50, 0.12)
				_put(table, Candle, Vector3(candle_x, 0.84, 0.04))
		&"storage":
			var model: PackedScene = STORAGE[rng.randi_range(0, STORAGE.size()-1)]
			var storage := _put(site, model, Vector3.ZERO)
			if model == Shelf:
				_fill_shelf_bottles(storage)
			var drawer_bottles: Array[Vector3] = []
			if model == Drawers and rng.randf() < 0.42:
				drawer_bottles = _fill_table_bottles(storage, 0.68, Vector2(-0.24, 0.24), Vector2(-0.10, 0.10), 0.30)
			if model == Drawers and drawer_bottles.is_empty() and rng.randf() < 0.45:
				var candle_x := rng.randf_range(-0.22, -0.02)
				_put(storage, Candle, Vector3(candle_x, 0.68, 0.04))


func _fill_table_bottles(parent: Node3D, surface_y: float, x_range: Vector2,
		z_range: Vector2, height: float) -> Array[Vector3]:
	var placed: Array[Vector3] = []
	# На каждом столе бутылок может не быть. Число и варианты зависят от зерна комнаты.
	if rng.randf() > 0.58:
		return placed
	var count := rng.randi_range(1, 3)
	for i in count:
		var at := Vector3(rng.randf_range(x_range.x, x_range.y), surface_y,
			rng.randf_range(z_range.x, z_range.y))
		if placed.any(func(other: Vector3) -> bool: return other.distance_to(at) < 0.15):
			continue
		_put_bottle(parent, at, height * rng.randf_range(0.82, 1.12))
		placed.append(at)
	return placed


func _fill_shelf_bottles(parent: Node3D) -> void:
	# Полки заполняются выборочно. Верхняя крышка остаётся свободной чаще остальных.
	var shelf_heights := [0.22, 0.72, 1.22, 1.77]
	for shelf_y: float in shelf_heights:
		if rng.randf() > (0.46 if shelf_y < 1.5 else 0.30):
			continue
		var count := rng.randi_range(1, 2)
		for i in count:
			var x := rng.randf_range(-0.46, 0.46)
			var z := rng.randf_range(-0.10, 0.10)
			_put_bottle(parent, Vector3(x, shelf_y, z), rng.randf_range(0.27, 0.39))


func _put_bottle(parent: Node3D, at: Vector3, height: float) -> StaticBody3D:
	var bottle := cargo_factory.make_bottle(height, rng.randi_range(0, 5), rng.randi())
	bottle.position = at
	bottle.rotation.y = rng.randf_range(-PI, PI)
	parent.add_child(bottle, true)
	return bottle


func _put(parent: Node3D, scene: PackedScene, at: Vector3, yaw := 0.0) -> Node3D:
	var item := scene.instantiate() as Node3D
	item.position = at
	item.rotation.y = yaw
	parent.add_child(item, true)
	return item
