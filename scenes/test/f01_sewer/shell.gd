@tool
extends RefCounted
## Временная оболочка свободного объёма. Разрез по вершинам и пересечениям
## контуров даёт общие кромки пола, русла и настоящих проёмов.

const GratePanel := preload("res://scripts/level/grate_panel.gd")
const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const WICKET_WIDTH := 1.56
const WICKET_HEIGHT := 2.24
const BridgeMesh := preload("res://scenes/test/f01_sewer/bridge_mesh.gd")
const BankRim := preload("res://scenes/test/f01_sewer/bank_rim.gd")
const GrateScene := preload("res://scenes/test/f01_sewer/channel_grate.tscn")
const SkylightScene := preload("res://scenes/test/f01_sewer/rooms/grated_skylight.tscn")
const MASONRY := preload("res://white.tres")
const WATER_MATERIAL := preload("res://water.tres")
const WALL := Color.WHITE
enum Brickwork { STONE, SALT, MOSS, PLAIN }
const WALL_MATERIAL := Brickwork.STONE
const PRISON_PILLAR_INSET := 0.17
const ROOM_WALLS := {
	"CanalGallery": Brickwork.SALT, "CanalCorner": Brickwork.SALT,
	"Корневой пролом": Brickwork.PLAIN, "Галерея керамических труб": Brickwork.PLAIN,
	"Ливневый колодец под площадью": Brickwork.MOSS,
}
# Размеры исходных сеток кладки задают отступы геометрических выемок.
const BRICK_GRID := {Brickwork.STONE: Vector2(113,96), Brickwork.SALT: Vector2(114,89),
	Brickwork.MOSS: Vector2(115,96)}
# Границы целых кирпичей в UV конкретного рисунка, по центру швов.
const BRICKS := {
	WALL_MATERIAL: [Rect2(0.275, 0.50, 0.45, 0.32), Rect2(0.47, 0.82, 0.31, 0.34),
		Rect2(0.015, 0.16, 0.97, 0.34)],
	ROOM_WALLS["CanalGallery"]: [Rect2(0.46, 0.14, 0.27, 0.19), Rect2(0.16, 0.33, 0.25, 0.20),
		Rect2(0.14, 0.54, 0.50, 0.20), Rect2(0.45, 0.75, 0.32, 0.18)],
	ROOM_WALLS["Ливневый колодец под площадью"]: [Rect2(0.26, 0.51, 0.48, 0.32),
		Rect2(0.38, 0.82, 0.39, 0.35)],
}
const PRECISION := 0.0001
const CEILING_BRICK_DEPTH := Vector2(0.12, 0.28)
const WALL_BRICK_DEPTH := Vector2(0.10, 0.18)

class Section:
	var room: Plan.Area
	var skylight: Plan.Area
	var slip: Plan.Area
	var water: Plan.Area

	func floor_y(p: Vector2) -> float:
		if slip != null:
			return slip.height(p)
		return Plan.BED_Y if water != null else room.height(p)

	func roof_y(p: Vector2) -> float:
		return skylight.ceiling(p) if skylight != null else room.ceiling(p)

class Edge:
	var a: Vector2
	var b: Vector2
	var low: Vector2
	var high: Vector2
	var split_only := false
	# Расстояние вдоль исходного контура в метрах сохраняется после разрезов.
	var v_origin := 0.0
	var course_start := 0.0
	var course_scale := 1.0
	var tangent: Vector2
	var grate_mouth := false
	var skip_wall := false
	var cuts: Array[float] = [0.0, 1.0]

	func _init(start: Vector2, end: Vector2) -> void:
		# Совпадающие стены и косяки делят кромки ещё до поиска пересечений.
		a = start.snappedf(PRECISION)
		b = end.snappedf(PRECISION)
		# Храним оба конца интервала напрямую. Восстановление конца через длину
		# могло отбросить касание стены с крайней точкой дуги.
		tangent = a.direction_to(b)
		low = a.min(b)
		high = a.max(b)

	func z_at(x: float) -> float:
		return lerpf(a.y, b.y, (x - a.x) / (b.x - a.x))

	func station_z(x: float) -> float:
		if x == snappedf(a.x, PRECISION):
			return snappedf(a.y, PRECISION)
		if x == snappedf(b.x, PRECISION):
			return snappedf(b.y, PRECISION)
		return snappedf(z_at(x), PRECISION)

var plan: Plan
var bank_rim := BankRim.new()
const RENDER_CELL := 18.0
var _cells: Dictionary[Vector2i, Dictionary] = {}
var _occluder_vertices := PackedVector3Array()
var _occluder_indices := PackedInt32Array()
const SHORE_REACH := 4.0
var shore_weights: Dictionary[Vector2, float] = {}
var collision := PackedVector3Array()
const BUCKET_SIZE := 12.0
var _buckets := {}
var passage_bounds: Dictionary[Plan.Area, Rect2] = {}
var doorways: Array[Plan.Area] = []


## У стены комнаты широкий коридор заканчивается узким арочным проёмом.
## По этому объёму оболочка строит и видимую кладку, и её коллизию.
func cut_doorway(passage: Plan.Area, inward: Vector2, depth: float, crown: PackedVector2Array) -> void:
	var axis := inward.abs().max_axis_index()
	var across := 1 - axis
	var wall := passage.bounds.get_center() + inward * passage.bounds.size[axis] * 0.5
	var back := wall - inward * depth
	var remaining: Rect2 = passage_bounds.get(passage, passage.bounds)
	var low := remaining.position
	var high := remaining.end
	if inward[axis] > 0.0:
		high[axis] = back[axis]
	else:
		low[axis] = back[axis]
	passage_bounds[passage] = Rect2(low, high - low)

	var jamb := Plan.Area.new()
	jamb.id = passage.id
	jamb.kind = Plan.Kind.ROOM
	jamb.vault_axis = across
	var a := wall
	var b := back
	a[across] += crown[0].x
	b[across] += crown[-1].x
	jamb.bounds = Rect2(a, Vector2.ZERO).expand(b)
	jamb.base = passage.height(jamb.bounds.position)
	jamb.gradient = passage.gradient
	jamb.clearance = passage.clearance
	jamb.joins_canal_halls = passage.joins_canal_halls
	jamb.polygon = PackedVector2Array([jamb.bounds.position, Vector2(jamb.bounds.end.x, jamb.bounds.position.y),
			jamb.bounds.end, Vector2(jamb.bounds.position.x, jamb.bounds.end.y)])
	for point in crown:
		jamb.arch.append(Vector2(wall[across] + point.x, point.y))
	doorways.append(jamb)


