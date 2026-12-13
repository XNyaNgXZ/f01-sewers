@tool
extends RefCounted
## Временный размерный план F01. X растёт на восток, Z на юг. Координаты в метрах.

enum Kind { ROOM, WATER, SLIP, SKYLIGHT }

const RoomCatalog := preload("rooms/room_catalog.gd")
const Grate := preload("res://scenes/test/f01_sewer/channel_grate.gd")
const WATER_Y := -1.40
const BED_Y := -3.40
const STREAM_HALF := 2.25
const GALLERY_HALF := STREAM_HALF + 2.10
const GALLERY_SPRING := 2.05
const GALLERY_RISE := 2.65
const SKYLIGHT_RADIUS := 1.28
const SKYLIGHT_SPACING := 36.0
const BANK_LINE := STREAM_HALF + 1.28
const BANK_INSET := 1.15
const BRIDGE_SPACING := 50.0
const MAX_ROUTE_BRIDGES := 6
const PLANK_SPACING := 19.0
const GATE_PLANK_OFFSET := 2.25
const GRATE_SPACING := 32.0
const MAX_SIDE_GRATES := 3
const TIER_STEPS := 8
const STEP_RISE := 0.24
const STEP_RUN := 0.48
const TIER_HEIGHT := TIER_STEPS * STEP_RISE
## От края марша до стены остаётся место для створки и стоящего перед ней игрока.
const MIN_LANDING := 1.80
const PRISON_BAYS := 3
const BAY_LENGTH := 4.0
const PRISON_LENGTH := PRISON_BAYS * BAY_LENGTH
const AISLE_HALF := 2.60
const CELL_DEPTH := 6.25
const CELL_DOOR_HALF := 1.16
const DRY_SPRING := 2.95
const DRY_RISE := 0.60
const SIDE_DOOR_HALF := 1.10
const WIDE_PASSAGE_HALF := 2.10
const WIDE_PASSAGE_CHANCE := 0.27
const SHORE_SPRING := 2.05
const SHORE_RISE := 0.75
const SHORE_TRANSITION := 3.0

class ShoreMouth:
	var at: Vector2
	var inward: Vector2
	var depth: float

	func distance_inside(p: Vector2) -> float:
		return (p - at).dot(inward)

class Bridge:
	var center: Vector2
	var across: Vector2
	var span: float
	var width: float
	const RISE := 0.78
	const RUN := 0.96

	func _init(at: Vector2, axis: Vector2, half_span: float, breadth: float) -> void:
		center = at
		across = axis
		span = half_span
		width = breadth

	func point(u: float, v: float, y: float) -> Vector3:
		var p := center + across * u + across.orthogonal() * v
		return Vector3(p.x, y, p.y)

	func crown_half() -> float:
		return span * 0.64

class Area:
	var id: String
	var kind: Kind
	var ordinary_room := false
	var section := -1
	var controlled := false
	var shortcut_room := false
	var polygon: PackedVector2Array
	var bounds: Rect2
	var base: float
	var gradient: Vector2
	var clearance: float
	## Перекрытие со световым проёмом задаёт сама сцена комнаты.
	var open_roof := false
	## У плоской грани гнутого свода наклон потолка независим от пола.
	var roof_slope := Vector2.ZERO
	var vault_axis := -1
	## Координата поперёк свода и высота в стыках его граней.
	var arch := PackedVector2Array()
	## Боковые своды доходят от устья до оси зала, где их перекрывает основной свод.
	var cross_vaults: Dictionary[int, Area] = {}
	## Поперечники перехода от потолка одного зала к другому.
	var rings: Array[PackedVector3Array] = []
	var along_axis := -1
	var shore_mouths: Array[ShoreMouth] = []
	## Стены прямого перехода между залами русла свободны от боковых комнат.
	var joins_canal_halls := false
	var carries_stream := false
	## Ребро чаши, под которым вода уходит в закрытый решёткой коллектор.
	var grate_edge := -1
	## На этом ребре собственная стена сцены с аркой и решёткой.
	var portal_edge := -1

	## Горизонтальный луч учитывает вершину только у одного из двух смежных рёбер.
	func contains(p: Vector2) -> bool:
		if not bounds.has_point(p):
			return false
		var inside := false
		var previous := polygon[-1]
		for current in polygon:
			if (current.y > p.y) != (previous.y > p.y):
				var t := (p.y - previous.y) / (current.y - previous.y)
				if p.x < lerpf(previous.x, current.x, t):
					inside = not inside
			previous = current
		return inside

	## Прямой участок внешней стены, в котором помещается проём.
	func wall_span(direction: Vector2) -> Vector2:
		var axis := 0 if direction.y != 0 else 1
		var face := (bounds.get_center() + direction * bounds.size * 0.5)[1-axis]
		for i in polygon.size():
			var a := polygon[i]
			var b := polygon[(i + 1) % polygon.size()]
			if is_equal_approx(a[1-axis], face) and is_equal_approx(b[1-axis], face):
				return Vector2(minf(a[axis], b[axis]), maxf(a[axis], b[axis]))
		return Vector2.ZERO

	func height(p: Vector2) -> float:
		return base + gradient.dot(p - bounds.position)

	func ribbon_half_width() -> float:
		return polygon[0].distance_to(polygon[-1]) * 0.5

	func vault(axis: int, spring: float, rise: float) -> void:
		vault_axis = axis
		for i in 11:
			var angle := PI * i / 10.0
			var across := bounds.position[axis] + bounds.size[axis] * (1.0 - cos(angle)) * 0.5
			arch.append(Vector2(across, spring + rise * sin(angle)))

	func ceiling(p: Vector2) -> float:
		if not rings.is_empty():
			return _ring_height(p)
		var y := barrel_height(p)
		var branch := cross_vault_at(p)
		return maxf(y, branch.barrel_height(p)) if branch != null else y

	func cross_vault_at(p: Vector2) -> Area:
		if cross_vaults.is_empty():
			return null
		var side := 0 if p[vault_axis] < bounds.get_center()[vault_axis] else 1
		return cross_vaults.get(side)

	## Второй цилиндр вырезает открытую арку в боковой стене первого.
	func open_vault(mouth: Vector2, axis: int, half: float, crown: float, spring_limit := INF) -> PackedVector2Array:
		if axis == vault_axis:
			return arch
		var center := bounds.get_center()
		var branch := Area.new()
		var corner := mouth
		corner[axis] -= half
		var opposite := mouth
		opposite[axis] += half
		opposite[vault_axis] = center[vault_axis]
		branch.bounds = Rect2(corner, Vector2.ZERO).expand(opposite)
		var spring := minf(arch[0].y, spring_limit)
		var top := minf(crown, barrel_height(center))
		branch.vault(axis, spring, top - spring)
		var side := 0 if mouth[vault_axis] < center[vault_axis] else 1
		cross_vaults[side] = branch
		return branch.arch

	func barrel_height(p: Vector2) -> float:
		if arch.is_empty():
			return height(p) + clearance + roof_slope.dot(p - bounds.position)
		return profile_height(arch, p[vault_axis]) + gradient.dot(p - bounds.position)

	static func profile_height(profile: PackedVector2Array, across: float) -> float:
		for i in range(1, profile.size()):
			if across <= profile[i].x:
				var t := clampf(inverse_lerp(profile[i-1].x, profile[i].x, across), 0.0, 1.0)
				return lerpf(profile[i-1].y, profile[i].y, t)
		return profile[-1].y

	## Высокая диагональ сохраняет просвет между арками со смещёнными вершинами.
	func flip_roof_panel(a: PackedVector3Array, b: PackedVector3Array, i: int) -> bool:
		return a[i].y + b[i-1].y > a[i-1].y + b[i].y

	func _ring_height(p: Vector2) -> float:
		var axis := 1 - along_axis
		var row := 1
		var longitudinal := 0 if along_axis == 0 else 2
		var transverse := 2 - longitudinal
		while row < rings.size() - 1 and p[along_axis] > rings[row][0][longitudinal]:
			row += 1
		var a := rings[row - 1]
		var b := rings[row]
		var t := clampf(inverse_lerp(a[0][longitudinal], b[0][longitudinal], p[along_axis]), 0, 1)
		var x := p[axis] - lerpf(a[0][transverse], b[0][transverse], t)
		for i in range(1, a.size()):
			var right := a[i][transverse] - a[0][transverse]
			if x <= right or i == a.size() - 1:
				var left := a[i-1][transverse] - a[0][transverse]
				var s := clampf(inverse_lerp(left, right, x), 0, 1)
				if flip_roof_panel(a, b, i):
					if t + s <= 1.0:
						return (1-t-s) * a[i-1].y + s * a[i].y + t * b[i-1].y
					return (1-t) * a[i].y + (1-s) * b[i-1].y + (t+s-1) * b[i].y
				if s >= t:
					return (1-s) * a[i-1].y + (s-t) * a[i].y + t * b[i].y
				return (1-t) * a[i-1].y + (t-s) * b[i-1].y + s * b[i].y
		return a[-1].y

const Network := preload("res://scenes/test/f01_sewer/network.gd")

class GrateSite:
	var basin: Area
	var edge: int
	var center: Vector2
	var port_count: int

	func install() -> void:
		var a := basin.polygon[edge]
		var b := basin.polygon[(edge + 1) % basin.polygon.size()]
		var half_span := (b - a).normalized() * Grate.RADIUS
		basin.grate_edge = edge + 1
		basin.polygon.insert(edge + 1, center - half_span)
		basin.polygon.insert(edge + 2, center + half_span)

class BranchCanal:
	const WICKET_OFFSET := 3.20
	var replaces_grate := false
	var source: Area
	var source_hall: Area
	var mouth: Vector2
	var out := Vector2.UP
	var corner: Vector2
	var east_bend: Vector2
	var end: Vector2
	var door: Vector2
	var host: Area
	var approach: Area
	var profile := PackedVector2Array()

	func bank_entry(side: float) -> Vector2:
		return mouth - out * BANK_INSET + out.orthogonal() * side * WICKET_OFFSET

	func approach_start() -> Vector2:
		return Vector2(end.x - GALLERY_HALF, door.y)


class Barrier:
	var at: Vector2
	var toward: Vector2
	var roof: Area
	var section: int
	var half_width: float:
		get:
			return roof.ribbon_half_width()
	var bank_side := 1.0

	func _init(point: Vector2, forward: Vector2, ceiling_area: Area, index: int) -> void:
		at = point
		toward = forward
		roof = ceiling_area
		section = index


class Chamber:
	var box: Rect2
	var hub: Vector2
	var pond := false
	var ceiling_area: Area
	var gallery_axis := -1
	var water_doors: Dictionary[Vector2, Vector2] = {}


	## В сухой комнате путь начинается в центре, в водной на берегу у двери.
	func approach(direction: Vector2, door: Vector2) -> PackedVector2Array:
		if pond:
			return PackedVector2Array([door - direction * BANK_INSET, door])
		if absf((door - hub).cross(direction)) > 0.01:
			# Поворот проходит за распахнутой створкой.
			return PackedVector2Array([hub, door - direction * 2.25, door])
		return PackedVector2Array([hub, door])

