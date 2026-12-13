extends SceneTree
## Граф и проекция плана на XZ. Карта строится до сборки трёхмерной сцены.

const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const Network := preload("res://scenes/test/f01_sewer/network.gd")
const BACK := "#172531"
const GRID := "#344552"
const LAND := "#dee6eb"
const WATER := "#28afe3"
const DOCK := "#ffad53"
const ORIGIN := Vector2(47, 90)
const SIDE := 480.0

var svg := PackedStringArray()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].begins_with("--seed=") or not args[0].substr(7).is_valid_int() or int(args[0].substr(7)) < 0:
		printerr("Usage: godot --headless --script tools/map.gd -- --seed=19")
		quit(1)
		return
	var n := int(args[0].substr(7))
	var plan := Plan.new(n, true)
	if not plan.progression_reachable:
		printerr("No route through the sections. The scene would use seed 19.")
		quit(1)
		return

	svg.append('<svg xmlns="http://www.w3.org/2000/svg" width="1160" height="680" viewBox="0 0 1160 680">')
	svg.append('<rect width="100%%" height="100%%" fill="%s"/>' % BACK)
	line(Vector2(574, 32), Vector2(574, 580), GRID, 2)
	graph(plan.network)
	floor_plan(plan)
	legend(n)
	svg.append("</svg>")

	var path := "user://map-%d.svg" % n
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null or not file.store_string("\n".join(svg) + "\n"):
		printerr("Cannot write ", path)
		quit(1)
		return
	file.close()
	print(ProjectSettings.globalize_path(path))
	quit()


func graph(net: Network) -> void:
	label(46, 53, "Граф комнат", 28)
	label(432, 52, "%d × %d" % [Network.SIDE, Network.SIDE])
	var step := SIDE / (Network.SIDE - 1)
	for i in Network.SIDE:
		var x := ORIGIN + Vector2.RIGHT * step * i
		var y := ORIGIN + Vector2.DOWN * step * i
		line(x, x + Vector2.DOWN * SIDE, GRID, 1.2)
		line(y, y + Vector2.RIGHT * SIDE, GRID, 1.2)
	for edge in net.edges:
		var wet := net.edges[edge] == Network.CANAL
		var a := ORIGIN + Vector2(Network.cell(edge.x)) * step
		var b := ORIGIN + Vector2(Network.cell(edge.y)) * step
		line(a, b, WATER if wet else LAND, 5.0 if wet else 2.4)
	for id in net.rooms:
		var at := ORIGIN + Vector2(Network.cell(id)) * step
		circle(at, 4, LAND)
		if id == net.dock:
			dock(at)


func floor_plan(plan: Plan) -> void:
	var bounds := plan.areas[0].bounds
	for area in plan.areas:
		bounds = bounds.merge(area.bounds)
	var scale := minf(504 / bounds.size.x, SIDE / bounds.size.y)
	var offset := Vector2(866, 330) - bounds.get_center() * scale
	label(619, 53, "План уровня", 28)
	line(Vector2(1050 - 50 * scale, 45), Vector2(1050, 45), LAND, 3)
	label(1062, 52, "50 м")

	# Вода перекрывает пол, спуски и настилы перекрывают воду.
	for kind in [Plan.Kind.ROOM, Plan.Kind.WATER, Plan.Kind.SLIP]:
		for area in plan.areas:
			if area.kind != kind:
				continue
			var points := PackedStringArray()
			for v in area.polygon:
				var point := offset + scale * v
				points.append("%.2f,%.2f" % [point.x, point.y])
			var color := WATER if kind == Plan.Kind.WATER else LAND
			svg.append('<polygon fill="%s" stroke="%s" stroke-width="0.4" points="%s"/>' % [color, color, " ".join(points)])
	for bridge: Plan.Bridge in plan.bridges + plan.plank_crossings:
		var middle := offset + scale * bridge.center
		var span := scale * bridge.span * bridge.across
		line(middle - span, middle + span, LAND, scale * bridge.width)
	dock(offset + scale * plan.rooms[plan.network.dock].box.get_center())


func legend(n: int) -> void:
	line(Vector2(40, 606), Vector2(1120, 606), GRID, 2)
	label(46, 649, "Зерно %d" % n)
	line(Vector2(620, 641), Vector2(657, 641), LAND, 3.5)
	label(669, 649, "Суша")
	line(Vector2(791, 641), Vector2(828, 641), WATER, 5)
	label(840, 649, "Вода")
	dock(Vector2(986, 641))
	label(1010, 649, "Причал")


func dock(at: Vector2) -> void:
	circle(at, 11, BACK)
	circle(at, 9, DOCK)
	circle(at, 4.5, BACK)


func label(x: int, y: int, value: String, size := 23) -> void:
	svg.append('<text x="%d" y="%d" fill="%s" font-family="sans-serif" font-size="%d">%s</text>' % [
		x, y, LAND, size, value.xml_escape()
	])


func line(a: Vector2, b: Vector2, color: String, width: float) -> void:
	svg.append('<path d="M%.2f %.2f L%.2f %.2f" stroke="%s" stroke-width="%.2f"/>' % [
		a.x, a.y, b.x, b.y, color, width
	])


func circle(at: Vector2, radius: float, color: String) -> void:
	svg.append('<circle cx="%.2f" cy="%.2f" r="%.2f" fill="%s"/>' % [at.x, at.y, radius, color])