func section(p: Vector2) -> Section:
	var result := Section.new()
	var bucket := Vector2i((p / BUCKET_SIZE).floor())
	for area: Plan.Area in _buckets.get(bucket, []):
		if passage_bounds.has(area) and not passage_bounds[area].has_point(p):
			continue
		if not area.contains(p):
			continue
		match area.kind:
			Plan.Kind.ROOM:
				if result.room == null or area.clearance > result.room.clearance:
					result.room = area
			Plan.Kind.WATER: result.water = area
			Plan.Kind.SLIP: result.slip = area
			Plan.Kind.SKYLIGHT: result.skylight = area
	return result


var recess_bounds: Array[AABB] = []
var arch_buckets := {}


func _reserve_arch(bounds: AABB) -> void:
	var first := Vector2i((Vector2(bounds.position.x, bounds.position.z) / BUCKET_SIZE).floor())
	var last := Vector2i((Vector2(bounds.end.x, bounds.end.z) / BUCKET_SIZE).floor())
	for x in range(first.x, last.x + 1):
		for z in range(first.y, last.y + 1):
			var key := Vector2i(x, z)
			if not arch_buckets.has(key):
				arch_buckets[key] = []
			arch_buckets[key].append(bounds)


func _overlaps_arch(bounds: AABB) -> bool:
	var first := Vector2i((Vector2(bounds.position.x, bounds.position.z) / BUCKET_SIZE).floor())
	var last := Vector2i((Vector2(bounds.end.x, bounds.end.z) / BUCKET_SIZE).floor())
	for x in range(first.x, last.x + 1):
		for z in range(first.y, last.y + 1):
			for frame: AABB in arch_buckets.get(Vector2i(x, z), []):
				if frame.intersects(bounds):
					return true
	return false


# Отрезки устьев включают всю ширину арки, в том числе кладку над берегами.
var canal_arch_spans := {}


func _index_canal_arch(a: Vector2, b: Vector2) -> void:
	var bounds := Rect2(a, Vector2.ZERO).expand(b).grow(3.0)
	var first := Vector2i((bounds.position / BUCKET_SIZE).floor())
	var last := Vector2i((bounds.end / BUCKET_SIZE).floor())
	for x in range(first.x, last.x + 1):
		for z in range(first.y, last.y + 1):
			var key := Vector2i(x, z)
			if not canal_arch_spans.has(key):
				canal_arch_spans[key] = []
			canal_arch_spans[key].append(PackedVector2Array([a, b]))


func _canal_arch_weight(p: Vector2) -> float:
	var nearest := 3.0
	for span: PackedVector2Array in canal_arch_spans.get(Vector2i((p / BUCKET_SIZE).floor()), []):
		nearest = minf(nearest, p.distance_to(Geometry2D.get_closest_point_to_segment(p, span[0], span[1])))
	return 1.0 - smoothstep(0.75, 3.0, nearest)