var areas: Array[Area] = []
var marks: Dictionary[String, Vector3] = {}
var network: Network
var rooms: Dictionary[int, Chamber] = {}
## Оси сухих маршрутов, включая оба берега мокрых переходов.
var walks: Dictionary[Vector2i, PackedVector3Array] = {}
var opposite_banks: Dictionary[Vector2i, PackedVector3Array] = {}
## Участки в порядке обхода русла. Направление нужно для выбора берега на поворотах.
var canal_route: Dictionary[Area, Vector2] = {}
var _canal_passages: Dictionary[Vector2i, Area] = {}
var bridges: Array[Bridge] = []
var plank_crossings: Array[Bridge] = []
var _plank_sites: Array[Bridge] = []
var prisons: Array[Area] = []
var landmarks: Array[RoomCatalog.Room] = []
var gates: Array[Barrier] = []
var shortcuts: Array[Barrier] = []
var key_rooms: Array[int] = []
var _building_section := -1
var pump_passage: Area
var progression_reachable := false
var seed_value: int
var pump_open: bool
var branch_canal := BranchCanal.new()
var _columns := PackedFloat32Array()
var _rows := PackedFloat32Array()


func _init(layout_seed: int, open_pump := true) -> void:
	seed_value = layout_seed
	pump_open = open_pump
	var rng := RandomNumberGenerator.new()
	rng.seed = layout_seed
	network = Network.new(rng)
	_space_rooms(rng)
	var grate_sites: Array[GrateSite] = []
	for id in network.rooms:
		_building_section = network.section[id]
		_build_room(id, rng, grate_sites)
	_set_branch_levels(layout_seed)
	_place_grates(grate_sites)
	_stairs()
	var quay := rooms[network.dock]
	var bridge_center := quay.box.get_center() + Vector2.RIGHT * (STREAM_HALF + 1.25)
	bridges.append(Bridge.new(bridge_center, Vector2.DOWN, quay.box.size.y * 0.5 - 2.45, 1.85))
	_side_passages(rng)
	for edge in network.edges:
		if not walks.has(edge):
			_passage(edge, network.edges[edge] == Network.CANAL, rng)
	_passage(network.pump, false, rng, true)
	_drain()
	var spawn := quay.box.end - Vector2.ONE * BANK_INSET
	marks["FER"] = Vector3(spawn.x, 0, spawn.y)
	_trace_canal(network.inlet, Vector2.ZERO)
	for id in rooms:
		if rooms[id].pond and not canal_route.has(rooms[id].ceiling_area):
			_trace_canal(id, Vector2.ZERO)
	_branch_canal(rng)
	_corridor_rooms(rng)
	_dry_vaults()
	_shore_vaults()
	_landmark_rooms(rng)
	_place_planks(rng)
	_place_keys(rng)
	# Для старых раскладок сохраняются места ключей и сторона калиток.
	_place_junction_bridges()
	for chamber in rooms.values():
		if chamber.gallery_axis >= 0 or chamber == quay:
			_channel_skylights(chamber.ceiling_area)
	for reach: Area in areas.filter(func(area: Area) -> bool: return area.id == "CanalGallery"):
		_channel_skylights(reach)


## На развилке сначала продолжаем основной ход, затем обходим боковые рукава.
func _trace_canal(id: int, incoming: Vector2) -> void:
	var room := rooms[id].ceiling_area
	var ports := network.canal_directions(id)
	ports.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return Vector2(a).dot(incoming) > Vector2(b).dot(incoming))
	var heading := incoming
	if not ports.is_empty():
		heading += Vector2(ports[0])
	if heading.is_zero_approx():
		heading = Vector2.RIGHT if incoming.is_zero_approx() else incoming
	canal_route[room] = heading.normalized()
	for port in ports:
		var other := id + port.x + port.y * Network.SIDE
		var reach := _canal_passages.get(Network.pair(id, other)) as Area
		if reach == null or canal_route.has(reach):
			continue
		canal_route[reach] = Vector2(port)
		if not canal_route.has(rooms[other].ceiling_area):
			_trace_canal(other, Vector2(port))


## Проём расположен на оси водовода, длинные прямые участки получают несколько решёток.
func _channel_skylights(roof: Area) -> void:
	var along := 1 - roof.vault_axis
	var length := roof.bounds.size[along]
	var count := maxi(1, roundi(length / SKYLIGHT_SPACING))
	for i in count:
		var at := roof.bounds.get_center()
		at[along] = roof.bounds.position[along] + length * (i + 0.5) / count
		if length < SKYLIGHT_RADIUS * 2.0 + 1.0 or gates.any(func(gate: Barrier) -> bool:
				return gate.roof == roof and absf(gate.at[along] - at[along]) < SKYLIGHT_RADIUS + 0.6):
			continue
		_area("ChannelSkylight", _circle_outline(at, SKYLIGHT_RADIUS), Kind.SKYLIGHT, 0.27, roof.ceiling(at))


## Ключ каждой секции лежит в обычной комнате. Запасной вариант для
## полностью затопленной секции использует сухой угол одного из её залов.
func _place_keys(rng: RandomNumberGenerator) -> void:
	var graph := bank_graph(false, true)
	var regions := graph.components()
	var start := marks["FER"].snappedf(0.0001)
	if not regions.has(start):
		return
	progression_reachable = _choose_bank(0, regions[start], regions, rng)


func _choose_bank(section: int, region: int, regions: Dictionary[Vector3, int], rng: RandomNumberGenerator) -> bool:
	var dry: Array[int] = []
	var wet: Array[int] = []
	for id in network.rooms:
		if network.section[id] != section:
			continue
		var room := rooms[id]
		var at := Vector3(room.hub.x, room.ceiling_area.base, room.hub.y)
		if regions.get(at.snappedf(0.0001), -1) != region:
			continue
		if room.pond:
			if room.gallery_axis < 0:
				wet.append(id)
		elif room.ceiling_area.id.begins_with("Room"):
			dry.append(id)
	var options := dry if not dry.is_empty() else wet
	if options.is_empty():
		return false
	var gate := gates[section]
	var last := section == gates.size() - 1
	var preferred := 1.0 if rng.randi_range(0, 1) == 1 else -1.0
	for side: float in [preferred, -preferred]:
		var entry: Vector2
		var exit_bank: Vector2
		if last:
			entry = branch_canal.bank_entry(side)
		else:
			var edge := network.gates[section]
			var forward := network.section[edge.x] == section
			var path := walks[edge]
			var from := 0 if forward else path.size() - 1
			var to := path.size() - 1 - from
			entry = Vector2(path[from].x, path[from].z)
			if (entry - gate.at).dot(gate.toward.orthogonal()) * side < 0:
				path = opposite_banks[edge]
				entry = Vector2(path[from].x, path[from].z)
			exit_bank = Vector2(path[to].x, path[to].z)
		var incoming := Vector3(entry.x, 0, entry.y).snappedf(0.0001)
		if regions.get(incoming, -1) != region:
			continue
		if not last:
			var outgoing := Vector3(exit_bank.x, 0, exit_bank.y).snappedf(0.0001)
			if not regions.has(outgoing) or not _choose_bank(section + 1, regions[outgoing], regions, rng):
				continue
		gate.bank_side = side
		var id := options[rng.randi_range(0, options.size() - 1)]
		key_rooms.push_front(id)
		marks["K%02d" % (section + 1)] = _chest_position(id)
		return true
	return false


## Сундук стоит у свободной стороны комнаты, вне линии движения дверей.
func _chest_position(id: int) -> Vector3:
	var room := rooms[id]
	var center := Vector3(room.hub.x, room.ceiling_area.base, room.hub.y)
	if room.pond:
		# Внутренний край сухого берега в 2,45 м от стены. Перед сундуком
		# остаётся угловой маршрут, который проходит в 1,15 м от стены.
		var bank := room.box.position + Vector2(2.30, 2.05)
		return Vector3(bank.x, center.y, bank.y)
	var offset := (room.box.size * 0.22).min(Vector2(1.7, 1.55))
	var best := -1.0
	var result := center
	for x: float in [-1, 1]:
		for z: float in [-1, 1]:
			var at := center + Vector3(offset.x * x, 0, offset.y * z)
			var clearance := INF
			for edge in walks:
				if edge.x != id and edge.y != id:
					continue
				var path := walks[edge]
				for i in range(1, path.size()):
					if not path[i-1].is_equal_approx(path[i]):
						var near := Geometry3D.get_closest_point_to_segment(at, path[i-1], path[i])
						clearance = minf(clearance, at.distance_squared_to(near))
			if clearance > best:
				best = clearance
				result = at
	return result


class BankGraph extends AStar3D:
	var ids: Dictionary[Vector3, int] = {}

	func add_walk(points: Array) -> void:
		var previous := -1
		for point: Vector3 in points:
			var key := point.snappedf(0.0001)
			if not ids.has(key):
				ids[key] = ids.size()
				add_point(ids[key], point)
			var id := ids[key]
			if previous >= 0 and previous != id:
				connect_points(previous, id)
			previous = id

	## Номера связанных сухих маршрутов при всех закрытых решётках.
	func components() -> Dictionary[Vector3, int]:
		var labels: Dictionary[Vector3, int] = {}
		for point in ids:
			if labels.has(point):
				continue
			var first := ids[point]
			var pending := PackedInt64Array([first])
			labels[point] = first
			while not pending.is_empty():
				var id := pending[-1]
				pending.resize(pending.size() - 1)
				for next in get_point_connections(id):
					var at := get_point_position(next).snappedf(0.0001)
					if not labels.has(at):
						labels[at] = first
						pending.append(next)
		return labels


static func bridge_route(bridge: Bridge, bank: float) -> Array:
	var foot := bridge.span + Bridge.RUN
	var crown := bridge.crown_half()
	return [bridge.point(-bank,0,0), bridge.point(-foot,0,0), bridge.point(-crown,0,Bridge.RISE),
			bridge.point(crown,0,Bridge.RISE), bridge.point(foot,0,0), bridge.point(bank,0,0)]


func bank_graph(include_pump := false, close_boundaries := false) -> BankGraph:
	var graph := BankGraph.new()
	var ends := PackedVector2Array()
	for edge in walks:
		if edge == network.pump and not include_pump:
			continue
		var paths: Array[PackedVector3Array] = [walks[edge]]
		if opposite_banks.has(edge):
			paths.append(opposite_banks[edge])
		for path in paths:
			var passable := network.section[edge.x] == network.section[edge.y] or not close_boundaries
			if passable and edge in network.gates:
				var gate := gates[network.gates.find(edge)]
				var entry := Vector2(path[0].x, path[0].z)
				passable = (entry - gate.at).dot(gate.toward.orthogonal()) * gate.bank_side > 0
			if passable:
				graph.add_walk(Array(path))
			ends.append(Vector2(path[0].x, path[0].z))
			ends.append(Vector2(path[-1].x, path[-1].z))
	for bridge in bridges:
		var dock := bridge == bridges[0]
		var bank := bridge.span + 1.30 if dock else BANK_LINE
		graph.add_walk(bridge_route(bridge, bank))
		if dock:
			ends.append(bridge.center - bridge.across * bank)
			ends.append(bridge.center + bridge.across * bank)
	for room in rooms.values():
		if not room.pond:
			continue
		var rim: Rect2 = room.box.grow(-BANK_INSET)
		for side: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			var across := Vector2(absf(side.y), absf(side.x))
			var middle := rim.get_center() + side * rim.size * 0.5
			var points := PackedVector2Array([middle-across*rim.size*0.5, middle+across*rim.size*0.5])
			for pt in ends:
				if room.box.has_point(pt) and absf((pt-middle).dot(side)) < 0.0001:
					points.append(pt)
			var mouth: Vector2 = room.water_doors.get(side, Vector2.INF)
			var branch := branch_canal
			if branch.out == side and room.ceiling_area == branch.source_hall:
				mouth = branch.mouth
				for bank: float in [-1, 1]:
					points.append(branch.bank_entry(bank))
			var ordered := Array(points)
			ordered.sort_custom(func(a: Vector2,b: Vector2) -> bool: return a.dot(across) < b.dot(across))
			for i in range(1, ordered.size()):
				var a: Vector2 = ordered[i-1]
				var b: Vector2 = ordered[i]
				if mouth.is_finite() and (a - mouth).dot(across) < STREAM_HALF and (b - mouth).dot(across) > -STREAM_HALF:
					continue
				graph.add_walk([Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y)])
	return graph


