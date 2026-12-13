@tool
extends Node3D
## Канализация для прогулки. Зерно определяет план, архитектуру и обстановку.

const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const Shell := preload("res://scenes/test/f01_sewer/shell.gd")
const ArchedDoor := preload("res://scenes/test/f01_sewer/arched_door.gd")

const StairDoor := preload("stair_door.gd")
const CHEST := preload("res://assets/models/chest.res")
const RoomFurniture := preload("res://scenes/test/f01_sewer/room_furniture.gd")
const Fixture := preload("res://scenes/test/f01_sewer/light_fixture.gd")

const TORCH_HEIGHT := 1.83
const TORCH_EDGE_MARGIN := 0.62
const ROOM_CHANDELIER_CHANCE := 0.90
const CORRIDOR_TORCH_CHANCE := 0.27
const CORRIDOR_LANTERN_CHANCE := 0.08
const CANAL_STATION_SPACING := 7.0
const WALK_CLEARANCE := 2.12

@export var layout_seed := -1:
	set(value):
		layout_seed = value
		if is_node_ready() and generated != null:
			_build()

var plan: Plan
var generated: MeshInstance3D
var current_seed: int


func _ready() -> void:
	if not Engine.is_editor_hint():
		for argument in OS.get_cmdline_user_args():
			var value := argument.trim_prefix("--seed=")
			if argument.begins_with("--seed=") and value.is_valid_int():
				layout_seed = value.to_int()
	_build()


func _build() -> void:
	if generated:
		remove_child(generated)
		generated.free()
	current_seed = layout_seed
	if current_seed < 0:
		current_seed = 19 if Engine.is_editor_hint() else randi()
	plan = Plan.new(current_seed, true)
	if not plan.progression_reachable:
		current_seed = 19
		plan = Plan.new(current_seed, true)
	var shell := Shell.new()
	generated = MeshInstance3D.new()
	generated.name = "Architecture"
	ArchedDoor.populate(generated, plan, current_seed, shell)
	shell.build(plan, generated)
	var furniture := RoomFurniture.new()
	for landmark in plan.landmarks:
		var room := landmark.build()
		furniture.populate_cargo(room, current_seed)
		generated.add_child(room)
	add_child(generated)
	_place_fixtures(shell)
	_place_chests()
	StairDoor.place(generated, false, Vector3(66.86, 6, 16.65), -PI / 2)
	StairDoor.place(generated, true, Vector3(4.68, 6, 68.5), PI / 2)
	furniture.populate(generated, shell, _door_clearances())
	for model: GeometryInstance3D in generated.find_children("*", "GeometryInstance3D", true, false):
		model.material_override = preload("res://white.tres")
		model.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cell := plan.marks["StartCell"]
	$Player.position = cell + Vector3.UP * 0.02
	$Player.rotation.y = 0.0 if cell.z > plan.prisons[0].bounds.get_center().y else PI
	if not Engine.is_editor_hint():
		$Player.spawn = $Player.transform
		DisplayServer.window_set_title("F01 Sewers   ·   Зерно %d" % current_seed)
		print("F01 seed: ", current_seed)


func _place_chests() -> void:
	for i in plan.key_rooms.size():
		var model := MeshInstance3D.new()
		model.name = "Chest%02d" % (i + 1)
		model.mesh = CHEST
		model.position = plan.marks["K%02d" % (i + 1)]
		var room := plan.rooms[plan.key_rooms[i]]
		var center := room.box.get_center()
		model.rotation.y = PI if room.pond else PI + atan2(model.position.x - center.x, model.position.z - center.y)
		generated.add_child(model)
		model.create_trimesh_collision()


func _place_fixtures(shell: Shell) -> void:
	var torches := Node3D.new()
	torches.name = "Torches"
	generated.add_child(torches)
	var ceiling_lights := Node3D.new()
	ceiling_lights.name = "CeilingLights"
	generated.add_child(ceiling_lights)
	var factory := Fixture.new()
	var door_clearances := _door_clearances()
	var landmarks: Dictionary[String, Node3D] = {}
	for landmark in plan.landmarks:
		var node_name := landmark.scene.resource_path.get_file().get_basename().to_pascal_case()
		landmarks[landmark.title] = generated.get_node(node_name)
	var rng := RandomNumberGenerator.new()
	for area in plan.areas:
		if area.kind != Plan.Kind.ROOM or plan.canal_route.has(area):
			continue
		if area.id == "PrisonHall":
			rng.seed = hash([current_seed, area.id, area.bounds.position, "fixtures"])
			_light_prison(factory, torches, area, rng)
			continue
		var is_room := area.ordinary_room or area.id == "HiddenRoom" or landmarks.has(area.id)
		if not is_room and not _is_corridor(area):
			continue
		rng.seed = hash([current_seed, area.id, area.bounds.position, "fixtures"])
		var roll := rng.randf()
		if is_room:
			if roll < ROOM_CHANDELIER_CHANCE:
				_hang_fixture(factory, Fixture.Kind.CHANDELIER, shell, area, ceiling_lights, door_clearances, landmarks.get(area.id))
		elif roll < CORRIDOR_TORCH_CHANCE:
			var mount := _wall_mount(shell, area, door_clearances, rng)
			if mount != Transform3D.IDENTITY:
				_add_torch(factory, torches, mount)
		elif roll < CORRIDOR_TORCH_CHANCE + CORRIDOR_LANTERN_CHANCE:
			_hang_fixture(factory, Fixture.Kind.LANTERN, shell, area, ceiling_lights, door_clearances)

	_light_canals(factory, torches, shell, door_clearances)