func build(input: Plan, mesh_node: MeshInstance3D) -> void:
	plan = input
	for area in plan.areas:
		if area.grate_edge >= 0:
			_index_canal_arch(area.polygon[area.grate_edge], area.polygon[(area.grate_edge + 1) % area.polygon.size()])
		if area.carries_stream and not area.rings.is_empty():
			for ring: PackedVector3Array in [area.rings[0], area.rings[-1]]:
				_index_canal_arch(Vector2(ring[0].x, ring[0].z), Vector2(ring[-1].x, ring[-1].z))
		for mouth in area.shore_mouths:
			var side := mouth.inward.orthogonal() * area.bounds.size[area.vault_axis] * 0.5
			_index_canal_arch(mouth.at - side, mouth.at + side)
	for gate in plan.gates:
		var side := gate.toward.orthogonal() * Plan.GALLERY_HALF
		_index_canal_arch(gate.at - side, gate.at + side)
	var edges: Array[Edge] = []
	var stations := {}
	for area: Plan.Area in plan.areas + doorways:
		var outline := area.polygon
		if passage_bounds.has(area):
			var bounds := passage_bounds[area]
			if not bounds.has_area():
				continue
			outline = outline.duplicate()
			for i in outline.size():
				outline[i] = outline[i].clamp(bounds.position, bounds.end)
		if area.kind == Plan.Kind.SKYLIGHT:
			var hatch := SkylightScene.instantiate() as Node3D
			hatch.position = _point(area.bounds.get_center(), area.base)
			if area.bounds.size.x > area.bounds.size.y:
				hatch.rotation.y = PI * 0.5
			mesh_node.add_child(hatch, true)
		var first := Vector2i((area.bounds.position / BUCKET_SIZE).floor())
		var last := Vector2i((area.bounds.end / BUCKET_SIZE).floor())
		for x in range(first.x, last.x + 1):
			for z in range(first.y, last.y + 1):
				var key := Vector2i(x, z)
				if not _buckets.has(key):
					_buckets[key] = []
				_buckets[key].append(area)
		var perimeter := 0.0
		for i in outline.size():
			perimeter += outline[i].distance_to(outline[(i + 1) % outline.size()])
		# На замкнутом контуре укладываем целое число двухметровых раппортов.
		var course_scale := maxf(1.0, roundf(perimeter * 0.5)) * 2.0 / perimeter
		var distance := 0.0
		for i in outline.size():
			var edge := Edge.new(outline[i], outline[(i + 1) % outline.size()])
			edge.course_start = distance
			edge.course_scale = course_scale
			distance += edge.a.distance_to(edge.b)
			edge.skip_wall = i == area.portal_edge
			if i == area.grate_edge:
				edge.grate_mouth = true
			stations[snappedf(edge.a.x, PRECISION)] = true
			edges.append(edge)
		if not area.rings.is_empty():
			# Торцы и боковые стены доходят до каждого излома потолка.
			for point in area.rings[0]:
				var start := Vector2(point.x, point.z)
				var end := start
				end[area.along_axis] = area.bounds.end[area.along_axis]
				var seam := Edge.new(start, end)
				seam.split_only = true
				edges.append(seam)
			for row in range(1, area.rings.size()):
				var a := area.rings[row-1]
				var b := area.rings[row]
				if row < area.rings.size() - 1:
					var seam := Edge.new(Vector2(b[0].x, b[0].z), Vector2(b[-1].x, b[-1].z))
					seam.split_only = true
					edges.append(seam)
				for j in range(1, a.size()):
					var panel := PackedVector3Array([a[j-1], a[j], b[j], b[j-1]])
					if area.flip_roof_panel(a, b, j):
						panel = PackedVector3Array([a[j], b[j], b[j-1], a[j-1]])
					_ceiling_panel(panel)
			continue
		# Разрезаем потолок и торцы проёмов на одних и тех же образующих свода.
		_vault_seams(area, edges)
		for branch: Plan.Area in area.cross_vaults.values():
			_vault_seams(branch, edges)
	# Боковые грани мостов задают концы кирпичного ряда у каждого схода.
	for bridge in plan.bridges:
		var reach := bridge.across * (bridge.span + Plan.Bridge.RUN)
		for side: float in [-1, 1]:
			var cheek := bridge.center + bridge.across.orthogonal() * bridge.width * 0.5 * side
			var cut := Edge.new(cheek - reach, cheek + reach)
			cut.split_only = true
			edges.append(cut)
	edges.sort_custom(func(a: Edge, b: Edge) -> bool: return a.low.x < b.low.x)
	for i in edges.size():
		var edge := edges[i]
		if edge.grate_mouth:
			_add_grate(edge, mesh_node)
		for j in range(i + 1, edges.size()):
			var other := edges[j]
			if other.low.x > edge.high.x:
				break
			if other.low.y <= edge.high.y and edge.low.y <= other.high.y:
				_split(edge, other, stations)
	var xs := stations.keys()
	xs.sort()
	# У сечения нужны только те контуры, которые до него доходят.
	var station_edges: Array[Array] = []
	for _x in xs:
		var outlines: Array[Edge] = []
		station_edges.append(outlines)
	for edge in edges:
		if edge.split_only:
			continue
		var first := xs.bsearch(snappedf(minf(edge.a.x, edge.b.x), PRECISION))
		var last := xs.bsearch(snappedf(maxf(edge.a.x, edge.b.x), PRECISION))
		for j in range(first, last + 1):
			station_edges[j].append(edge)
	# Координаты вершин и пересечений уже лежат на одной сетке.
	# Даже самая узкая полоса должна доходить до следующей кромки.
	var left_joints := _station_joints(station_edges[0], xs[0])
	for i in xs.size() - 1:
		var right_joints := _station_joints(station_edges[i + 1], xs[i + 1])
		_strip(station_edges[i], xs[i], xs[i + 1], left_joints, right_joints)
		left_joints = right_joints
	_corridor_ribs()
	_prison_architecture()
	var frames := mesh_node.get_node("RoomDoors").get_children()
	frames.append_array(mesh_node.get_node("SectionShortcuts").get_children())
	frames.append(mesh_node.get_node("CanalShortcut"))
	for frame: MeshInstance3D in frames:
		_reserve_arch((frame.transform * frame.get_aabb()).grow(0.20))
	var drawn := {}
	for edge in edges:
		if edge.split_only or edge.skip_wall:
			continue
		edge.cuts.sort()
		for i in edge.cuts.size() - 1:
			var a := edge.a.lerp(edge.b, edge.cuts[i]).snappedf(PRECISION)
			var b := edge.a.lerp(edge.b, edge.cuts[i + 1]).snappedf(PRECISION)
			if a.distance_to(b) < PRECISION:
				continue
			var first := a if a < b else b
			var last := b if a < b else a
			var key := Vector4(first.x, first.y, last.x, last.y)
			if not drawn.has(key):
				drawn[key] = true
				_boundary(a, b, edge)
	_commit_cells(mesh_node)
	mesh_node.add_child(bank_rim.build(RENDER_CELL))
	_add_canal_gates(mesh_node)
	_add_pump_gate(plan.pump_passage, mesh_node)
	set_pump_open(mesh_node, plan.pump_open)
	for crossing in plan.plank_crossings:
		_add_plank_crossing(mesh_node, crossing)
	var bridge_cells: Dictionary[Vector2i, BridgeMesh] = {}
	for bridge in plan.bridges:
		var key := Vector2i((bridge.center / RENDER_CELL).floor())
		if not bridge_cells.has(key):
			bridge_cells[key] = BridgeMesh.new()
		bridge_cells[key].add_bridge(bridge)
	for area in plan.areas:
		if area.kind != Plan.Kind.SLIP and area.id != "BranchSteps":
			continue
		var key := Vector2i((area.bounds.get_center() / RENDER_CELL).floor())
		if not bridge_cells.has(key):
			bridge_cells[key] = BridgeMesh.new()
		if area.kind == Plan.Kind.SLIP:
			bridge_cells[key].add_bank_steps(area)
		else:
			bridge_cells[key].add_branch_steps(area)
	for bridges in bridge_cells.values():
		mesh_node.add_child(bridges.build())
		collision.append_array(bridges.collision)
	var body := StaticBody3D.new()
	body.set_meta("surface", "stone")
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(collision)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	mesh_node.add_child(body)


func _add_plank_crossing(parent: Node3D, crossing: Plan.Bridge) -> void:
	var deck := StaticBody3D.new()
	deck.name = "PlankCrossing"
	deck.set_meta("surface", "wood")
	deck.position = crossing.point(0, 0, 0.055)
	deck.rotation.y = -crossing.across.angle()
	parent.add_child(deck, true)
	var pitch := crossing.width / 3.0
	for i in 3:
		var board := BoxMesh.new()
		board.size = Vector3(crossing.span * 2 - 0.06 * i, 0.10, pitch - 0.018)
		# Волокна идут вдоль доски, ширина рисунка совпадает с шириной плахи.
		var arrays := board.get_mesh_arrays()
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uv := PackedVector2Array()
		for j in vertices.size():
			var v := vertices[j]
			var n := normals[j].abs()
			var u := v.z if n.x > 0.5 else v.x
			var across := v.z if n.y > 0.5 else -v.y
			uv.append(Vector2(u * 0.66 + i * 0.31, across / board.size.z + 0.5))
		arrays[Mesh.ARRAY_TEX_UV] = uv
		var plank := ArrayMesh.new()
		plank.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		plank.surface_set_material(0, MASONRY)
		var slat := MeshInstance3D.new()
		slat.mesh = plank
		slat.position = Vector3((i - 1) * 0.09, 0, (i - 1) * pitch)
		deck.add_child(slat)
	var shape := BoxShape3D.new()
	shape.size = Vector3(crossing.span * 2, 0.10, crossing.width)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	deck.add_child(collider)