## Именные помещения примыкают к свободной наружной стене сухого зала.
func _landmark_rooms(rng: RandomNumberGenerator) -> void:
	var hosts: Array[Area] = []
	for room in rooms.values():
		if not room.pond and room.ceiling_area.id.begins_with("Room"):
			hosts.append(room.ceiling_area)
	for i in range(hosts.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var swap := hosts[i]
		hosts[i] = hosts[j]
		hosts[j] = swap
	var catalog := RoomCatalog.rooms()
	var shipyard := catalog.pop_front() as RoomCatalog.Room
	for landmark in catalog:
		for i in hosts.size():
			if _attach_landmark(landmark, hosts[i], rng.randi_range(0, 3)):
				landmarks.append(landmark)
				hosts.remove_at(i)
				break
		if landmark not in landmarks:
			push_error("Нет свободного входа для комнаты «%s»" % landmark.title)

	# Устье выходит за крайнюю координату всей готовой сети, включая боковые комнаты.
	var bounds := areas[0].bounds
	for area in areas:
		bounds = bounds.merge(area.bounds)
	for max_neck: float in [RoomCatalog.NECK, INF]:
		for host in hosts:
			if _attach_landmark(shipyard, host, rng.randi_range(0, 3), bounds, max_neck):
				landmarks.push_front(shipyard)
				return
	push_error("Нет наружного берега для верфи")


func _attach_landmark(landmark: RoomCatalog.Room, host: Area, first_side: int, sewer_bounds := Rect2(), max_neck := INF) -> bool:
	const SIDES := [Vector2.DOWN, Vector2.LEFT, Vector2.UP, Vector2.RIGHT]
	for i in 4:
		var out: Vector2 = SIDES[(first_side + i) % 4]
		var right := out.orthogonal()
		var span := host.wall_span(out)
		var left_edge := RoomCatalog.PIPE_CENTER - RoomCatalog.PIPE_HALF if landmark.pipe_return else -RoomCatalog.ENTRY_HALF
		var entry_width := RoomCatalog.ENTRY_HALF - left_edge
		if span.y - span.x < entry_width + 0.8:
			continue
		var door := host.bounds.get_center() + out * host.bounds.size * 0.5
		var axis := right.abs().max_axis_index()
		door[axis] = (span.x + span.y - right[axis] * (left_edge + RoomCatalog.ENTRY_HALF)) * 0.5
		var neck := RoomCatalog.NECK
		if sewer_bounds.has_area():
			var limit := maxf(sewer_bounds.position.dot(out), sewer_bounds.end.dot(out))
			neck = maxf(neck, limit - door.dot(out) - RoomCatalog.GATE_Z + 0.85)
		if neck > max_neck:
			continue
		var entrance := door + out * neck
		var placement := Transform2D(right, out, entrance)
		var polygon := placement * landmark.outline
		var envelope := Rect2(door + right * left_edge, Vector2.ZERO).expand(door + right * RoomCatalog.ENTRY_HALF)
		for point in polygon:
			envelope = envelope.expand(point)
		if not _space_free(envelope, host):
			continue
		_ribbon("LandmarkEntry", [door, entrance], right.abs(), RoomCatalog.ENTRY_HALF, Kind.ROOM, 2.75, host.base)
		if landmark.pipe_return:
			var offset := right * RoomCatalog.PIPE_CENTER
			_ribbon("PipeReturn", [door + offset, entrance + offset], right.abs(), RoomCatalog.PIPE_HALF,
					Kind.ROOM, 1.45, host.base)
		var chamber := _area(landmark.title, polygon, Kind.ROOM,
				landmark.ceiling_y - landmark.floor_y, host.base + landmark.floor_y)
		chamber.open_roof = landmark.open_roof
		if landmark.scene == RoomCatalog.Shipyard:
			chamber.portal_edge = 2
		landmark.entry_length = neck
		landmark.placement = placement
		landmark.elevation = host.base
		landmark.map_point = chamber.bounds.get_center()
		return true
	return false


## Ближайшая к причалу подходящая развилка получает выходы на все три отметки.
## Остальные сухие комнаты распределяются по третям с учётом длины переходов.
func _set_branch_levels(layout_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = layout_seed
	var fixed: Array[int] = [Network.MAIN_STAIR, Network.HIDDEN_STAIR, network.drain_bank,
			network.pump.x, network.pump.y]
	var exits: Dictionary[int, PackedInt32Array] = {}
	var short_exits: Dictionary[int, PackedInt32Array] = {}
	var candidates: Array[int] = []
	for id in network.rooms:
		exits[id] = PackedInt32Array()
		short_exits[id] = PackedInt32Array()
		if not rooms[id].pond and not fixed.has(id):
			candidates.append(id)
	var ordinary := candidates.duplicate()
	var by_water: Dictionary[int, bool] = {}
	for edge in network.edges:
		exits[edge.x].append(edge.y)
		exits[edge.y].append(edge.x)
		if rooms[edge.x].pond != rooms[edge.y].pond:
			by_water[edge.y if rooms[edge.x].pond else edge.x] = true
		var along := Vector2(Network.cell(edge.y) - Network.cell(edge.x))
		var gap := (rooms[edge.y].box.position - rooms[edge.x].box.end).dot(along)
		if gap < 2 * MIN_LANDING + TIER_STEPS * STEP_RUN:
			candidates.erase(edge.x)
			candidates.erase(edge.y)
		elif gap < 2 * MIN_LANDING + 2 * TIER_STEPS * STEP_RUN:
			short_exits[edge.x].append(edge.y)
			short_exits[edge.y].append(edge.x)
	for i in range(candidates.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := candidates[i]
		candidates[i] = candidates[j]
		candidates[j] = tmp
	_reserve_branch_fork(candidates, exits)
	var quota := roundi(ordinary.size() / 3.0)
	var is_shore := func(id: int) -> bool: return by_water.has(id)
	var shore_quota := roundi(ordinary.filter(is_shore).size() / 3.0)
	var remaining := {1: shore_quota, -1: shore_quota}
	var inland_quota := {1: quota - shore_quota, -1: quota - shore_quota}
	for id in ordinary:
		var tier := roundi(rooms[id].ceiling_area.base / TIER_HEIGHT)
		if tier != 0:
			if by_water.has(id):
				remaining[tier] -= 1
			else:
				inland_quota[tier] -= 1
	var shore := candidates.filter(is_shore)
	_fill_tiers(shore, short_exits, remaining)
	remaining[1] += inland_quota[1]
	remaining[-1] += inland_quota[-1]
	var inland := candidates.filter(func(id: int) -> bool: return not by_water.has(id))
	_fill_tiers(inland, short_exits, remaining)
	# Если между внутренними комнатами слишком тесно, свободное место есть у берега.
	_fill_tiers(shore, short_exits, remaining)


func _reserve_branch_fork(candidates: Array[int], exits: Dictionary[int, PackedInt32Array]) -> void:
	var fork := -1
	var best_distance := INF
	var arms: Array[int] = []
	for id in network.rooms:
		var distance := Network.cell(id).distance_squared_to(Network.cell(network.dock))
		if exits[id].size() < 3 or distance >= best_distance:
			continue
		var choices: Array[int] = []
		for other in candidates:
			if exits[id].has(other):
				choices.append(other)
		if choices.size() >= 2:
			fork = id
			arms = choices
			best_distance = distance
	if fork >= 0:
		candidates.erase(fork)
		for tier: int in [1, -1]:
			var id: int = arms.pop_back()
			candidates.erase(id)
			rooms[id].ceiling_area.base = tier * TIER_HEIGHT
		for id in exits[fork]:
			if rooms[id].ceiling_area.base == 0.0:
				candidates.erase(id)
				break


func _fill_tiers(candidates: Array[int], short_exits: Dictionary[int, PackedInt32Array],
		remaining: Dictionary) -> void:
	for id in candidates:
		var preferred := 1 if remaining[1] >= remaining[-1] else -1
		if remaining[preferred] <= 0:
			return
		if rooms[id].ceiling_area.base != 0.0:
			continue
		for tier: int in [preferred, -preferred]:
			if remaining[tier] <= 0:
				continue
			var fits := true
			for other in short_exits[id]:
				if rooms[other].ceiling_area.base * tier < 0.0:
					fits = false
					break
			if fits:
				rooms[id].ceiling_area.base = tier * TIER_HEIGHT
				remaining[tier] -= 1
				break


func _area(id: String, points: PackedVector2Array, kind: Kind, clearance: float,
		base := 0.0, gradient := Vector2.ZERO) -> Area:
	var area := Area.new()
	area.id = id
	area.section = _building_section
	area.kind = kind
	area.polygon = points
	area.base = base
	area.gradient = gradient
	area.clearance = clearance
	area.bounds = Rect2(points[0], Vector2.ZERO)
	for point in points:
		area.bounds = area.bounds.expand(point)
	areas.append(area)
	return area


func _rect(id: String, x0: float, x1: float, v0: float, v1: float, clearance := 3.0,
		kind := Kind.ROOM, base := 0.0, gradient := Vector2.ZERO) -> void:
	_area(id, PackedVector2Array([Vector2(x0, v0), Vector2(x1, v0), Vector2(x1, v1), Vector2(x0, v1)]),
			kind, clearance, base, gradient)


## Между двумя лестницами выдержаны абсолютные привязки к кухням.
func _space_rooms(rng: RandomNumberGenerator) -> void:
	_columns.resize(Network.SIDE)
	_rows.resize(Network.SIDE)
	_columns[5] = 12.5
	_columns[6] = 12.5 + rng.randi_range(76, 104) * 0.25
	_columns[7] = 57.5
	_rows[3] = 9.0
	_rows[4] = 9.0 + rng.randi_range(64, 76) * 0.25
	_rows[5] = 61.5 - rng.randi_range(71, 81) * 0.25
	_rows[6] = 61.5
	for i in range(4, -1, -1):
		_columns[i] = _columns[i+1] - rng.randi_range(88, 108) * 0.25
	for i in range(8, Network.SIDE):
		_columns[i] = _columns[i-1] + rng.randi_range(88, 108) * 0.25
	for i in range(2, -1, -1):
		_rows[i] = _rows[i+1] - rng.randi_range(81, 97) * 0.25
	for i in range(7, Network.SIDE):
		_rows[i] = _rows[i-1] + rng.randi_range(81, 97) * 0.25


func _build_room(id: int, rng: RandomNumberGenerator, grate_sites: Array[GrateSite]) -> void:
	var room := Chamber.new()
	rooms[id] = room
	if id == Network.MAIN_STAIR or id == Network.HIDDEN_STAIR:
		if id == Network.MAIN_STAIR:
			room.hub = Vector2(51.25, 9.5)
			room.box = Rect2(49, 9.5, 4.5, 3.75)
		else:
			room.hub = Vector2(16.625, 51)
			room.box = Rect2(15.5, 51 - MIN_LANDING, 2.25, MIN_LANDING)
		room.ceiling_area = _area("StairEntrance", _outline(room.box, 0), Kind.ROOM, 2.75)
		return
	var cell := Network.cell(id)
	var center := Vector2(_columns[cell.x], _rows[cell.y])
	center += Vector2(rng.randi_range(-7, 7), rng.randi_range(-4, 4)) * 0.25
	var half := Vector2(rng.randi_range(15, 35), rng.randi_range(15, 28)) * 0.25
	var ports := network.canal_directions(id)
	room.pond = not ports.is_empty() or id in [network.basin, network.sump]
	if room.pond:
		half = half.max(Vector2(6, 5.75))
		if not ports.is_empty():
			# Стены зала смещаются вокруг сквозной оси русла.
			if id == network.dock:
				center = Vector2(_columns[cell.x], _rows[cell.y])
			if ports.size() == 2 and ports[0] == -ports[1] and id not in [network.dock, network.long_pool, network.inlet]:
				room.gallery_axis = 1 if ports[0].x != 0 else 0
	if id in [network.dock, network.basin]:
		half = Vector2(9.25, 7.25)
	if id == network.long_pool:
		half = Vector2(9.5, 5.25)
	if ports.size() == 4:
		half.x = maxf(half.x, 8.0)
	if id == Network.MAIN_STAIR + Network.SIDE:
		center.x = 54.25
		half.x = maxf(half.x, 6.5)
	if id == Network.HIDDEN_STAIR - Network.SIDE:
		center.x = 15.0
		# Оставляем место для подхода к нижней площадке.
		center.y = minf(center.y, 51.0 - MIN_LANDING - 1.25 - half.y)
	# Проём между соседями имеет собственную длину даже у двух больших бассейнов.
	var low := center - half
	var high := center + half
	# Сухие комнаты оставляют место для площадок между соседними ярусами.
	var margin := 1.0 if room.pond else TIER_STEPS * STEP_RUN * 0.5 + MIN_LANDING
	if cell.x > 0:
		low.x = maxf(low.x, (_columns[cell.x-1] + _columns[cell.x]) * 0.5 + margin)
	if cell.x + 1 < Network.SIDE:
		high.x = minf(high.x, (_columns[cell.x] + _columns[cell.x+1]) * 0.5 - margin)
	if cell.y > 0:
		low.y = maxf(low.y, (_rows[cell.y-1] + _rows[cell.y]) * 0.5 + margin)
	if cell.y + 1 < Network.SIDE:
		high.y = minf(high.y, (_rows[cell.y] + _rows[cell.y+1]) * 0.5 - margin)
	# В смещённом зале у лестницы оба берега должны целиком входить в прямую стену.
	for port in ports:
		var axis := 1 if port.x != 0 else 0
		var line := _columns[cell.x] if axis == 0 else _rows[cell.y]
		low[axis] = minf(low[axis], line - GALLERY_HALF - BANK_INSET)
		high[axis] = maxf(high[axis], line + GALLERY_HALF + BANK_INSET)
	if room.gallery_axis >= 0:
		var axis := room.gallery_axis
		var line := _columns[cell.x] if axis == 0 else _rows[cell.y]
		low[axis] = line - GALLERY_HALF
		high[axis] = line + GALLERY_HALF
	# Ось входа на лестницу привязана к кухням и может быть смещена от центра комнаты.
	if id == Network.MAIN_STAIR + Network.SIDE or id == Network.HIDDEN_STAIR - Network.SIDE:
		var stair_x := 51.25 if id == Network.MAIN_STAIR + Network.SIDE else 16.625
		low.x = minf(low.x, stair_x - 1.40)
		high.x = maxf(high.x, stair_x + 1.40)
	room.box = Rect2(low, high-low)
	center = room.box.get_center()
	room.hub = room.box.position + Vector2.ONE * BANK_INSET if room.pond else center
	var shape := rng.randi_range(0, 4)
	if room.gallery_axis >= 0 or id in [Network.MAIN_STAIR + Network.SIDE, Network.HIDDEN_STAIR - Network.SIDE]:
		shape = 0
	var cut := minf(half.x, half.y) * 0.50
	var grid_center := Vector2(_columns[cell.x], _rows[cell.y])
	var corner_space := ((grid_center - low).min(high - grid_center) - Vector2.ONE * 1.75).max(Vector2.ZERO)
	if room.pond:
		cut = 1.0
	else:
		cut = minf(cut, minf(corner_space.x, corner_space.y))
		if cut < 0.05:
			shape = 0
	var polygon := _outline(room.box, cut if shape != 0 else 0.0)
	if shape == 2 and not room.pond:
		# Г-образная мастерская, свободные места дверей посередине четырёх стен.
		var end := room.box.end
		var corner := end - Vector2(cut, cut)
		polygon = PackedVector2Array([room.box.position, Vector2(end.x, room.box.position.y),
				Vector2(end.x, corner.y), corner, Vector2(corner.x, end.y), Vector2(room.box.position.x, end.y)])
	elif shape == 3 and not room.pond:
		var p := room.box.position
		var e := room.box.end
		polygon = PackedVector2Array([p, Vector2(e.x - cut, p.y), Vector2(e.x, p.y + cut),
				e, Vector2(p.x + cut, e.y), Vector2(p.x, e.y - cut)])
	elif shape == 4 and not room.pond:
		var p := room.box.position
		var e := room.box.end
		var dx := minf(room.box.size.x * 0.20, corner_space.x)
		var dz := minf(room.box.size.y * 0.20, corner_space.y)
		polygon = PackedVector2Array([p+Vector2(dx,0), Vector2(e.x-dx,p.y),
				Vector2(e.x-dx,p.y+dz), Vector2(e.x,p.y+dz), Vector2(e.x,e.y-dz),
				Vector2(e.x-dx,e.y-dz), e-Vector2(dx,0), Vector2(p.x+dx,e.y),
				Vector2(p.x+dx,e.y-dz), Vector2(p.x,e.y-dz), Vector2(p.x,p.y+dz), p+Vector2(dx,dz)])
	var clearance := rng.randi_range(11, 18) * 0.25
	if not room.pond:
		clearance = maxf(clearance, DRY_SPRING + DRY_RISE)
	var chamber := _area("Room%d" % id, polygon, Kind.ROOM, clearance + (0.75 if room.pond else 0.0))
	room.ceiling_area = chamber
	chamber.carries_stream = room.pond
	if not room.pond:
		chamber.ordinary_room = true
		return
	if room.gallery_axis >= 0:
		chamber.vault(room.gallery_axis, GALLERY_SPRING, GALLERY_RISE)
		var stream := room.box
		var axis := room.gallery_axis
		stream.position[axis] = center[axis] - STREAM_HALF
		stream.size[axis] = STREAM_HALF * 2
		_area("Channel", _outline(stream, 0), Kind.WATER, 0)
		return
	var span_axis := room.box.size.min_axis_index()
	chamber.vault(span_axis, 2.25 + (clearance - 2.75) * 0.25, minf(room.box.size[span_axis] * 0.46, 5.2))
	var bowl := room.box.grow(-2.45)
	var basin: Area
	var stream_axis := Vector2(_columns[cell.x], _rows[cell.y])
	if id == network.sump:
		var circle := PackedVector2Array()
		for step in 16:
			circle.append((center + Vector2.from_angle(TAU * step / 16) * 1.65).snappedf(0.001))
		_area("FloorSump", circle, Kind.WATER, 0)
	elif id == network.basin:
		var p := bowl.position
		var e := bowl.end
		var neck := center.y + 0.35
		_area("HeaderPool", PackedVector2Array([p, Vector2(e.x,p.y), Vector2(e.x,neck),
				Vector2(center.x+1.4,neck), Vector2(center.x+1.4,e.y), Vector2(center.x-1.4,e.y),
				Vector2(center.x-1.4,neck), Vector2(p.x,neck)]), Kind.WATER, 0)
	else:
		var quay := id == network.dock
		var cut_corner := 1.25 if shape % 2 == 1 and not quay else 0.0
		basin = _area("Basin", _channel_bowl(bowl, cut_corner, ports, stream_axis), Kind.WATER, 0)
	if id != network.sump:
		var steps := _bank_steps(bowl, ports, stream_axis, id == network.dock)
		if basin != null and not ports.is_empty():
			var bend := ports.size() == 2 and ports[0] != -ports[1]
			if ports.size() == 1 or (id != network.dock and (bend or ports.size() == 3)):
				var site := _grate_site(basin, ports, stream_axis, steps.bounds)
				if site != null:
					grate_sites.append(site)


## Мост стоит у устья внутри зала. Оба схода попадают на узлы береговых дорожек.
func _place_junction_bridges() -> void:
	for id in network.rooms:
		if id == network.dock:
			continue
		var mouths := rooms[id].water_doors
		if mouths.size() < 3:
			continue
		var chosen: Bridge
		var best_gap := -1.0
		for arm in mouths:
			var center := mouths[arm] - arm * BANK_INSET
			# В крестовине на северном берегу расположен спуск к воде.
			if mouths.size() == 4 and arm == Vector2.UP:
				continue
			var gap := PLANK_SPACING
			for other: Bridge in bridges + plank_crossings:
				gap = minf(gap, other.center.distance_to(center))
			if gap > best_gap or (is_equal_approx(gap, best_gap) and not mouths.has(-arm)):
				chosen = Bridge.new(center, arm.orthogonal().abs(), STREAM_HALF, 1.65)
				best_gap = gap
		bridges.append(chosen)


## Между соседними рукавами берег доходит до пересечения обеих кромок русла.
func _channel_bowl(bowl: Rect2, cut: float, ports: Array[Vector2i], axis: Vector2) -> PackedVector2Array:
	var points := PackedVector2Array()
	var sides: Array[Vector2i] = [Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN]
	for i in 4:
		var first := sides[i]
		var second := sides[(i + 1) % 4]
		var quadrant := Vector2(first + second)
		var corner := bowl.get_center() + quadrant * bowl.size * 0.5
		if ports.has(first) and ports.has(second):
			var joint := axis + quadrant * STREAM_HALF
			points.append(corner + Vector2(second).abs() * (joint - corner))
			points.append(joint)
			points.append(corner + Vector2(first).abs() * (joint - corner))
		elif cut > 0:
			points.append(corner - Vector2(second) * cut)
			points.append(corner - Vector2(first) * cut)
		else:
			points.append(corner)
	return points


## Для ниши нужен сплошной участок берега в стороне от водных проходов и ступеней.
func _grate_site(basin: Area, ports: Array[Vector2i], stream_axis: Vector2, steps: Rect2) -> GrateSite:
	var margin := Grate.RADIUS + Grate.RIM + 0.05
	var outward := -Vector2(ports[0])
	for side: Vector2 in [outward, outward.orthogonal(), -outward.orthogonal()]:
		if ports.has(Vector2i(side)):
			continue
		for i in basin.polygon.size():
			var a := basin.polygon[i]
			var b := basin.polygon[(i + 1) % basin.polygon.size()]
			var tangent := (b - a).normalized()
			if not tangent.orthogonal().is_equal_approx(side):
				continue
			var bank := basin.bounds.get_center() + side * basin.bounds.size * 0.5
			if absf((a - bank).dot(side)) > 0.001:
				continue
			var last := a.distance_to(b) - margin
			if last < margin:
				continue
			var preferred := clampf((stream_axis - a).dot(tangent), margin, last)
			var offset := (steps.get_center() - a).dot(tangent)
			var keepout := steps.size.dot(tangent.abs()) * 0.5 + margin + 0.25
			if absf((steps.get_center() - a).dot(side)) < steps.size.dot(side.abs()) * 0.5 + 0.65:
				if absf(preferred - offset) < keepout:
					var left := offset - keepout
					var right := offset + keepout
					if left < margin and right > last:
						continue
					preferred = left if left >= margin and (right > last or preferred < offset) else right
			var site := GrateSite.new()
			site.basin = basin
			site.edge = i
			site.center = a + tangent * preferred
			site.port_count = ports.size()
			return site
	return null


## После тупиков выбираем разнесённые по этажу развилку и поворот. На длинной сети
## есть место для третьей ниши. При одинаковом seed выбор повторяется.
func _place_grates(sites: Array[GrateSite]) -> void:
	var placed := PackedVector2Array()
	var candidates: Array[GrateSite] = []
	for site in sites:
		if site.port_count == 1:
			site.install()
			placed.append(site.center)
		else:
			candidates.append(site)
	var budget := mini(MAX_SIDE_GRATES, ceili(candidates.size() / 3.0))
	for preferred_ports: int in [3, 2, 0]:
		if budget == 0:
			break
		var best: GrateSite
		var best_distance := GRATE_SPACING
		for site in candidates:
			if preferred_ports != 0 and site.port_count != preferred_ports:
				continue
			var nearest := INF
			for other in placed:
				nearest = minf(nearest, site.center.distance_to(other))
			if nearest >= best_distance:
				best = site
				best_distance = nearest
		if best != null:
			best.install()
			placed.append(best.center)
			candidates.erase(best)
			budget -= 1


## Верхняя площадка выходит на сухой берег даже у широкого устья канала.
func _bank_steps(bowl: Rect2, ports: Array[Vector2i], stream_axis: Vector2, quay: bool) -> Area:
	var side := Vector2i.LEFT if quay else Vector2i.UP
	if not quay and ports.has(side):
		for other: Vector2i in [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.LEFT]:
			if not ports.has(other):
				side = other
				break
	var along := Vector2(side)
	var across := Vector2(absf(along.y), absf(along.x))
	var breadth := bowl.size.dot(across)
	var offset := -minf(breadth * 0.24, maxf(0.0, breadth * 0.5 - 2.05))
	if ports.has(side):
		var mouth := (stream_axis - bowl.get_center()).dot(across)
		offset = mouth + (1.0 if mouth < 0 else -1.0) * (STREAM_HALF + 1.10)
	var edge := bowl.get_center() + along * bowl.size * 0.5 + across * offset
	if ports.has(side):
		var adjacent := Vector2i(across * signf((edge - stream_axis).dot(across)))
		if ports.has(adjacent):
			edge += along * (STREAM_HALF - (edge - stream_axis).dot(along))
	return _bank_step_flight(edge, along, across)


func _bank_step_flight(edge: Vector2, along: Vector2, across: Vector2) -> Area:
	var run := 3.1
	var toe := edge - along * run
	var landing := edge + along * 0.35
	var bounds := Rect2(toe - across * 0.8, Vector2.ZERO).expand(landing + across * 0.8)
	var toe_y := WATER_Y - 0.45
	var gradient := along * (-toe_y / toe.distance_to(landing))
	return _area("BankSteps", _outline(bounds, 0), Kind.SLIP, 0.0, toe_y + gradient.dot(bounds.position - toe), gradient)


func _outline(box: Rect2, cut: float) -> PackedVector2Array:
	var p := box.position
	var e := box.end
	if cut == 0:
		return PackedVector2Array([p, Vector2(e.x,p.y), e, Vector2(p.x,e.y)])
	return PackedVector2Array([Vector2(p.x+cut,p.y), Vector2(e.x-cut,p.y), Vector2(e.x,p.y+cut),
			Vector2(e.x,e.y-cut), Vector2(e.x-cut,e.y), Vector2(p.x+cut,e.y),
			Vector2(p.x,e.y-cut), Vector2(p.x,p.y+cut)])


func _circle_outline(center: Vector2, radius: float, sides := 16) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in sides:
		var angle := TAU * float(i) / sides
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return points


## Кромки прямой полосы совпадают с косяками на обоих концах.
func _ribbon(id: String, path: PackedVector2Array, across: Vector2, half: float, kind: Kind,
		roof: float, base := 0.0) -> Area:
	var polygon := PackedVector2Array()
	for pt in path:
		polygon.append(pt - across * half)
	for i in range(path.size() - 1, -1, -1):
		polygon.append(path[i] + across * half)
	return _area(id, polygon, kind, roof, base)


func _mouth(room: Chamber, direction: Vector2, across: Vector2, offset: float) -> Vector2:
	var axis := 0 if direction.x != 0 else 1
	var point := across * offset
	point[axis] = room.box.end[axis] if direction[axis] > 0 else room.box.position[axis]
	return point


func _water_arm(room: Chamber, door: Vector2, direction: Vector2, across: Vector2) -> void:
	room.water_doors[direction] = door
	if room.gallery_axis < 0:
		_ribbon("ChannelMouth", PackedVector2Array([door-direction*3.6, door]), across, STREAM_HALF, Kind.WATER, 0)


## Сетка в четверть метра оставляет общие кромки пола и коллизии точными.
func _random_station(rng: RandomNumberGenerator, low: float, high: float) -> float:
	var first := ceili(low * 4)
	var last := floori(high * 4)
	return rng.randi_range(first, last) * 0.25 if first <= last else (low + high) * 0.5


## Часть сухих комнат отступает от прямой галереи. Один рукав с боковым входом
## образует Г, два противоположных рукава с общим входом образуют Т.
func _side_passages(rng: RandomNumberGenerator) -> void:
	var neighbors: Dictionary[int, PackedInt32Array] = {}
	for id in network.rooms:
		neighbors[id] = PackedInt32Array()
	for edge in network.edges:
		neighbors[edge.x].append(edge.y)
		neighbors[edge.y].append(edge.x)
	var reserved := [Network.MAIN_STAIR, Network.HIDDEN_STAIR, network.drain_bank,
			network.pump.x, network.pump.y]
	for edge in network.edges:
		if network.section[edge.x] != network.section[edge.y]:
			reserved.append_array([edge.x, edge.y])
	# Сначала размещаем тройники, пока их рукава ещё свободны.
	for arm_count: int in [2, 1]:
		for id in network.rooms:
			if rooms[id].pond or reserved.has(id):
				continue
			var first := rng.randi_range(0, 3)
			for i in 4:
				var side: Vector2i = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP][(first + i) % 4]
				var arms: Array[int] = []
				var clear := true
				for other in neighbors[id]:
					var offset := Network.cell(other) - Network.cell(id)
					if offset == side:
						clear = false
					elif offset != -side:
						arms.append(other)
						if rooms[other].pond or reserved.has(other):
							clear = false
				if clear and arms.size() == arm_count and _side_gallery(id, arms, Vector2(side), rng):
					reserved.append(id)
					reserved.append_array(arms)
					break


func _side_gallery(id: int, arms: Array[int], side: Vector2, rng: RandomNumberGenerator) -> bool:
	_building_section = network.section[id]
	var room := rooms[id]
	var axis := 0 if side.x != 0 else 1
	var across := side.abs()
	var half := rng.randi_range(4, 6) * 0.25
	var low := room.box.position[axis] + half
	var high := room.box.end[axis] - half
	# За стеной сохраняем место для комнаты, а перед ней для короткого бокового хода.
	var depth := 4.5 + half + 1.0
	if side[axis] > 0:
		low = maxf(low, room.box.position[axis] + depth)
	else:
		high = minf(high, room.box.end[axis] - depth)
	for other in arms:
		var toward := Vector2(Network.cell(id) - Network.cell(other))
		var span := rooms[other].ceiling_area.wall_span(toward)
		low = maxf(low, span.x + half + 0.35)
		high = minf(high, span.y - half - 0.35)
	if high < low:
		return false
	var line := _random_station(rng, low, high)
	var old_end := room.box.end
	var back := room.box.position[axis] if side[axis] > 0 else old_end[axis]
	var reach := minf(half + 3.0, absf(line - back) - 4.5)
	var wall := line - side[axis] * reach
	if side[axis] > 0:
		room.box.size[axis] = wall - room.box.position[axis]
	else:
		room.box.position[axis] = wall
		room.box.end = old_end
	room.hub = room.box.get_center()
	room.ceiling_area.bounds = room.box
	room.ceiling_area.polygon = _outline(room.box, 0)
	var station := _random_station(rng, room.box.position[1-axis] + half + 0.5,
			room.box.end[1-axis] - half - 0.5)
	var door := _mouth(room, side, Vector2.ONE - across, station)
	var joint := Chamber.new()
	joint.hub = door + side * reach
	joint.box = Rect2(joint.hub - Vector2.ONE * half, Vector2.ONE * half * 2)
	var y := room.ceiling_area.base
	joint.ceiling_area = _area("Junction", _outline(joint.box, 0), Kind.ROOM, 2.65, y)
	var throat := joint.hub - side * half
	_ribbon("Passage", [door, throat], Vector2.ONE - across, half, Kind.ROOM, 2.65, y)
	var spur := _walk(room, joint, side, [door, throat])
	for other in arms:
		var edge := Network.pair(id, other)
		var along := Vector2(Network.cell(edge.y) - Network.cell(edge.x))
		var a := joint if edge.x == id else rooms[other]
		var b := joint if edge.y == id else rooms[other]
		var start := _mouth(a, along, across, line)
		var finish := _mouth(b, -along, across, line)
		var arm: PackedVector3Array
		if a.ceiling_area.base != b.ceiling_area.base:
			arm = _stepped_passage(a, b, along, start, finish, half, 2.65)
		else:
			_ribbon("Passage", [start, finish], across, half, Kind.ROOM, 2.65, y)
			arm = _walk(a, b, along, [start, finish])
		if edge.x == id:
			walks[edge] = spur + arm.slice(1)
		else:
			var returning := spur.slice(0, -1)
			returning.reverse()
			walks[edge] = arm + returning
	return true


func _passage(edge: Vector2i, wet: bool, rng: RandomNumberGenerator, gate := false) -> void:
	var a := rooms[edge.x]
	var b := rooms[edge.y]
	var direction := Vector2(Network.cell(edge.y) - Network.cell(edge.x))
	var across := Vector2(direction.y, direction.x)
	var half := GALLERY_HALF if wet else rng.randi_range(4, 6) * 0.25
	var stair := edge.x in [Network.MAIN_STAIR, Network.HIDDEN_STAIR] or edge.y in [Network.MAIN_STAIR, Network.HIDDEN_STAIR]
	var middle: float
	if wet:
		var cell := Network.cell(edge.x)
		middle = _columns[cell.x] if across.x != 0 else _rows[cell.y]
	elif stair:
		half = 1.05
		middle = 51.25 if edge.x == Network.MAIN_STAIR else 16.625
	else:
		if edge == Network.pair(network.basin, network.sump):
			half = 2.4
		var face_a := a.ceiling_area.wall_span(direction)
		var face_b := b.ceiling_area.wall_span(-direction)
		var low := maxf(face_a.x, face_b.x)
		var high := minf(face_a.y, face_b.y)
		half = minf(half, (high - low) * 0.5)
		var margin := minf(half + 0.35, (high - low) * 0.5)
		middle = _random_station(rng, low + margin, high - margin)
	var start := _mouth(a, direction, across, middle)
	var finish := _mouth(b, -direction, across, middle)
	var path := PackedVector2Array([start, finish])
	var length := (finish - start).dot(direction)
	var clearance := 3.15 if wet else 2.65
	var earlier := mini(network.section[edge.x], network.section[edge.y])
	var boundary := network.section[edge.x] != network.section[edge.y]
	_building_section = -1 if boundary else earlier
	var first_area := areas.size()
	var stepped := a.ceiling_area.base != b.ceiling_area.base
	if stepped:
		walks[edge] = _stepped_passage(a, b, direction, start, finish, half, clearance)
	else:
		_ribbon("Passage", path, across, half, Kind.ROOM, clearance, a.ceiling_area.base)
	for i in range(first_area, areas.size()):
		areas[i].controlled = boundary
	if boundary and not wet:
		var at_a := network.section[edge.x] == earlier
		var entrance := areas[first_area] if at_a else areas[-1]
		shortcuts.append(Barrier.new(start if at_a else finish, -direction if at_a else direction,
				entrance, maxi(network.section[edge.x], network.section[edge.y])))
	if stepped:
		return
	var passage := areas[first_area]
	passage.carries_stream = wet
	passage.joins_canal_halls = network.has_canal(edge.x) and network.has_canal(edge.y)
	if gate:
		var latch := (start + finish) * 0.5
		marks["Pump"] = Vector3(latch.x, 0, latch.y)
		pump_passage = passage
	if wet:
		_canal_passages[edge] = passage
		_canal_roof(passage, start, finish, across, a.ceiling_area, b.ceiling_area)
		_ribbon("Flow", path, across, STREAM_HALF, Kind.WATER, 0)
		_water_arm(a, start, direction, across)
		_water_arm(b, finish, -direction, across)
		var midpoint := (start + finish) * 0.5
		if boundary:
			var toward := direction if network.section[edge.x] == earlier else -direction
			gates.append(Barrier.new(midpoint, toward, passage, earlier))
		elif length >= 3.2 and bridges.size() < MAX_ROUTE_BRIDGES and bridges.all(func(bridge: Bridge) -> bool:
			return bridge.center.distance_to(midpoint) >= BRIDGE_SPACING):
			bridges.append(Bridge.new(midpoint, across, STREAM_HALF, 1.65))
			path.insert(1, midpoint)
		elif length >= 2.4:
			_plank_sites.append(_plank(midpoint, across))
		var bank := path.duplicate()
		for i in path.size():
			bank[i] -= across * BANK_LINE
			path[i] += across * BANK_LINE
		opposite_banks[edge] = _walk(a, b, direction, bank)
	walks[edge] = _walk(a, b, direction, path)


func _plank(at: Vector2, across: Vector2) -> Bridge:
	return Bridge.new(at, across, STREAM_HALF + 0.45, 0.96)


func _place_planks(rng: RandomNumberGenerator) -> void:
	var count := rng.randi_range(3, 6)
	var crossings := bridges.duplicate()
	for gate in gates:
		var deck := _plank(gate.at - gate.toward * GATE_PLANK_OFFSET, gate.toward.orthogonal())
		crossings.append(deck)
		plank_crossings.append(deck)
	var optional_target := plank_crossings.size() + count
	while not _plank_sites.is_empty() and plank_crossings.size() < optional_target:
		var site: Bridge = _plank_sites.pop_at(rng.randi_range(0, _plank_sites.size() - 1))
		if crossings.all(func(other: Bridge) -> bool: return other.center.distance_to(site.center) >= PLANK_SPACING):
			plank_crossings.append(site)
			crossings.append(site)

	# Добавляем переходы по очереди в самых больших промежутках.
	for room in rooms.values():
		if room.gallery_axis >= 0:
			var across := Vector2.RIGHT if room.gallery_axis == 0 else Vector2.DOWN
			_plank_sites.append(_plank(room.box.get_center(), across))
	for i in 5:
		var best: Bridge
		var best_distance := PLANK_SPACING
		for site in _plank_sites:
			var nearest := INF
			for other in crossings:
				nearest = minf(nearest, site.center.distance_to(other.center))
			if nearest >= best_distance:
				best_distance = nearest
				best = site
		if best == null:
			break
		plank_crossings.append(best)
		crossings.append(best)
	_plank_sites.clear()

	for reach in areas:
		if reach.id != "CanalGallery":
			continue
		var along := 1 - reach.vault_axis
		var length := reach.bounds.size[along]
		if length < 14.0:
			continue
		var intervals := ceili(length / 40.0)
		var across := Vector2.RIGHT if reach.vault_axis == 0 else Vector2.DOWN
		for i in intervals:
			var at := reach.bounds.get_center()
			at[along] = reach.bounds.position[along] + length * (i + 0.5) / intervals
			plank_crossings.append(_plank(at, across))


## У берега марш виден из проёма. Лишняя длина переходит в дальнюю площадку.
func _stepped_passage(a: Chamber, b: Chamber, along: Vector2, start: Vector2, finish: Vector2,
		half: float, clearance: float) -> PackedVector3Array:
	var from_y := a.ceiling_area.base
	var to_y := b.ceiling_area.base
	var across := Vector2(along.y, along.x)
	var length := (finish - start).dot(along)
	var run := roundi(absf(to_y - from_y) / STEP_RISE) * STEP_RUN
	var landing := (length - run) * 0.5
	if from_y == 0.0:
		landing = minf(landing, MIN_LANDING)
	elif to_y == 0.0:
		landing = length - run - minf(landing, MIN_LANDING)
	var first := start.lerp(finish, landing / length)
	var last := start.lerp(finish, (landing + run) / length)
	_ribbon("Landing", [start, first], across, half, Kind.ROOM, clearance, from_y)
	var flight := _ribbon("BranchSteps", [first, last], across, half, Kind.ROOM, clearance, from_y)
	flight.gradient = along * ((to_y - from_y) / run)
	_ribbon("Landing", [last, finish], across, half, Kind.ROOM, clearance, to_y)
	return _walk(a, b, along, [start, first, last, finish], flight)


## Над руслом соединяем своды водных залов по всей ширине обоих берегов.
func _canal_roof(passage: Area, start: Vector2, finish: Vector2, across: Vector2, a: Area, b: Area) -> void:
	var axis := across.max_axis_index()
	passage.vault(axis, GALLERY_SPRING, GALLERY_RISE)
	var cuts: Array[float] = [-GALLERY_HALF, GALLERY_HALF]
	for end_index in 2:
		var room := a if end_index == 0 else b
		var center := start if end_index == 0 else finish
		var profile := room.open_vault(center, axis, GALLERY_HALF, GALLERY_SPRING + GALLERY_RISE)
		for pt in profile:
			if absf(pt.x - center[axis]) < GALLERY_HALF:
				cuts.append(pt.x - center[axis])
	cuts.sort()
	passage.along_axis = 1 - axis
	for end_index in 2:
		var center := start if end_index == 0 else finish
		var room := a if end_index == 0 else b
		var ring := PackedVector3Array()
		var last := -INF
		for offset in cuts:
			if offset - last < 0.0001:
				continue
			last = offset
			var p := center + across * offset
			ring.append(Vector3(p.x, room.ceiling(p), p.y))
		passage.rings.append(ring)


func _walk(a: Chamber, b: Chamber, direction: Vector2, path: PackedVector2Array, flight: Area = null) -> PackedVector3Array:
	var result := PackedVector3Array()
	for pt in a.approach(direction, path[0]):
		result.append(Vector3(pt.x, a.ceiling_area.base, pt.y))
	for i in range(1, path.size() - 1):
		var pt := path[i]
		result.append(Vector3(pt.x, flight.height(pt) if flight != null else a.ceiling_area.base, pt.y))
	var arrival := b.approach(-direction, path[-1])
	arrival.reverse()
	for pt in arrival:
		result.append(Vector3(pt.x, b.ceiling_area.base, pt.y))
	return result


func _drain() -> void:
	var a := rooms[network.sump]
	var b := rooms[network.drain_bank]
	var z := (a.box.get_center().y + b.box.get_center().y) * 0.5
	_rect("RatDrain", a.box.end.x, b.box.position.x, z-0.225, z+0.225, 0.4)
	marks["DrainIn"] = Vector3(a.box.end.x, 0, z)
	marks["DrainOut"] = Vector3(b.box.position.x, 0, z)


## Сначала занимаем длинные ровные переходы тюрьмами. Остальные получают боковые комнаты.
func _corridor_rooms(rng: RandomNumberGenerator) -> void:
	var passages: Array[Area] = []
	var pump := Vector2(marks["Pump"].x, marks["Pump"].z)
	var core := rooms[network.dock].box
	for area in areas:
		if area.id.begins_with("Room") or area.id == "Junction":
			core = core.merge(area.bounds)
		if area.id in ["Passage", "Landing"] and not area.controlled and not area.joins_canal_halls and not area.bounds.has_point(pump):
			passages.append(area)
	var target := rng.randi_range(1, 3)
	var dock := rooms[network.dock].hub
	# Ближайший подходящий коридор ведёт к первой тюрьме, остальные разносим по этажу.
	while prisons.size() < target:
		var best: Area
		var best_score := -INF
		for passage in passages:
			var along := (passage.polygon[1] - passage.polygon[0]).normalized()
			if passage.bounds.size.dot(along) < PRISON_LENGTH + 2.0 * MIN_LANDING:
				continue
			var center := passage.bounds.get_center()
			var half := along * PRISON_LENGTH * 0.5 + along.orthogonal().abs() * (AISLE_HALF + CELL_DEPTH)
			var footprint := Rect2(center - half, half * 2)
			if not core.encloses(footprint) or not _space_free(footprint, passage):
				continue
			var score := -center.distance_squared_to(dock)
			if not prisons.is_empty():
				score = INF
				for hall in prisons:
					score = minf(score, center.distance_squared_to(hall.bounds.get_center()))
			if score > best_score:
				best = passage
				best_score = score
		if best == null:
			_outer_prisons(target - prisons.size(), core)
			break
		passages.erase(best)
		_building_section = best.section
		_prison_in_passage(best)
	# Боковые комнаты и перемычки примыкают к окончательным границам проходов.
	_widen_door_passages(seed_value)
	var hosts: Dictionary[Area, Area] = {}
	for passage in passages:
		_building_section = passage.section
		var along := passage.polygon[0].direction_to(passage.polygon[1])
		var length := passage.bounds.size.dot(along.abs())
		if length < 11.0:
			continue
		var bays := maxi(1, floori(length / 10.0))
		var bay_length := length / bays
		for i in bays:
			var middle := passage.bounds.get_center() + along * ((i + 0.5) * bay_length - length * 0.5)
			var stagger := 1.0 if rng.randf() < 0.5 else -1.0
			for side: float in [-1, 1]:
				var out := along.orthogonal().abs() * side
				var door := middle + out * passage.bounds.size * 0.5
				door += along * stagger * side * _random_station(rng, 0.85, 2.05)
				var room := _place_side_room(passage, door, middle, along, out, bay_length, rng)
				if room != null:
					hosts[room] = passage
	_link_side_rooms(hosts, passages)


func _place_side_room(host: Area, door: Vector2, middle: Vector2, along: Vector2, out: Vector2,
		bay: float, rng: RandomNumberGenerator) -> Area:
	var width := _random_station(rng, 5.75, minf(9.75, bay - 0.75))
	var depth := _random_station(rng, 6.0, 9.5)
	var jamb := SIDE_DOOR_HALF + 0.45
	var offset := (door - middle).dot(along)
	var room_shift := minf((bay - width) * 0.5 - 0.15, width * 0.5 - jamb)
	var shift := clampf(_random_station(rng, -room_shift, room_shift),
			offset - width * 0.5 + jamb, offset + width * 0.5 - jamb)
	var center := door + along * (shift - offset)
	var half := along * width * 0.5
	var box := Rect2(center - half, Vector2.ZERO).expand(center + half + out * depth)
	if not _space_free(box, host):
		return null
	var entrance_offset := out * 0.65
	var inside := door + entrance_offset
	_ribbon("SideDoor", [door, inside], along.abs(), SIDE_DOOR_HALF, Kind.ROOM, DRY_SPRING, host.base)
	var front := center + entrance_offset
	var back := center + out * depth
	var corner := snappedf(rng.randf_range(1.0, 2.0), 0.25)
	var shape := rng.randi_range(0, 3)
	var polygon := PackedVector2Array([front - half, front + half])
	match shape:
		1: # Скосы на дальней стене.
			polygon.append_array([back + half - out * corner, back + half - along * corner,
					back - half + along * corner, back - half - out * corner])
		2: # Ступенчатая ниша в дальнем углу.
			polygon.append_array([back + half - out * corner, back + half - (along + out) * corner,
					back + half - along * corner, back - half])
		3: # Один скошенный угол.
			polygon.append_array([back + half, back - half + along * corner, back - half - out * corner])
		_:
			polygon.append_array([back + half, back - half])
	var room := _area("SideRoom", polygon, Kind.ROOM, rng.randf_range(3.55, 4.35), host.base)
	room.ordinary_room = true
	return room


## Короткий ход соединяет только обращённые друг к другу стены одного яруса.
func _link_side_rooms(hosts: Dictionary[Area, Area], passages: Array[Area]) -> void:
	var targets: Array[Area] = passages.duplicate()
	for room in rooms.values():
		if not room.pond and room.ceiling_area.id.begins_with("Room"):
			targets.append(room.ceiling_area)
	targets.append_array(hosts.keys())
	var linked: Dictionary[Area, bool] = {}
	for source in hosts:
		if linked.has(source):
			continue
		var reach := source.bounds.grow(9.0)
		var nearest := 9.0
		var path := PackedVector2Array()
		var across := Vector2.ZERO
		var neighbor: Area
		for target in targets:
			if target == source or target == hosts[source] or linked.has(target) or target.base != source.base:
				continue
			if not reach.intersects(target.bounds):
				continue
			for out: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
				var axis := out.abs().max_axis_index()
				var a := source.bounds.get_center() + out * source.bounds.size * 0.5
				var b := target.bounds.get_center() - out * target.bounds.size * 0.5
				var gap := (b - a).dot(out)
				if gap < 0.35 or gap >= nearest or target.bounds.size[axis] < 1.7:
					continue
				var first := source.wall_span(out)
				var last := target.wall_span(-out)
				var low := maxf(first.x, last.x) + SIDE_DOOR_HALF + 0.30
				var high := minf(first.y, last.y) - SIDE_DOOR_HALF - 0.30
				if low > high:
					continue
				var tangent := out.orthogonal().abs()
				for station: float in [(low + high) * 0.5, low, high]:
					a[1-axis] = station
					b[1-axis] = station
					var box := Rect2(a - tangent * SIDE_DOOR_HALF, Vector2.ZERO).expand(b + tangent * SIDE_DOOR_HALF)
					if _space_free(box, source, target):
						path = PackedVector2Array([a, b])
						nearest = gap
						across = tangent
						neighbor = target
						break
		if neighbor != null:
			_building_section = source.section
			var link := _ribbon("SideLink", path, across, SIDE_DOOR_HALF, Kind.ROOM, DRY_SPRING, source.base)
			if source.section != neighbor.section:
				link.controlled = true
				source.shortcut_room = true
				neighbor.shortcut_room = true
				var toward := path[0].direction_to(path[1])
				if source.section < neighbor.section:
					toward = -toward
				shortcuts.append(Barrier.new(link.bounds.get_center(), toward, link,
						maxi(source.section, neighbor.section)))
			linked[source] = true
			if hosts.has(neighbor):
				linked[neighbor] = true


func _space_free(box: Rect2, host: Area, target: Area = null) -> bool:
	var envelope := box.grow(0.35)
	for area in areas:
		if area != host and area != target and envelope.intersects(area.bounds):
			return false
	return true


func _prison_in_passage(passage: Area) -> void:
	var along := (passage.polygon[1] - passage.polygon[0]).normalized()
	var across := along.orthogonal().abs()
	var center := passage.bounds.get_center()
	var start := center - along * PRISON_LENGTH * 0.5
	var finish := center + along * PRISON_LENGTH * 0.5
	var mouth := (passage.polygon[1] + passage.polygon[2]) * 0.5
	var half := passage.bounds.size.dot(across) * 0.5
	# Если зал занял часть площадки, её исходный узел сохраняем у самого марша.
	var next := areas.find(passage) + 1
	if passage.id == "Landing" and next < areas.size() and areas[next].id == "BranchSteps":
		var entry := (passage.polygon[0] + passage.polygon[-1]) * 0.5
		_ribbon("Passage", [entry, start], across, half, Kind.ROOM, passage.clearance, passage.base)
		passage.polygon[0] = finish - across * half
		passage.polygon[3] = finish + across * half
	else:
		passage.polygon[1] = start - across * half
		passage.polygon[2] = start + across * half
		_ribbon("Passage", [finish, mouth], across, half, Kind.ROOM, passage.clearance, passage.base)
	passage.bounds = Rect2(passage.polygon[0], Vector2.ZERO).expand(passage.polygon[2])
	_prison(center, along, passage.base)


## Каждый запасной зал получает собственный вход с края основной сети.
func _outer_prisons(count: int, core: Rect2) -> void:
	var sides: Array[Vector2] = [Vector2.LEFT, Vector2.RIGHT, Vector2.UP]
	var placed := 0
	for out in sides:
		if placed == count:
			break
		var face := maxf(core.position.dot(out), core.end.dot(out))
		var longest := 0.0
		var door := Vector2.ZERO
		var base := 0.0
		var setback := AISLE_HALF + CELL_DEPTH + 0.5 if count == 3 else 2.5
		for area in areas:
			if not area.id.begins_with("Room") and area.id != "Junction":
				continue
			for j in area.polygon.size():
				var a := area.polygon[j]
				var b := area.polygon[(j + 1) % area.polygon.size()]
				if not is_equal_approx(a.dot(out), face) or not is_equal_approx(b.dot(out), face):
					continue
				var width := a.distance_to(b)
				var at := (a + b) * 0.5
				var side := out.orthogonal().abs() * (AISLE_HALF + CELL_DEPTH)
				var footprint := Rect2(at - side, Vector2.ZERO).expand(at + side + out * (setback + PRISON_LENGTH))
				if width > longest and _space_free(footprint, area):
					_building_section = area.section
					longest = width
					door = (a + b) * 0.5
					base = area.base
		if longest < 2.2:
			continue
		placed += 1
		var mouth := door + out * setback
		_ribbon("PrisonEntry", [door, mouth], out.orthogonal().abs(), minf(1.1, longest * 0.5),
				Kind.ROOM, 2.55, base)
		_prison(mouth + out * PRISON_LENGTH * 0.5, out.abs(), base)


func _prison(center: Vector2, along: Vector2, base: float) -> void:
	var across := along.orthogonal().abs()
	var start := center - along * PRISON_LENGTH * 0.5
	var hall := _ribbon("PrisonHall", [start, start + along * PRISON_LENGTH], across, AISLE_HALF, Kind.ROOM, 3.60, base)
	hall.vault(across.max_axis_index(), base + 2.65, 0.95)
	prisons.append(hall)
	marks["Prison%02d" % prisons.size()] = Vector3(center.x, base, center.y)
	for i in PRISON_BAYS:
		var station := start + along * BAY_LENGTH * (i + 0.5)
		for sign_value: float in [-1, 1]:
			var out := across * sign_value
			var door := station + out * AISLE_HALF
			var inside := door + out * 0.45
			var throat := _ribbon("CellDoor", [door, inside], along, CELL_DOOR_HALF, Kind.ROOM, 2.65, base)
			throat.vault(along.max_axis_index(), base + 2.14, 0.51)
			var half := along * 1.75
			var box := Rect2(inside - half, Vector2.ZERO).expand(door + out * CELL_DEPTH + half)
			_area("PrisonCell", _outline(box, 0.0), Kind.ROOM, 2.95, base)


func _widen_door_passages(layout_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = layout_seed
	# Марш и обе его площадки расширяются вместе, только если по бокам есть место.
	for i in areas.size():
		var passage := areas[i]
		if passage.carries_stream or passage.id not in ["Passage", "Landing", "BranchSteps", "PrisonEntry", "CanalApproach"]:
			continue
		if rng.randf() >= WIDE_PASSAGE_CHANCE or passage.id == "Landing":
			continue
		var group: Array[Area] = [passage]
		if passage.id == "BranchSteps":
			group = [areas[i - 1], passage, areas[i + 1]]
		var across := passage.polygon[0].direction_to(passage.polygon[-1])
		var extra := WIDE_PASSAGE_HALF - passage.ribbon_half_width()
		if extra <= 0.0:
			continue
		var bounds := group[0].bounds.merge(group[-1].bounds)
		if not _fits_wider_passage(group, bounds, across, extra):
			continue
		for part in group:
			for j in 4:
				part.polygon[j] += across * (extra if j >= 2 else -extra)
			part.bounds = Rect2(part.polygon[0], Vector2.ZERO).expand(part.polygon[2])


func _fits_wider_passage(group: Array[Area], bounds: Rect2, across: Vector2, extra: float) -> bool:
	var center := bounds.get_center()
	var along := across.orthogonal().abs()
	var ends := along * bounds.size * 0.5
	for side: float in [-1, 1]:
		var edge := center + side * across * bounds.size * 0.5
		var strip := Rect2(edge - ends, Vector2.ZERO).expand(edge + ends + side * across * (extra + 0.35))
		var mouth := center + side * (ends + along * 0.01)
		for neighbor in areas:
			if group.has(neighbor):
				continue
			if strip.intersects(neighbor.bounds):
				return false
			# Обе пяты расширенной арки должны выходить на прямую стену комнаты.
			if neighbor.kind == Kind.ROOM and neighbor.contains(mouth):
				var half := across * (WIDE_PASSAGE_HALF - 0.001)
				if not neighbor.contains(mouth - half) or not neighbor.contains(mouth + half):
					return false
	return true


func _dry_vaults() -> void:
	for area in areas:
		if not area.rings.is_empty():
			continue
		var axis: int
		var spring := DRY_SPRING
		var rise := DRY_RISE
		match area.id:
			"Passage", "Landing", "BranchSteps", "PrisonEntry", "CanalApproach", "SideDoor", "SideLink":
				axis = (area.polygon[-1] - area.polygon[0]).abs().max_axis_index()
				if area.id in ["SideDoor", "SideLink"]:
					spring = 2.55
					rise = DRY_SPRING - spring
			"MainLanding", "HiddenLanding":
				axis = 0
			"Junction", "GateDescent", "MainRise1", "MainRise2", "HiddenRise1", "HiddenRise2", "StairEntrance", "Watergate", "M01", "H01", "MainTurn", "HiddenTurn":
				axis = area.bounds.size.min_axis_index()
				if area.gradient != Vector2.ZERO:
					axis = area.gradient.abs().min_axis_index()
			_:
				continue
		area.clearance = spring + rise
		area.vault(axis, area.base + spring, rise)
		if area.id in ["Junction", "MainTurn", "HiddenTurn"]:
			for side: float in [-1, 1]:
				var mouth := area.bounds.get_center()
				mouth[axis] += area.bounds.size[axis] * 0.5 * side
				area.open_vault(mouth, 1-axis, area.bounds.size[1-axis] * 0.5, area.base + spring + rise)


## Боковой свод зала даёт просвет над входом. Размер самого проёма задан от пола.
func _shore_vaults() -> void:
	var halls: Array[Area] = []
	for chamber in rooms.values():
		if chamber.pond:
			halls.append(chamber.ceiling_area)
	var flights: Dictionary[Vector2, Area] = {}
	for area in areas:
		if area.id == "BranchSteps":
			flights[(area.polygon[0] + area.polygon[-1]) * 0.5] = area
			flights[(area.polygon[1] + area.polygon[2]) * 0.5] = area
	for area in areas:
		if area.id not in ["Passage", "Landing", "PrisonEntry"] or not area.rings.is_empty():
			continue
		var ends := [(area.polygon[0] + area.polygon[-1]) * 0.5, (area.polygon[1] + area.polygon[2]) * 0.5]
		for i in 2:
			var at: Vector2 = ends[i]
			var other: Vector2 = ends[1-i]
			var inward := at.direction_to(other)
			for hall in halls:
				if not hall.contains(at - inward * 0.02):
					continue
				var mouth := ShoreMouth.new()
				mouth.at = at
				mouth.inward = inward
				var axis := area.vault_axis
				hall.open_vault(at, axis, area.bounds.size[axis] * 0.5, SHORE_SPRING + SHORE_RISE)
				var length := at.distance_to(other)
				mouth.depth = minf(length, SHORE_TRANSITION)
				var flight := flights.get(other) as Area
				if area.id == "Landing" and flight != null and length < SHORE_TRANSITION:
					mouth.depth = minf(SHORE_TRANSITION, length + flight.bounds.size[1-axis])
					flight.shore_mouths.append(mouth)
				area.shore_mouths.append(mouth)
				break
		if area.shore_mouths.size() == 2:
			for mouth in area.shore_mouths:
				mouth.depth = minf(mouth.depth, area.bounds.size[1-area.vault_axis] * 0.5)
	for area in areas:
		if not area.shore_mouths.is_empty():
			_shore_rings(area)


func _shore_rings(area: Area) -> void:
	var axis := area.vault_axis
	area.along_axis = 1 - axis
	var along := area.along_axis
	var stations := {area.bounds.position[along]: true, area.bounds.end[along]: true}
	for mouth in area.shore_mouths:
		for i in range(1, 5):
			var station := mouth.at[along] + mouth.inward[along] * mouth.depth * i / 4.0
			if station > area.bounds.position[along] and station < area.bounds.end[along]:
				stations[station] = true
	var rows := stations.keys()
	rows.sort()
	for station: float in rows:
		var pt := area.bounds.get_center()
		pt[along] = station
		var blend := 1.0
		for mouth in area.shore_mouths:
			blend = minf(blend, smoothstep(0.0, mouth.depth, mouth.distance_inside(pt)))
		var spring := lerpf(SHORE_SPRING, DRY_SPRING, blend)
		var rise := lerpf(SHORE_RISE, DRY_RISE, blend)
		var ring := PackedVector3Array()
		for rib in area.arch:
			pt[axis] = rib.x
			var fraction := (rib.y - area.base - DRY_SPRING) / DRY_RISE
			var y := area.height(pt) + spring + fraction * rise
			ring.append(Vector3(pt.x, y, pt.y))
		area.rings.append(ring)


## Вторая ветка проходит за северной и восточной стенами сети.
## Один конец сообщается с последней секцией, другой выходит к камерам.
func _branch_canal(rng: RandomNumberGenerator) -> void:
	var c := branch_canal
	var dock := rooms[network.dock].box
	var prison_door := Vector2(dock.end.x, dock.get_center().y)
	var hall_start := prison_door + Vector2.RIGHT * 4.0
	_building_section = 0
	_ribbon("PrisonEntry", [prison_door, hall_start], Vector2.DOWN, SIDE_DOOR_HALF, Kind.ROOM, DRY_SPRING)
	var first_cell := areas.size()
	_prison(hall_start + Vector2.RIGHT * PRISON_LENGTH * 0.5, Vector2.RIGHT, 0)
	c.host = prisons[0]
	var cells := areas.slice(first_cell).filter(func(area: Area) -> bool: return area.id == "PrisonCell")
	var cell: Area = cells[rng.randi_range(0, cells.size() - 1)]
	var spawn := cell.bounds.get_center()
	marks["StartCell"] = Vector3(spawn.x, 0, spawn.y)
	c.door = hall_start + Vector2.RIGHT * PRISON_LENGTH

	var inlet := rooms[network.inlet]
	c.source_hall = inlet.ceiling_area
	c.mouth = Vector2(inlet.box.get_center().x, inlet.box.position.y)
	var north := c.mouth.y
	for area in areas:
		north = minf(north, area.bounds.position.y)
		if area.id == "Basin" and inlet.box.has_point(area.bounds.get_center()):
			c.source = area
	if c.source.grate_edge >= 0:
		var i := c.source.grate_edge
		if (c.source.polygon[(i+1) % c.source.polygon.size()] - c.source.polygon[i]).normalized().orthogonal().is_equal_approx(c.out):
			c.replaces_grate = true
			c.source.grate_edge = -1
	c.corner = Vector2(c.mouth.x, north - 12.0)
	c.east_bend = Vector2(c.door.x + 10.0, c.corner.y)
	c.end = Vector2(c.east_bend.x, c.door.y + 2.0)
	_building_section = network.section_count
	var first := _canal_reach(c.mouth, c.corner - c.out * GALLERY_HALF, c.out)
	c.source_hall.open_vault(c.mouth, first.vault_axis, GALLERY_HALF, GALLERY_SPRING + GALLERY_RISE, GALLERY_SPRING)
	for pt in first.arch:
		c.profile.append(Vector2(pt.x - c.mouth.x, pt.y))
	gates.append(Barrier.new(c.mouth + c.out * 3.0, c.out, first, network.section_count - 1))
	var corners: Array[Area] = []
	for bend in [c.corner, c.east_bend]:
		corners.append(_area("CanalCorner", _outline(Rect2(bend - Vector2.ONE * GALLERY_HALF,
				Vector2.ONE * GALLERY_HALF * 2), 0), Kind.ROOM, GALLERY_SPRING + GALLERY_RISE))
	canal_route[first] = c.out
	canal_route[corners[0]] = (c.out + Vector2.RIGHT).normalized()
	var middle := _canal_reach(c.corner + Vector2.RIGHT * GALLERY_HALF, c.east_bend + Vector2.LEFT * GALLERY_HALF, Vector2.RIGHT)
	canal_route[middle] = Vector2.RIGHT
	canal_route[corners[1]] = (Vector2.RIGHT + Vector2.DOWN).normalized()
	var last := _canal_reach(c.east_bend + Vector2.DOWN * GALLERY_HALF, c.end, Vector2.DOWN)
	canal_route[last] = Vector2.DOWN
	_ribbon("BranchFlow", [c.mouth - c.out * 2.45, c.corner + c.out * STREAM_HALF], Vector2.RIGHT, STREAM_HALF, Kind.WATER, 0)
	_ribbon("BranchFlow", [c.corner + Vector2.RIGHT * STREAM_HALF, c.east_bend + Vector2.RIGHT * STREAM_HALF],
			Vector2.DOWN, STREAM_HALF, Kind.WATER, 0)
	var head := c.end + Vector2.UP * 2.0
	_ribbon("BranchFlow", [c.east_bend + Vector2.DOWN * STREAM_HALF, head], Vector2.RIGHT, STREAM_HALF, Kind.WATER, 0)
	_bank_step_flight(head, Vector2.DOWN, Vector2.RIGHT)
	c.approach = _ribbon("CanalApproach", [c.approach_start(), c.door], Vector2.DOWN, 1.2, Kind.ROOM, DRY_SPRING + DRY_RISE)
	gates.sort_custom(func(a: Barrier, b: Barrier) -> bool: return a.section < b.section)


func _canal_reach(start: Vector2, finish: Vector2, along: Vector2) -> Area:
	var across := along.orthogonal().abs()
	var reach := _ribbon("CanalGallery", [start, finish], across, GALLERY_HALF, Kind.ROOM, 0)
	reach.vault(across.max_axis_index(), GALLERY_SPRING, GALLERY_RISE)
	return reach


func _stairs() -> void:
	_rect("GateDescent", 49, 53.5, 3.5, 9.5, 3.25, Kind.ROOM, -1.92, Vector2(0, 0.32))
	_rect("Watergate", 49, 53.5, 0.5, 3.5, 3.25, Kind.ROOM, -1.92)
	_rect("MainRise1", 53.5, 62.5, 0.5, 3.5, 3.25, Kind.ROOM, -1.92, Vector2(0.44, 0))
	_rect("MainTurn", 62.5, 67, 0.5, 3.5, 3.25, Kind.ROOM, 2.04)
	var main_top := 12.5 - MIN_LANDING
	_rect("MainRise2", 62.5, 67, 3.5, main_top, 3.25, Kind.ROOM, 2.04, Vector2(0, 3.96 / (main_top - 3.5)))
	_rect("MainLanding", 62.5, 67, main_top, 12.5, 3.25, Kind.ROOM, 6)
	_rect("M01", 62.5, 67, 12.5, 18.5, 3.25, Kind.ROOM, 6)
	marks["M01_threshold"] = Vector3(64.75, 6, 15.5)
	marks["M01_u"] = Vector3(64.75, 6, 17)
	marks["M01_d"] = Vector3(64.75, 6, 14)
	_rect("HiddenRise1", 15.5, 17.75, 51, 57, 2.55, Kind.ROOM, 0, Vector2(0, 0.5))
	_rect("HiddenTurn", 15.5, 17.75, 57, 61, 2.55, Kind.ROOM, 3)
	var hidden_top := 67.0 - MIN_LANDING
	_rect("HiddenRise2", 15.5, 17.75, 61, hidden_top, 2.55, Kind.ROOM, 3, Vector2(0, 3.0 / (hidden_top - 61)))
	_rect("HiddenLanding", 15.5, 17.75, hidden_top, 67, 2.55, Kind.ROOM, 6)
	_rect("HiddenRoom", 4.5, 14.5, 61.75, 70, 3.2, Kind.ROOM, 6)
	_rect("H01", 5.5, 17.75, 67, 70, 2.75, Kind.ROOM, 6)
	marks["H01_threshold"] = Vector3(10, 6, 68.5)
	marks["H01_u"] = Vector3(8.5, 6, 68.5)
	marks["H01_d"] = Vector3(11.5, 6, 68.5)
