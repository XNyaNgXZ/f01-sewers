extends SceneTree

const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const Network := preload("res://scenes/test/f01_sewer/network.gd")

# Число рёбер и каналов в трёх контрольных раскладках.
const COUNTS := {5: Vector2i(165, 54), 19: Vector2i(172, 47), 42: Vector2i(170, 58)}


func _initialize() -> void:
	print("seed\trooms\tedges\tcanals\tsections\tvisited\tsteps\tends")
	var seeds := range(1, 33)
	seeds.append(42)
	for n: int in seeds:
		var error := check(n)
		if not error.is_empty():
			printerr("Seed %d: %s" % [n, error])
			quit(1)
			return
	quit(0)


func check(n: int) -> String:
	# Проверяем исходный план, до подстановки запасного зерна в сцене.
	var plan := Plan.new(n, true)
	var net := plan.network
	if not plan.progression_reachable:
		return "No route through the sections"
	if net.rooms.size() != Network.ROOM_COUNT or not net.section_count in [4, 5]:
		return "Unexpected room or section count"

	var neighbors := {}
	for id in net.rooms:
		if neighbors.has(id) or not net.section.has(id):
			return "Duplicate or unassigned room %d" % id
		neighbors[id] = []
	for edge in net.edges:
		if not neighbors.has(edge.x) or not neighbors.has(edge.y):
			return "Unknown room on edge %s" % edge
		if Network.cell(edge.x).distance_squared_to(Network.cell(edge.y)) != 1:
			return "Nonadjacent rooms on edge %s" % edge
		neighbors[edge.x].append(edge.y)
		neighbors[edge.y].append(edge.x)

	# Поиск в ширину от причала. Проход насосной не входит в net.edges.
	var distance := {net.dock: 0}
	var queue: Array[int] = [net.dock]
	var head := 0
	while head < queue.size():
		var id := queue[head]
		head += 1
		for other: int in neighbors[id]:
			if not distance.has(other):
				distance[other] = distance[id] + 1
				queue.append(other)
	if distance.size() != neighbors.size() or not distance.has(net.inlet):
		return "Disconnected network"
	var ends := 0
	for links: Array in neighbors.values():
		if links.size() == 1:
			ends += 1

	var canals := net.edges.values().count(Network.CANAL)
	if COUNTS.has(n):
		if Vector2i(net.edges.size(), canals) != COUNTS[n]:
			return "Edge or canal count changed"
		var repeat := Plan.new(n, true)
		if net.edges != repeat.network.edges or net.section != repeat.network.section:
			return "Network changed on the second run"
		for id in net.rooms:
			if plan.rooms[id].box != repeat.rooms[id].box:
				return "Room %d changed on the second run" % id
	print("%d\t%d\t%d\t%d\t%d\t\t%d\t%d\t%d" % [
		n, net.rooms.size(), net.edges.size(), canals, net.section_count,
		distance.size(), distance[net.inlet], ends
	])
	return ""