## Рёбра повторяют подъём потолка над ступенями и оставляют боковые двери открытыми.
func _corridor_ribs() -> void:
	for area in plan.areas:
		if area.id not in ["Passage", "Landing", "BranchSteps", "PrisonEntry", "SideLink", "MainRise1", "MainRise2", "HiddenRise1", "HiddenRise2"] or area.arch.is_empty():
			continue
		if not area.rings.is_empty() and area.shore_mouths.is_empty():
			continue
		var axis := 1 - area.vault_axis
		var length := area.bounds.size[axis]
		var count := floori(length / 4.0)
		for i in count:
			var station := area.bounds.position[axis] + length * (i + 0.5) / count
			var middle := area.bounds.get_center()
			middle[axis] = station
			if area.shore_mouths.any(func(mouth: Plan.ShoreMouth) -> bool:
					return mouth.distance_inside(middle) < mouth.depth + 0.12):
				continue
			_arch_band(area, station, 0.24, 0.105, false)


func _prison_architecture() -> void:
	for hall in plan.prisons:
		var axis := 1 - hall.vault_axis
		for i in Plan.PRISON_BAYS + 1:
			var station := hall.bounds.position[axis] + i * Plan.BAY_LENGTH
			station = clampf(station, hall.bounds.position[axis] + 0.18, hall.bounds.end[axis] - 0.18)
			_arch_band(hall, station, 0.36, PRISON_PILLAR_INSET)


## Поперечное ребро свода и две его опоры образуют одну непрерывную полосу.
func _arch_band(area: Plan.Area, station: float, width: float, inset: float, pillars := true) -> void:
	var axis := area.vault_axis
	var across := Vector3.RIGHT if axis == 0 else Vector3.BACK
	var along := Vector3.BACK if axis == 0 else Vector3.RIGHT
	var mid := area.bounds.get_center()[axis]
	var radius := area.bounds.size[axis] * 0.5
	var profile := area.arch.duplicate()
	if pillars:
		profile.insert(0, Vector2(mid - radius, area.base))
		profile.append(Vector2(mid + radius, area.base))
	var outer := PackedVector3Array()
	var inner := PackedVector3Array()
	for p in profile:
		var lift := area.gradient[1-axis] * (station - area.bounds.position[1-axis])
		outer.append(along * station + across * p.x + Vector3.UP * (p.y + lift))
		inner.append(along * station + across * (p.x - (p.x-mid) * inset/radius)
				+ Vector3.UP * (maxf(area.base, p.y - inset) + lift))
	var end := (along + Vector3.UP * area.gradient[1-axis]) * width * 0.5
	for i in range(1, profile.size()):
		var a := inner[i-1]
		var b := inner[i]
		_reserve_arch(AABB(a-end, Vector3.ZERO).expand(b+end).expand(outer[i-1]-end).expand(outer[i]+end).grow(0.14))
		var inward := ((outer[i-1] - a) + (outer[i] - b)).normalized() * -1.0
		_face([a-end, b-end, b+end, a+end], inward, MASONRY)
		for sign_value: float in [-1, 1]:
			var edge := end * sign_value
			_face([a+edge, b+edge, outer[i]+edge, outer[i-1]+edge], along * sign_value, MASONRY)


## У закрытой насосной прутья занимают только середину готового коридора.
func _add_pump_gate(passage: Plan.Area, parent: Node3D) -> void:
	var span := passage.polygon[-1] - passage.polygon[0]
	var width := span.length()
	var center := plan.marks["Pump"]
	var across := _point(span.normalized(), 0)
	var grille := GratePanel.new(Vector2(0.44, 0.56), Vector2(0, 0.30))
	var opening := _gate_opening(passage, Vector2(center.x, center.z), span.normalized(), -width / 2, width / 2, 0)
	grille.contours.append(opening)
	var gate := MeshInstance3D.new()
	gate.name = "PumpGate"
	gate.transform = Transform3D(Basis(across, Vector3.UP, across.cross(Vector3.UP)), center)
	gate.mesh = grille.build_mesh()
	grille.add_fixed_body(gate)
	parent.add_child(gate)


## Вершины свода задают точный контур полотна между двумя краями проёма.
func _gate_opening(roof: Plan.Area, at: Vector2, side: Vector2, left: float, right: float, foot: float) -> PackedVector2Array:
	var outline := PackedVector2Array([Vector2(left, foot), Vector2(right, foot)])
	var cuts: Array[float] = [left, right]
	var axis := roof.vault_axis
	if not is_zero_approx(side[axis]):
		for point in roof.arch:
			var x := (point.x - at[axis]) / side[axis]
			if x > left + PRECISION and x < right - PRECISION:
				cuts.append(x)
	cuts.sort()
	cuts.reverse()
	for x in cuts:
		outline.append(Vector2(x, roof.ceiling(at + side * x)))
	return outline


static func set_pump_open(parent: Node3D, opened: bool) -> void:
	var gate := parent.get_node("PumpGate") as MeshInstance3D
	gate.visible = not opened
	(gate.get_node("Bars/Shape") as CollisionShape3D).disabled = opened


## Решётка перекрывает весь поперечник, включая оба берега и русло до дна.
func _add_canal_gates(parent: Node3D) -> void:
	for site in plan.gates:
		_add_canal_gate(parent, site)