func _add_torch(factory: Fixture, parent: Node3D, mount: Transform3D) -> void:
	var torch := factory.make(Fixture.Kind.TORCH)
	torch.name = "Torch_%03d" % parent.get_child_count()
	torch.transform = mount
	parent.add_child(torch)


func _light_canals(factory: Fixture, torches: Node3D, shell: Shell, clearances: Array[AABB]) -> void:
	var rng := RandomNumberGenerator.new()
	var side := 1.0 if current_seed % 2 == 0 else -1.0
	for area in plan.canal_route:
		var heading := plan.canal_route[area]
		var span := heading.abs().dot(area.bounds.size)
		var count := maxi(1, ceili(span / CANAL_STATION_SPACING))
		var half_station := span / (2.0 * count)
		for i in count:
			var fraction := (i + 0.5) / count - 0.5
			var station := area.bounds.get_center() + heading * span * fraction
			var mount := _wall_mount(shell, area, clearances, rng,
					heading.orthogonal() * side, station, half_station)
			if mount != Transform3D.IDENTITY:
				_add_torch(factory, torches, mount)
				side = -side


## Объём перед проёмом остаётся свободным при любом положении створки.
func _door_clearances() -> Array[AABB]:
	var frames := generated.get_node("RoomDoors").get_children()
	frames.append_array(generated.get_node("SectionShortcuts").get_children())
	frames.append(generated.get_node("CanalShortcut"))
	frames.append(generated.get_node("PumpGate"))
	for gate in plan.gates:
		frames.append(generated.get_node("Grate%02d" % (gate.section + 1)))
	var clearances: Array[AABB] = []
	for frame: MeshInstance3D in frames:
		var bounds := frame.get_aabb().grow(0.35)
		var swing := 0.0
		if frame.has_node("Door"):
			swing = 2.0 * ArchedDoor.HALF
		elif frame.has_node("Wicket"):
			swing = Shell.WICKET_WIDTH
		bounds.position.z -= swing
		bounds.size.z += 2.0 * swing
		clearances.append(frame.transform * bounds)
	return clearances


func _is_corridor(area: Plan.Area) -> bool:
	return area.carries_stream or area.id in [
		"Passage", "BranchSteps", "SideLink", "Junction",
		"LandmarkEntry", "CanalApproach", "CanalGallery", "CanalCorner", "GateDescent",
		"Watergate", "MainRise1", "MainRise2", "HiddenRise1", "HiddenRise2",
		"StairEntrance", "M01", "H01", "MainTurn", "HiddenTurn",
	]


func _hang_fixture(factory: Fixture, kind: Fixture.Kind, shell: Shell, area: Plan.Area,
		parent: Node3D, door_clearances: Array[AABB], landmark: Node3D = null) -> void:
	var candidates := PackedVector3Array()
	if area.open_roof:
		var mount := landmark.get_node_or_null("CeilingMount") as Marker3D
		if mount != null:
			candidates.append(generated.to_local(mount.global_position))
	else:
		for fraction: Vector2 in [Vector2.ZERO, Vector2(0.24, 0), Vector2(-0.24, 0),
				Vector2(0, 0.24), Vector2(0, -0.24), Vector2(0.16, 0.16), Vector2(-0.16, 0.16),
				Vector2(0.16, -0.16), Vector2(-0.16, -0.16)]:
			var p := area.bounds.get_center() + fraction * area.bounds.size
			var section := shell.section(p)
			if section.room == area and section.skylight == null:
				candidates.append(Vector3(p.x, section.roof_y(p), p.y))
	var model := Fixture.MODELS[kind].get_aabb()
	for anchor in candidates:
		var p := Vector2(anchor.x, anchor.z)
		var size_factor := minf(1.0, (anchor.y - area.height(p) - WALK_CLEARANCE) / model.size.y)
		if size_factor < 0.45:
			continue
		# Запас для качания на 30 градусов включает корпус и всю длину цепи.
		var drop := model.size.y * size_factor
		var radius := maxf(model.size.x, model.size.z) * 0.5 * size_factor + drop * sin(PI / 6.0) + 0.08
		var sweep := AABB(anchor - Vector3(radius, drop + 0.08, radius), Vector3(2 * radius, drop + 0.08, 2 * radius))
		if shell._overlaps_arch(sweep) or door_clearances.any(func(box: AABB) -> bool: return box.intersects(sweep)):
			continue
		var clear := true
		for i in area.polygon.size():
			var edge := Geometry2D.get_closest_point_to_segment(p, area.polygon[i], area.polygon[i-1])
			if p.distance_to(edge) < radius:
				clear = false
				break
		if not clear:
			continue
		var fixture := factory.make(kind, size_factor)
		fixture.name = "%s_%03d" % ["Chandelier" if kind == Fixture.Kind.CHANDELIER else "Lantern", parent.get_child_count()]
		fixture.position = anchor
		parent.add_child(fixture)
		return


