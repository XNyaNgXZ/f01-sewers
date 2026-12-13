@tool
extends RefCounted
## Проёмы на стыках помещений и свободные места для решёток в коридорах F01.

const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const OPEN_ARCH_FRACTION := 0.07
const CORRIDOR_GATE_FRACTION := 0.25
const MIN_DOOR_SPACING := 3.5
const WALL_THICKNESS := 0.34
enum Kind { ROOM, CELL, CORRIDOR }

class Site:
	var at: Vector3
	var inward: Vector2
	var half_width: float
	var head: float
	var kind: Kind
	var room: Plan.Area
	var opposite_room: Plan.Area
	var passage: Plan.Area
	var has_leaf := true
	var bolted := false
	var right_hinge := false

	func _init(point: Vector2, floor_y: float, direction: Vector2, width: float,
			height: float, type: Kind, chamber: Plan.Area) -> void:
		at = Vector3(point.x, floor_y, point.y)
		inward = direction
		half_width = width
		head = height
		kind = type
		room = chamber


var sites: Array[Site] = []


func _init(plan: Plan, rng: RandomNumberGenerator) -> void:
	var chambers: Array[Plan.Area] = []
	var candidates: Array[Site] = []
	var wet_halls: Array[Plan.Area] = []
	for chamber in plan.rooms.values():
		if chamber.pond:
			wet_halls.append(chamber.ceiling_area)
	for area in plan.areas:
		if area in wet_halls:
			continue
		if area.id.begins_with("Room") or area.id in ["SideRoom", "StairEntrance", "PrisonHall", "PrisonCell", "M01", "H01", "HiddenRoom"]:
			chambers.append(area)
	for area in plan.areas:
		if area.controlled or area.carries_stream or area.id not in ["Passage", "Landing", "SideDoor", "SideLink", "CellDoor", "PrisonEntry"]:
			continue
		var start := (area.polygon[0] + area.polygon[-1]) * 0.5
		var finish := (area.polygon[1] + area.polygon[2]) * 0.5
		# В середине насосного прохода уже стоит управляемая решётка.
		if area == plan.pump_passage and start.distance_to(finish) * 0.5 <= MIN_DOOR_SPACING:
			continue
		var along := start.direction_to(finish)
		var half := area.ribbon_half_width()
		var thresholds: Array[Site] = []
		for end_index in 2:
			var at := start if end_index == 0 else finish
			var toward := -along if end_index == 0 else along
			for room in chambers:
				if not room.contains(at + toward * 0.035):
					continue
				var site := _threshold(area, room, at, toward, half)
				if site != null:
					thresholds.append(site)
				break
		if thresholds.size() == 2:
			_merge_close_thresholds(plan, area, thresholds)
		sites.append_array(thresholds)
		if area.id == "Passage" and not area.joins_canal_halls and start.distance_to(finish) >= 8.0:
			var gate := _corridor_gate(plan, area, start, finish, half, thresholds)
			if gate != null:
				candidates.append(gate)
	_add_upper_doors(plan, chambers)
	var count := ceili(candidates.size() * CORRIDOR_GATE_FRACTION)
	for i in count:
		sites.append(candidates.pop_at(rng.randi_range(0, candidates.size() - 1)))
	_choose_open_arches(rng.seed)
	for site in sites:
		if site.passage != null:
			var center := wall_center(site.passage, site.inward)
			site.at.x = center.x
			site.at.z = center.y
	_space_hinges()


static func wall_depth(passage: Plan.Area, inward: Vector2) -> float:
	var length := passage.bounds.size.dot(inward.abs())
	return length if passage.id == "SideDoor" else minf(WALL_THICKNESS, length)


static func wall_center(passage: Plan.Area, inward: Vector2) -> Vector2:
	var length := passage.bounds.size.dot(inward.abs())
	return passage.bounds.get_center() + inward * ((length - wall_depth(passage, inward)) * 0.5)


func _choose_open_arches(layout_seed: int) -> void:
	var candidates: Array[Site] = []
	var remaining: Dictionary[Plan.Area, int] = {}
	for site in sites:
		if site.kind != Kind.ROOM:
			continue
		candidates.append(site)
		remaining[site.room] = remaining.get(site.room, 0) + 1
		if site.opposite_room != null:
			remaining[site.opposite_room] = remaining.get(site.opposite_room, 0) + 1

	# Без створки можно оставить не больше половины входов каждой комнаты.
	for room in remaining:
		remaining[room] = floori(remaining[room] * 0.5)
	var rng := RandomNumberGenerator.new()
	rng.seed = layout_seed
	var target := roundi(candidates.size() * OPEN_ARCH_FRACTION)
	while target > 0 and not candidates.is_empty():
		var site: Site = candidates.pop_at(rng.randi_range(0, candidates.size() - 1))
		if remaining[site.room] == 0:
			continue
		# Общая арка короткого перехода расходует по одному месту у обеих комнат.
		if site.opposite_room != null:
			if remaining[site.opposite_room] == 0:
				continue
			remaining[site.opposite_room] -= 1
		remaining[site.room] -= 1
		site.has_leaf = false
		target -= 1