func _add_canal_gate(parent: Node3D, site: Plan.Barrier) -> void:
	var side := site.toward.orthogonal() * site.bank_side
	var across := _point(side, 0)
	var gate := MeshInstance3D.new()
	gate.name = "Grate%02d" % (site.section + 1)
	gate.transform = Transform3D(Basis(across, Vector3.UP, across.cross(Vector3.UP)), _point(site.at, 0))
	var wicket := Node3D.new()
	wicket.name = "Wicket"
	wicket.position = Vector3(Plan.BranchCanal.WICKET_OFFSET, 0.045, 0)
	var pivot := StaticBody3D.new()
	pivot.position.x = -WICKET_WIDTH * 0.5
	pivot.rotation.y = deg_to_rad(-160.0) * site.bank_side
	wicket.add_child(pivot)
	const CENTER := Plan.BranchCanal.WICKET_OFFSET
	const GAP := 0.006
	const LEFT := CENTER - WICKET_WIDTH * 0.5 - GAP
	const RIGHT := CENTER + WICKET_WIDTH * 0.5 + GAP
	var grille := GratePanel.new(Vector2(0.54, 0.62), Vector2(0, 0.30))
	for section: Vector3 in [Vector3(-Plan.GALLERY_HALF, -Plan.STREAM_HALF, 0),
			Vector3(-Plan.STREAM_HALF, Plan.STREAM_HALF, Plan.BED_Y),
			Vector3(Plan.STREAM_HALF, LEFT, 0), Vector3(LEFT, RIGHT, wicket.position.y + WICKET_HEIGHT + GAP),
			Vector3(RIGHT, Plan.GALLERY_HALF, 0)]:
		grille.contours.append(_gate_opening(site.roof, site.at, side, section.x, section.y, section.z))
	gate.mesh = grille.build_mesh()
	grille.add_fixed_body(gate)
	var panel := GratePanel.new(grille.cell, grille.origin - Vector2(CENTER, wicket.position.y))
	panel.set_leaf(Rect2(-WICKET_WIDTH / 2, 0, WICKET_WIDTH, WICKET_HEIGHT))
	var leaf := MeshInstance3D.new()
	leaf.name = "Mesh"
	leaf.position.x = WICKET_WIDTH * 0.5
	leaf.mesh = panel.build_mesh()
	pivot.add_child(leaf)
	var collider := CollisionShape3D.new()
	collider.shape = leaf.mesh.create_trimesh_shape()
	collider.position = leaf.position
	pivot.add_child(collider)
	gate.add_child(wicket)
	parent.add_child(gate)


func _add_grate(edge: Edge, parent: Node3D) -> void:
	var tangent := (edge.b - edge.a).normalized()
	var x_axis := _point(tangent, 0)
	var inward := x_axis.cross(Vector3.UP)
	var placement := Transform3D(Basis(x_axis, Vector3.UP, inward), _point((edge.a + edge.b) * 0.5, 0))
	var grate := GrateScene.instantiate() as MeshInstance3D
	grate.transform = placement
	_reserve_arch((placement * grate.get_aabb()).grow(0.20))
	parent.add_child(grate, true)
	var back := grate.get_node("BackWall") as MeshInstance3D
	collision.append_array(placement * Plan.Grate.collision_faces)
	collision.append_array((placement * back.transform) * back.mesh.get_faces())
	# Над аркой сохраняется лицевая плоскость берега и сплошной сухой настил.
	for i in Plan.Grate.STONES:
		var a := Plan.Grate.arch_point(i)
		var b := Plan.Grate.arch_point(i + 1)
		_face(placement * PackedVector3Array([Vector3(a.x, a.y, 0), Vector3(b.x, b.y, 0),
				Vector3(b.x, 0, 0), Vector3(a.x, 0, 0)]), inward, MASONRY)
	var water := PackedVector3Array([_point(edge.a, Plan.WATER_Y), _point(edge.b, Plan.WATER_Y),
			_point(edge.b, Plan.WATER_Y) - inward * Plan.Grate.DEPTH,
			_point(edge.a, Plan.WATER_Y) - inward * Plan.Grate.DEPTH])
	_face(water, Vector3.UP, WATER_MATERIAL)


func _vault_seams(vault: Plan.Area, edges: Array[Edge]) -> void:
	for pt in vault.arch:
		var start := vault.bounds.position
		var end := vault.bounds.end
		start[vault.vault_axis] = pt.x
		end[vault.vault_axis] = pt.x
		var seam := Edge.new(start, end)
		seam.split_only = true
		edges.append(seam)


func _split(a: Edge, b: Edge, stations: Dictionary) -> void:
	var u := a.b - a.a
	var v := b.b - b.a
	var cross := u.cross(v)
	if absf(cross) < 0.000001:
		if absf((b.a - a.a).cross(u)) < PRECISION:
			for p: Vector2 in [b.a, b.b]:
				_add_cut(a, (p - a.a).dot(u) / u.length_squared())
			for p: Vector2 in [a.a, a.b]:
				_add_cut(b, (p - b.a).dot(v) / v.length_squared())
		return
	var ta := (b.a - a.a).cross(v) / cross
	var tb := (b.a - a.a).cross(u) / cross
	if ta >= 0 and ta <= 1 and tb >= 0 and tb <= 1:
		_add_cut(a, ta)
		_add_cut(b, tb)
		if not a.split_only and not b.split_only:
			stations[snappedf(lerpf(a.a.x, a.b.x, ta), PRECISION)] = true


func _add_cut(edge: Edge, t: float) -> void:
	if t > 0 and t < 1:
		edge.cuts.append(t)


## Соседние полосы используют все вершины общей кромки, в том числе концы
## контуров, которые подходят к ней только с одной стороны.
func _station_joints(edges: Array[Edge], x: float) -> PackedFloat32Array:
	var values := {}
	for edge in edges:
		var start := snappedf(edge.a.x, PRECISION)
		var end := snappedf(edge.b.x, PRECISION)
		if start == end:
			values[snappedf(edge.a.y, PRECISION)] = true
			values[snappedf(edge.b.y, PRECISION)] = true
		else:
			values[edge.station_z(x)] = true
	var joints := PackedFloat32Array(values.keys())
	joints.sort()
	return joints


func _strip(edges: Array[Edge], left: float, right: float,
		left_joints: PackedFloat32Array, right_joints: PackedFloat32Array) -> void:
	var mid := (left + right) * 0.5
	var crossings: Array[Edge] = []
	for edge in edges:
		if mid > minf(edge.a.x, edge.b.x) and mid < maxf(edge.a.x, edge.b.x):
			crossings.append(edge)
	crossings.sort_custom(func(a: Edge, b: Edge) -> bool: return a.z_at(mid) < b.z_at(mid))
	for i in crossings.size() - 1:
		var near := crossings[i]
		var far := crossings[i + 1]
		if far.z_at(mid) - near.z_at(mid) < PRECISION:
			continue
		var sample_point := Vector2(mid, (near.z_at(mid) + far.z_at(mid)) * 0.5)
		var cell := section(sample_point)
		if cell.room == null:
			continue
		var corners := PackedVector2Array([Vector2(left, near.station_z(left)), Vector2(right, near.station_z(right)),
				Vector2(right, far.station_z(right)), Vector2(left, far.station_z(left))])
		_floor_fan(cell, corners[0], corners[1], corners[2], right_joints)
		_floor_fan(cell, corners[2], corners[0], corners[3], left_joints)
		if cell.skylight == null:
			_roof(corners, cell.room)