func _light_prison(factory: Fixture, torches: Node3D, hall: Plan.Area, rng: RandomNumberGenerator) -> void:
	var across := Vector2.RIGHT if hall.vault_axis == 0 else Vector2.DOWN
	var inward := across if rng.randf() < 0.5 else -across
	var along := across.orthogonal()
	var offset := along * Plan.BAY_LENGTH * (0.5 if rng.randf() < 0.5 else -0.5)
	for i in rng.randi_range(1, 2):
		var p := hall.bounds.get_center() + offset - inward * (Plan.AISLE_HALF - Shell.PRISON_PILLAR_INSET)
		var facing := Basis(Vector3.UP, atan2(inward.x, inward.y))
		_add_torch(factory, torches, Transform3D(facing, Vector3(p.x, hall.height(p) + TORCH_HEIGHT, p.y)))
		inward = -inward
		offset = -offset


func _wall_mount(shell: Shell, area: Plan.Area, door_clearances: Array[AABB],
		rng: RandomNumberGenerator, bank_normal := Vector2.ZERO, station := Vector2.ZERO,
		half_station := INF) -> Transform3D:
	var walls: Array[PackedVector2Array] = []
	for i in area.polygon.size():
		if i != area.portal_edge and i != area.grate_edge:
			walls.append(PackedVector2Array([area.polygon[i], area.polygon[(i + 1) % area.polygon.size()]]))
	walls.sort_custom(func(a: PackedVector2Array, b: PackedVector2Array) -> bool:
		return a[0].distance_squared_to(a[1]) > b[0].distance_squared_to(b[1]))
	for wall in walls:
		var a := wall[0]
		var b := wall[1]
		var length := a.distance_to(b)
		if length < 2.0 * TORCH_EDGE_MARGIN:
			break
		var along := a.direction_to(b)
		var inward := along.orthogonal()
		if not area.contains((a + b) * 0.5 + inward * 0.04):
			inward = -inward
		var center := 0.5
		if bank_normal != Vector2.ZERO:
			if inward.dot(bank_normal) < 0.55:
				continue
			center = clampf((station - a).dot(along) / length, TORCH_EDGE_MARGIN / length, 1.0 - TORCH_EDGE_MARGIN / length)
		var shift := minf(0.25, 1.8 / length) if bank_normal != Vector2.ZERO else 0.25
		for offset: float in [center, center - shift, center + shift]:
			var distance := length * offset
			if distance < TORCH_EDGE_MARGIN or length - distance < TORCH_EDGE_MARGIN:
				continue
			var p := a + along * distance
			# На изломе берега соседняя точка может проецироваться на ту же грань.
			if absf((p - station).dot(bank_normal.orthogonal())) >= half_station:
				continue
			if _clear_wall_mount(shell, area, p, inward, door_clearances):
				var at := Vector3(p.x, area.height(p) + TORCH_HEIGHT, p.y)
				return Transform3D(Basis(Vector3.UP, atan2(inward.x, inward.y)), at)
	return Transform3D.IDENTITY


func _clear_wall_mount(shell: Shell, area: Plan.Area, p: Vector2, inward: Vector2,
		door_clearances: Array[AABB]) -> bool:
	# Проверяем полосу кладки вокруг пластины и сухую площадку перед ней.
	var tangent := inward.orthogonal()
	for step in range(-3, 4):
		var wall := p + tangent * (step * TORCH_EDGE_MARGIN / 3.0)
		if shell.section(wall - inward * 0.04).room != null:
			return false
		for depth: float in [0.04, 0.30, 0.65]:
			var inside := shell.section(wall + inward * depth)
			if inside.room != area or inside.water != null or inside.slip != null:
				return false
	var height := area.height(p) + TORCH_HEIGHT
	if area.ceiling(p) < height + 0.12:
		return false
	if area.ceiling(p + inward * 0.24) < height + 0.66:
		return false
	var at := Vector3(p.x, height, p.y)
	for pocket in shell.recess_bounds:
		if pocket.has_point(at):
			return false
	var approach := at + Vector3(inward.x, 0, inward.y) * 1.25
	for clearance in door_clearances:
		if clearance.intersects_segment(at, approach) != null:
			return false
	return true