func _threshold(area: Plan.Area, room: Plan.Area, at: Vector2, toward: Vector2, half: float) -> Site:
	var type := Kind.CELL if area.id == "CellDoor" else Kind.ROOM
	if type == Kind.CELL and room.id != "PrisonCell":
		return null
	var inset := 0.0
	if area.id in ["CellDoor", "SideDoor"]:
		# Рама и закрытая створка стоят в середине толщины стены.
		inset = area.bounds.size.dot(toward.abs()) * 0.5
	var jamb := at - toward * inset
	var site := Site.new(jamb, room.base, toward, half, area.ceiling(jamb) - room.base, type, room)
	if type == Kind.ROOM:
		site.passage = area
	site.bolted = area.id in ["SideDoor", "CellDoor"] and not room.shortcut_room
	return site


func _merge_close_thresholds(plan: Plan, area: Plan.Area, thresholds: Array[Site]) -> void:
	var first := thresholds[0]
	var last := thresholds[1]
	if first.kind != Kind.ROOM or last.kind != Kind.ROOM or first.at.distance_to(last.at) > MIN_DOOR_SPACING:
		return
	# На развилке косяк или открытая створка могли бы перекрыть боковой вход.
	# Проверяем обе боковые стены, чуть не доходя до комнат на концах.
	var margin := (first.inward.orthogonal().abs() - first.inward.abs()) * 0.04
	var span := Rect2(area.bounds.position - margin, area.bounds.size + margin * 2.0)
	if not _walls_clear(plan, area, span):
		return
	first.at = first.at.lerp(last.at, 0.5)
	first.head = area.ceiling(Vector2(first.at.x, first.at.z)) - first.at.y
	first.opposite_room = last.room
	first.passage = null
	thresholds.pop_back()


func _corridor_gate(plan: Plan, area: Plan.Area, start: Vector2, finish: Vector2,
		half: float, thresholds: Array[Site]) -> Site:
	var pump := plan.marks["Pump"]
	if area.bounds.grow(0.01).has_point(Vector2(pump.x, pump.z)):
		return null
	var along := start.direction_to(finish)
	var jamb := along.orthogonal().abs() * (half + 0.24)
	for fraction: float in [0.5, 0.32, 0.68]:
		var at := start.lerp(finish, fraction)
		if thresholds.any(func(site: Site) -> bool:
			return at.distance_to(Vector2(site.at.x, site.at.z)) <= MIN_DOOR_SPACING
		):
			continue
		# Обе стены должны быть сплошными на всём размахе створки.
		var sweep := Rect2(at - jamb - along * 0.4, Vector2.ZERO).expand(at + jamb + along * 2.15)
		if _walls_clear(plan, area, sweep):
			return Site.new(at, area.base, along, half, area.ceiling(at) - area.base, Kind.CORRIDOR, null)
	return null


func _walls_clear(plan: Plan, area: Plan.Area, footprint: Rect2) -> bool:
	return not plan.areas.any(func(neighbor: Plan.Area) -> bool:
		return neighbor != area and neighbor.bounds.intersects(footprint)
	)


func _add_upper_doors(plan: Plan, chambers: Array[Plan.Area]) -> void:
	# Верхние площадки заданы прямоугольниками. Проём берём с внешнего края ровной площадки.
	for room in chambers:
		if room.id == "M01" or room.id == "H01":
			var landing_id := "MainLanding" if room.id == "M01" else "HiddenLanding"
			for landing in plan.areas:
				if landing.id == landing_id:
					var at := Vector2(landing.bounds.get_center().x, landing.bounds.end.y)
					var site := Site.new(at, room.base, Vector2.DOWN, landing.bounds.size.x * 0.5,
							room.ceiling(at) - room.base, Kind.ROOM, room)
					# С верхней ступени H01 игрок поворачивает налево.
					site.right_hinge = room.id == "H01"
					sites.append(site)
					break
		elif room.id == "HiddenRoom":
			var upper := plan.marks["H01_threshold"]
			var at := Vector2(room.bounds.end.x, upper.z)
			sites.append(Site.new(at, room.base, Vector2.LEFT, 1.50, 2.75, Kind.ROOM, room))


func _space_hinges() -> void:
	# На прямой стене комнаты ставим петлю со стороны ближайшего угла.
	for site in sites:
		if site.kind != Kind.ROOM or site.opposite_room != null or site.room.id in ["H01", "M01"]:
			continue
		var span := site.room.wall_span(-site.inward)
		var tangent := site.inward.orthogonal()
		var axis := tangent.abs().max_axis_index()
		var station := Vector2(site.at.x, site.at.z)[axis]
		if station <= span.x or station >= span.y:
			continue
		var offset := station - (span.x + span.y) * 0.5
		if absf(offset) > 0.01:
			site.right_hinge = offset * tangent[axis] > 0.0

	# В тесном углу петли двух соседних дверей располагаются дальше друг от друга.
	var by_room := {}
	for site in sites:
		if site.room == null:
			continue
		if not by_room.has(site.room):
			by_room[site.room] = []
		for other: Site in by_room[site.room]:
			if site.at.distance_squared_to(other.at) >= MIN_DOOR_SPACING * MIN_DOOR_SPACING:
				continue
			var delta := Vector2(other.at.x - site.at.x, other.at.z - site.at.z)
			site.right_hinge = site.inward.orthogonal().dot(delta) < -0.01
			other.right_hinge = other.inward.orthogonal().dot(-delta) < -0.01
		by_room[site.room].append(site)