func _floor_fan(cell: Section, tip: Vector2, start: Vector2, end: Vector2, joints: PackedFloat32Array) -> void:
	var points := PackedVector2Array([tip, start])
	for j in range(joints.bsearch(start.y, false), joints.bsearch(end.y)):
		points.append(Vector2(start.x, joints[j]))
	points.append(end)
	var floor_pts := PackedVector3Array()
	for p in points:
		floor_pts.append(_point(p, cell.floor_y(p)))
	_face(floor_pts, Vector3.UP, MASONRY)
	if cell.water != null:
		var water_pts := _flat(points, Plan.WATER_Y)
		_face(water_pts, Vector3.UP, WATER_MATERIAL)


func _roof(corners: PackedVector2Array, room: Plan.Area) -> void:
	if room.open_roof or not room.rings.is_empty():
		return
	if room.arch.is_empty():
		_roof_face(corners, room)
		return
	for panel in _vault_panels(corners, room):
		var center := Vector2.ZERO
		for pt in panel:
			center += pt
		var branch := room.cross_vault_at(center / panel.size())
		if branch == null:
			_roof_face(panel, room)
		else:
			for cell in _vault_panels(panel, branch):
				_cross_roof(cell, room, branch)


func _vault_panels(corners: PackedVector2Array, vault: Plan.Area) -> Array[PackedVector2Array]:
	var panels: Array[PackedVector2Array] = []
	var remaining := corners
	var axis := vault.vault_axis
	var low := corners[0][axis]
	var high := low
	for pt in corners:
		low = minf(low, pt[axis])
		high = maxf(high, pt[axis])
	for rib in vault.arch:
		var cut := rib.x
		if cut <= low or cut >= high:
			continue
		var before := PackedVector2Array()
		var after := PackedVector2Array()
		var previous := remaining[-1]
		for pt in remaining:
			if (previous[axis] - cut) * (pt[axis] - cut) < 0:
				var joint := previous.lerp(pt, inverse_lerp(previous[axis], pt[axis], cut))
				before.append(joint)
				after.append(joint)
			if pt[axis] <= cut:
				before.append(pt)
			if pt[axis] >= cut:
				after.append(pt)
			previous = pt
		panels.append(before)
		remaining = after
	panels.append(remaining)
	return panels


## По линии пересечения двух плоскостей оставляем грань более высокого свода.
func _cross_roof(cell: PackedVector2Array, main: Plan.Area, branch: Plan.Area) -> void:
	var primary := PackedVector3Array()
	var lateral := PackedVector3Array()
	var prev := cell[-1]
	var prev_y := main.barrel_height(prev)
	var prev_diff := prev_y - branch.barrel_height(prev)
	for pt in cell:
		var y := main.barrel_height(pt)
		var side_y := branch.barrel_height(pt)
		var diff := y - side_y
		if diff * prev_diff < 0:
			var t := prev_diff / (prev_diff - diff)
			var joint := _point(prev.lerp(pt, t), lerpf(prev_y, y, t))
			primary.append(joint)
			lateral.append(joint)
		if diff >= 0:
			primary.append(_point(pt, y))
		if diff <= 0:
			lateral.append(_point(pt, side_y))
		prev = pt
		prev_y = y
		prev_diff = diff
	_ceiling_panel(primary)
	_ceiling_panel(lateral)


func _roof_face(polygon: PackedVector2Array, room: Plan.Area) -> void:
	var vertices := PackedVector3Array()
	for pt in polygon:
		vertices.append(_point(pt, room.barrel_height(pt)))
	_ceiling_panel(vertices)


func _ceiling_panel(points: PackedVector3Array) -> void:
	for i in range(1, points.size() - 1):
		var triangle := PackedVector3Array([points[0], points[i], points[i+1]])
		var a := triangle[0]
		var b := triangle[1]
		var c := triangle[2]
		var ab := a.distance_to(b)
		var bc := b.distance_to(c)
		var ca := c.distance_to(a)
		var cross_product := (b - a).cross(c - a)
		var twice_area := cross_product.length()
		var perimeter := ab + bc + ca
		# Радиус вписанной окружности позволяет сразу пропустить узкие панели.
		if twice_area <= 0.12 * perimeter:
			_face(triangle, Vector3.DOWN, MASONRY)
			continue
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([plan.seed_value, a, b, c])
		var normal := cross_product / twice_area
		if normal.y < 0:
			normal = -normal
		# Равномерная выборка по площади треугольника, в том числе вдоль длинных секций русла.
		var roll := rng.randf()
		var cut := false
		for attempt in 6:
			var sample := Vector2(rng.randf(), rng.randf())
			if sample.x + sample.y > 1.0:
				sample = Vector2.ONE - sample
			var at := a + (b - a) * sample.x + (c - a) * sample.y
			var near_arch := _canal_arch_weight(Vector2(at.x, at.z))
			if roll > minf(lerpf(0.65, 0.80, near_arch), twice_area * lerpf(0.075, 0.11, near_arch)):
				break
			if _ceiling_brick(triangle, at, normal, rng):
				cut = true
				break
		if not cut:
			_face(triangle, Vector3.DOWN, MASONRY)


## Берём швы той же мировой проекции, которая видна на грани в triplanar_surface.
func _ceiling_brick(triangle: PackedVector3Array, center: Vector3, normal: Vector3,
		rng: RandomNumberGenerator) -> bool:
	var axis := normal.abs().max_axis_index()
	var u := Vector3.BACK if axis == Vector3.AXIS_X else Vector3.RIGHT
	var v := Vector3.BACK if axis == Vector3.AXIS_Y else Vector3.DOWN
	var uv := Vector2(center.dot(u), center.dot(v))
	var projected := PackedVector2Array()
	for point in triangle:
		projected.append(Vector2(point.dot(u), point.dot(v)))
	var stones: Array = BRICKS[WALL_MATERIAL]
	var first := rng.randi_range(0, stones.size() - 1)
	for i in stones.size():
		var rect: Rect2 = stones[(first + i) % stones.size()]
		rect.position += (uv - rect.get_center()).round()
		var corners := PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y),
				rect.end, Vector2(rect.position.x, rect.end.y)])
		var fits := true
		for corner in corners:
			if not Geometry2D.point_is_inside_triangle(corner, projected[0], projected[1], projected[2]):
				fits = false
				break
		if not fits:
			continue
		# Восстанавливаем высоту каждого угла на плоскости свода.
		var projection := u.cross(v)
		var opening := PackedVector3Array()
		for corner in corners:
			var offset := u * (corner.x - uv.x) + v * (corner.y - uv.y)
			opening.append(center + offset - projection * (offset.dot(normal) / projection.dot(normal)))
		var sides: Array[Vector3] = [v, -u, -v, u]
		var panel := triangle
		var back := PackedVector3Array()
		var depth := rng.randf_range(CEILING_BRICK_DEPTH.x, CEILING_BRICK_DEPTH.y)
		for j in 4:
			var border := Plane(sides[j], opening[j])
			_face(Geometry3D.clip_polygon(panel, border), Vector3.DOWN, MASONRY)
			panel = Geometry3D.clip_polygon(panel, -border)
			back.append(opening[j] + normal * depth)
		for j in 4:
			var k := (j + 1) % 4
			_face([opening[j], opening[k], back[k], back[j]], sides[j], MASONRY)
		_face(back, -normal, MASONRY)
		return true
	return false


