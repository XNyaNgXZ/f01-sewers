@tool
extends RefCounted
## Временная схема F01. Рёбра соединяют соседние помещения, часть из них несёт воду.

const SIDE := 16
const ROOM_COUNT := 138
const MAIN_STAIR := 3 * SIDE + 7
const HIDDEN_STAIR := 6 * SIDE + 5
const DRY := 0
const CANAL := 1

var rooms: Array[int] = []
var edges: Dictionary[Vector2i, int] = {}
var inlet: int
var basin: int
var sump: int
var drain_bank: int
var long_pool: int
var dock: int
var section: Dictionary[int, int] = {}
var gates: Array[Vector2i] = []
var section_count: int
var pump: Vector2i
var _grid := AStar2D.new()
var _present: Dictionary[int, bool] = {}


static func cell(id: int) -> Vector2i:
	return Vector2i(id % SIDE, floori(float(id) / SIDE))


static func pair(a: int, b: int) -> Vector2i:
	return Vector2i(mini(a, b), maxi(a, b))


func _init(rng: RandomNumberGenerator) -> void:
	var sites: Array[int] = []
	for z in range(2, SIDE - 5):
		for x in range(2, SIDE - 2):
			var site := z * SIDE + x
			var reserved := [site, site + SIDE, site + SIDE + 1, site - 1, site + SIDE * 2, site + 1]
			if not reserved.has(MAIN_STAIR) and not reserved.has(HIDDEN_STAIR):
				sites.append(site)
	basin = sites[rng.randi_range(0, sites.size() - 1)]
	sump = basin + SIDE
	drain_bank = sump + 1
	# Русло достигает северного, южного и восточного краёв, сухая ветка выходит к западному.
	inlet = rng.randi_range(0, 3)
	long_pool = rng.randi_range(2, SIDE - 5) + SIDE * (SIDE - 1)
	dock = SIDE - 1 + SIDE * rng.randi_range(SIDE - 3, SIDE - 1)
	var west_room := SIDE * rng.randi_range(2, SIDE - 3)
	for id in SIDE * SIDE:
		_grid.add_point(id, Vector2(cell(id)), rng.randf_range(1.0, 4.0))
	for id in SIDE * SIDE:
		for neighbor: int in [id + 1, id + SIDE]:
			if neighbor >= SIDE * SIDE or cell(id).distance_squared_to(cell(neighbor)) != 1:
				continue
			var edge := pair(id, neighbor)
			if edge == pair(sump, drain_bank):
				continue
			if id == MAIN_STAIR or neighbor == MAIN_STAIR:
				if edge != pair(MAIN_STAIR, MAIN_STAIR + SIDE):
					continue
			if id == HIDDEN_STAIR or neighbor == HIDDEN_STAIR:
				if edge != pair(HIDDEN_STAIR, HIDDEN_STAIR - SIDE):
					continue
			_grid.connect_points(id, neighbor)

	_grid.set_point_disabled(basin)
	_grid.set_point_disabled(sump)
	var west := basin - 1
	var junction := basin + SIDE * 2
	_trail(inlet, west, CANAL)
	_trail(west, junction, CANAL)
	_trail(junction, long_pool, CANAL)
	_trail(long_pool, dock, CANAL)
	_trail(junction, basin + 1, CANAL)
	_grid.set_point_disabled(basin, false)
	_grid.set_point_disabled(sump, false)
	_join(west, basin, DRY)
	_join(basin, sump, DRY)
	for goal: int in [drain_bank, MAIN_STAIR, HIDDEN_STAIR, west_room]:
		var closest := rooms[0]
		for id in rooms:
			if cell(goal).distance_squared_to(cell(id)) < cell(goal).distance_squared_to(cell(closest)):
				closest = id
		_trail(closest, goal, DRY)

	var frontier: Array[Vector2i] = []
	for id in rooms:
		_frontier(id, frontier)
	while rooms.size() < ROOM_COUNT:
		var index := rng.randi_range(0, frontier.size() - 1)
		var edge := frontier[index]
		frontier[index] = frontier.back()
		frontier.pop_back()
		if not _present.has(edge.y):
			_join(edge.x, edge.y, DRY)
			_frontier(edge.y, frontier)

	var spare: Array[Vector2i] = []
	var degree := {}
	for id in rooms:
		degree[id] = 0
		for other in _grid.get_point_connections(id):
			if other > id and _present.has(other) and not edges.has(pair(id, other)):
				spare.append(pair(id, other))
	for edge in edges:
		degree[edge.x] += 1
		degree[edge.y] += 1
	for i in range(spare.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := spare[i]
		spare[i] = spare[j]
		spare[j] = tmp
	# Один из соседних проёмов остаётся для открываемой насосной.
	var target := mini(ROOM_COUNT - 1 + rng.randi_range(27, 39), edges.size() + spare.size() - 1)
	for pass_index in 2:
		for edge in spare:
			if edges.size() >= target:
				break
			if edges.has(edge) or (pass_index == 0 and degree[edge.x] > 1 and degree[edge.y] > 1):
				continue
			_join(edge.x, edge.y, DRY)
			degree[edge.x] += 1
			degree[edge.y] += 1
	for edge in spare:
		if not edges.has(edge):
			pump = edge
			break

	_branch_canals(rng)
	_divide_sections(rng)


## Секции растут от последовательных участков одного водного пути.
func _divide_sections(rng: RandomNumberGenerator) -> void:
	var water := AStar2D.new()
	for id in rooms:
		water.add_point(id, Vector2(cell(id)))
	for edge in edges:
		if edges[edge] == CANAL:
			water.connect_points(edge.x, edge.y)
	var spine := water.get_id_path(dock, inlet)
	section_count = rng.randi_range(4, 5)
	var queue := spine.duplicate()
	for i in spine.size():
		var id := int(spine[i])
		section[id] = floori(float(i * section_count) / spine.size())
		if i > 0 and section[id] != section[spine[i-1]]:
			gates.append(pair(spine[i-1], id))
	var index := 0
	while index < queue.size():
		var id := queue[index]
		index += 1
		for other in _grid.get_point_connections(id):
			if not section.has(other) and edges.has(pair(id, other)):
				section[other] = section[id]
				queue.append(other)
	# У каждого водного рубежа один проход. Сухие петли получают засовы.
	for edge: Vector2i in edges.keys():
		if edges[edge] == CANAL and section[edge.x] != section[edge.y] and edge not in gates:
			edges.erase(edge)


## Разбиваем самые длинные прямые боковыми рукавами по существующим проходам.
func _branch_canals(rng: RandomNumberGenerator) -> void:
	var reserved := [dock, inlet, long_pool, basin, sump, drain_bank, pump.x, pump.y,
			MAIN_STAIR, HIDDEN_STAIR, MAIN_STAIR + SIDE, HIDDEN_STAIR - SIDE]
	for branch in rng.randi_range(5, 8):
		var best := -INF
		var start := -1
		var next := -1
		for id in rooms:
			if id in reserved:
				continue
			var ports := canal_directions(id)
			if ports.size() != 2 or ports[0] != -ports[1]:
				continue
			var run := 0
			for port in ports:
				var step := port.x + port.y * SIDE
				var cursor := id
				while edges.get(pair(cursor, cursor + step), DRY) == CANAL:
					run += 1
					cursor += step
			for other in _grid.get_point_connections(id):
				if other in reserved or not edges.has(pair(id, other)) or has_canal(other):
					continue
				var score := run + rng.randf_range(0, 3)
				if score > best:
					best = score
					start = id
					next = other
		if start < 0:
			break
		edges[pair(start, next)] = CANAL
		var tip := next
		for segment in rng.randi_range(1, 3):
			var options: Array[int] = []
			for other in _grid.get_point_connections(tip):
				if other not in reserved and edges.get(pair(tip, other), -1) == DRY and not has_canal(other):
					options.append(other)
			if options.is_empty():
				break
			var target := options[rng.randi_range(0, options.size() - 1)]
			edges[pair(tip, target)] = CANAL
			tip = target


func has_canal(id: int) -> bool:
	for other in _grid.get_point_connections(id):
		if edges.get(pair(id, other), DRY) == CANAL:
			return true
	return false


func canal_directions(id: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for other in _grid.get_point_connections(id):
		if edges.get(pair(id, other), DRY) == CANAL:
			result.append(cell(other) - cell(id))
	return result


func _trail(a: int, b: int, kind: int) -> void:
	var path := _grid.get_id_path(a, b)
	for i in range(1, path.size()):
		_join(path[i - 1], path[i], kind)


func _join(a: int, b: int, kind: int) -> void:
	var edge := pair(a, b)
	edges[edge] = maxi(edges.get(edge, DRY), kind)
	for id: int in [a, b]:
		if not _present.has(id):
			_present[id] = true
			rooms.append(id)


func _frontier(id: int, result: Array[Vector2i]) -> void:
	for other in _grid.get_point_connections(id):
		if not _present.has(other):
			result.append(Vector2i(id, other))