func _boundary(a: Vector2, b: Vector2, edge: Edge) -> void:
	var side := (b - a).orthogonal().normalized()
	var middle := (a + b) * 0.5
	for sign_value: float in [-1, 1]:
		var inward := side * sign_value
		var inside := section(middle + inward * 0.0006)
		if inside.room == null:
			continue
		var other := section(middle - inward * 0.0006)
		var normal := Vector3(inward.x, 0, inward.y)
		var finish: Brickwork = ROOM_WALLS.get(inside.room.id, WALL_MATERIAL)
		var low_a := inside.floor_y(a)
		var low_b := inside.floor_y(b)
		var high_a := inside.roof_y(a)
		var high_b := inside.roof_y(b)
		if other.room == null:
			# Только сплошная наружная кладка. Двери и проёмы остаются видимыми насквозь.
			var first := _occluder_vertices.size()
			_occluder_vertices.append_array(PackedVector3Array([_point(a, low_a), _point(b, low_b),
					_point(b, high_b), _point(a, high_a)]))
			_occluder_indices.append_array(PackedInt32Array([first, first+1, first+2, first, first+2, first+3]))
			_wall(a, b, low_a, low_b, high_a, high_b, normal, finish, edge, inside.room.base)
			continue
		if not edge.grate_mouth and inside.floor_y(middle) < other.floor_y(middle) - PRECISION:
			_wall(a, b, low_a, low_b, other.floor_y(a), other.floor_y(b), normal, WALL_MATERIAL if inside.water != null else finish, edge, inside.room.base)
		if inside.water != null and other.water == null and inside.slip == null and other.slip == null:
			if inside.water.id not in ["FloorSump", "HeaderPool"] and not _under_bridge(middle):
				if sign_value > 0:
					bank_rim.add_edge(a, b)
				else:
					bank_rim.add_edge(b, a)
		# Своды соседних объёмов могут пересечься внутри одного отрезка проёма.
		var other_a := other.roof_y(a)
		var other_b := other.roof_y(b)
		var gap_a := high_a - other_a
		var gap_b := high_b - other_b
		if maxf(gap_a, gap_b) > PRECISION:
			if minf(gap_a, gap_b) >= 0.0:
				_wall(a, b, other_a, other_b, high_a, high_b, normal, finish, edge, inside.room.base)
			else:
				var t := gap_a / (gap_a - gap_b)
				var joint := a.lerp(b, t)
				var y := lerpf(high_a, high_b, t)
				if gap_a > 0.0:
					_wall(a, joint, other_a, y, high_a, y, normal, finish, edge, inside.room.base)
				else:
					_wall(joint, b, y, other_b, y, high_b, normal, finish, edge, inside.room.base)


func _under_bridge(p: Vector2) -> bool:
	for bridge in plan.bridges:
		var delta := p - bridge.center
		if absf(delta.dot(bridge.across)) <= bridge.span + Plan.Bridge.RUN + PRECISION \
				and absf(delta.dot(bridge.across.orthogonal())) < bridge.width * 0.5:
			return true
	return false


func _wall(a: Vector2, b: Vector2, ya: float, yb: float, top_a: float, top_b: float,
		normal: Vector3, finish: Brickwork, edge: Edge, wall_base: float) -> void:
	var uv_scale := Vector2(0.5, 0.5) if finish == Brickwork.MOSS else Vector2.ONE
	var bed_joint := 0.50
	if BRICKS.has(finish):
		bed_joint = BRICKS[finish][0].position.y
	edge.v_origin = wall_base + bed_joint / uv_scale.y
	var corners := PackedVector3Array([_point(a, ya), _point(b, yb), _point(b, top_b), _point(a, top_a)])
	if not BRICKS.has(finish) or a.distance_to(b) < 0.28:
		_face(corners, normal, MASONRY)
		return

	var u_scale := edge.course_scale * uv_scale.x
	var u0 := (edge.course_start + (a - edge.a).dot(edge.tangent)) * u_scale
	var u1 := (edge.course_start + (b - edge.a).dot(edge.tangent)) * u_scale
	var rng := RandomNumberGenerator.new()
	var grid: Vector2 = BRICK_GRID[finish]
	# По одному текселю раствора независимо от длины стены.
	var margin_u := 1.0 / (grid.x * (u1 - u0))
	var margin_v := 1.0 / (grid.y * uv_scale.y)
	var edge_seed := hash([plan.seed_value, edge.a, edge.b])
	var stones: Array = BRICKS[finish]
	var lower_left := corners[0]
	var upper_left := corners[3]
	for col in range(floori(u0), ceili(u1)):
		var x0 := clampf((col - u0) / (u1 - u0), 0.0, 1.0)
		var x1 := clampf((col + 1 - u0) / (u1 - u0), 0.0, 1.0)
		var strip := PackedVector3Array([corners[0].lerp(corners[1], x0), corners[0].lerp(corners[1], x1),
				corners[3].lerp(corners[2], x1), corners[3].lerp(corners[2], x0)])
		var floor_y := maxf(strip[0].y, strip[1].y) + 0.08
		var roof_y := minf(strip[2].y, strip[3].y) - 0.08
		var shore := _shore_weight(a.lerp(b, (x0 + x1) * 0.5))
		var used := false
		# У каждой пары столбец/ряд свой жребий, в одном столбце возможны несколько выемок.
		for row in range(floori((edge.v_origin - floor_y) * uv_scale.y), floori((edge.v_origin - roof_y) * uv_scale.y) - 2, -1):
			rng.seed = hash(Vector3i(edge_seed, col, row))
			var roll := rng.randf()
			var brick: Rect2 = stones[rng.randi_range(0, stones.size() - 1)]
			var bottom := edge.v_origin - (row + brick.end.y) / uv_scale.y
			var top := edge.v_origin - (row + brick.position.y) / uv_scale.y
			var height_above_water := (bottom + top) * 0.5 - Plan.WATER_Y
			var dampness := shore * (1.0 - smoothstep(0.6, 3.0, height_above_water))
			if roll > lerpf(0.14, 0.48, dampness):
				continue
			var start := (col + brick.position.x - u0) / (u1 - u0)
			var end := (col + brick.end.x - u0) / (u1 - u0)
			if start < x0 or end > x1 or bottom < floor_y or top > roof_y:
				continue
			start += margin_u
			end -= margin_u
			bottom += margin_v
			top -= margin_v
			var opening := PackedVector3Array([_point(a.lerp(b, start), bottom), _point(a.lerp(b, end), bottom),
					_point(a.lerp(b, end), top), _point(a.lerp(b, start), top)])
			var bounds := AABB(opening[0], Vector3.ZERO).expand(opening[2]).grow(0.015)
			if _overlaps_arch(bounds):
				continue
			recess_bounds.append(bounds.grow(0.24))
			if not used:
				_face(PackedVector3Array([lower_left, strip[0], strip[3], upper_left]), normal, MASONRY)
				lower_left = strip[1]
				upper_left = strip[2]
				used = true
			var band := strip.duplicate()
			band[2].y = top + 0.035
			band[3].y = band[2].y
			_brick_recess(band, opening, normal, rng)
			strip[0] = band[3]
			strip[1] = band[2]
			floor_y = band[2].y + 0.035
		if used:
			_face(strip, normal, MASONRY)
	_face(PackedVector3Array([lower_left, corners[1], corners[2], upper_left]), normal, MASONRY)


func _brick_recess(strip: PackedVector3Array, opening: PackedVector3Array, normal: Vector3,
		rng: RandomNumberGenerator) -> void:
	# Отверстие повторяет прямоугольник одного кирпича. Случайность остаётся
	# только в глубине ниши, а контур и откосы не ломают форму.
	var center := (opening[0] + opening[2]) * 0.5
	var depth := rng.randf_range(WALL_BRICK_DEPTH.x, WALL_BRICK_DEPTH.y)
	var back := PackedVector3Array()
	for point in opening:
		back.append(point.lerp(center, 0.14) - normal * depth)
	for i in 4:
		var j := (i + 1) % 4
		var a := opening[i]
		var b := opening[j]
		_face([strip[i], a, b], normal, MASONRY)
		_face([strip[i], strip[j], b], normal, MASONRY)
		var outward := ((a + b) * 0.5 - center).normalized()
		_face([a, back[i], back[j], b], -outward, MASONRY)
	_face(back, normal, MASONRY)


func _shore_weight(p: Vector2) -> float:
	if shore_weights.has(p):
		return shore_weights[p]
	var distance := SHORE_REACH
	var first := Vector2i(((p - Vector2.ONE * SHORE_REACH) / BUCKET_SIZE).floor())
	var last := Vector2i(((p + Vector2.ONE * SHORE_REACH) / BUCKET_SIZE).floor())
	for x in range(first.x, last.x + 1):
		for z in range(first.y, last.y + 1):
			for area: Plan.Area in _buckets.get(Vector2i(x, z), []):
				if area.kind != Plan.Kind.WATER or not area.bounds.grow(SHORE_REACH).has_point(p):
					continue
				if area.contains(p):
					shore_weights[p] = 1.0
					return 1.0
				for i in area.polygon.size():
					var nearest := Geometry2D.get_closest_point_to_segment(p, area.polygon[i-1], area.polygon[i])
					distance = minf(distance, p.distance_to(nearest))
	shore_weights[p] = 1.0 - smoothstep(0.0, SHORE_REACH, distance)
	return shore_weights[p]


func _point(p: Vector2, height: float) -> Vector3:
	return Vector3(p.x, height, p.y)


func _flat(points: PackedVector2Array, height: float) -> PackedVector3Array:
	var result := PackedVector3Array()
	for p in points:
		result.append(_point(p, height))
	return result


func _cell_surface(material: Material, center: Vector3) -> SurfaceTool:
	var key := Vector2i(floori(center.x / RENDER_CELL), floori(center.z / RENDER_CELL))
	if not _cells.has(key):
		_cells[key] = {}
	var surfaces := _cells[key]
	if not surfaces.has(material):
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(material)
		surfaces[material] = surface
	return surfaces[material]


func _commit_cells(root: Node3D) -> void:
	var stone := Node3D.new()
	stone.name = "MasonryChunks"
	root.add_child(stone)
	var water := Node3D.new()
	water.name = "ChannelWater"
	root.add_child(water)
	for key in _cells:
		var mesh := ArrayMesh.new()
		for material: Material in _cells[key]:
			var surface: SurfaceTool = _cells[key][material]
			surface.index()
			if material == WATER_MATERIAL:
				var patch := MeshInstance3D.new()
				patch.mesh = surface.commit()
				patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				water.add_child(patch)
			else:
				surface.commit(mesh)
		if mesh.get_surface_count() > 0:
			var chunk := MeshInstance3D.new()
			chunk.mesh = mesh
			chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			stone.add_child(chunk)
	_cells.clear()
	var walls := ArrayOccluder3D.new()
	walls.set_arrays(_occluder_vertices, _occluder_indices)
	var occluder := OccluderInstance3D.new()
	occluder.occluder = walls
	root.add_child(occluder)


func _face(points: PackedVector3Array, facing: Vector3, material: Material) -> void:
	var target: SurfaceTool
	for j in range(1, points.size() - 1):
		var a := points[0]
		var b := points[j]
		var c := points[j + 1]
		var normal := (c - a).cross(b - a)
		if normal.length_squared() < 0.0000000001:
			continue
		if normal.dot(facing) < 0:
			var swap := b
			b = c
			c = swap
			normal = -normal
		if target == null:
			target = _cell_surface(material, (a + b + c) / 3.0)
		normal = normal.normalized()
		for vertex: Vector3 in [a, b, c]:
			target.set_normal(normal)
			target.add_vertex(vertex)
			collision.append(vertex)
