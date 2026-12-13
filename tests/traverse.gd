extends SceneTree

const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const Network := preload("res://scenes/test/f01_sewer/network.gd")

var level: Node3D
var player: CharacterBody3D
var failed := false


func _initialize() -> void:
	run.call_deferred()


func require(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)


func walk(points: Array) -> bool:
	if points.is_empty():
		require(false, "No path")
		return false
	Input.action_press(&"walk_forward")
	for t: Vector3 in points:
		var frames := ceili(player.position.distance_to(t) * 28) + 45
		var reached := false
		for i in frames:
			var diff := t - player.position
			if Vector2(diff.x, diff.z).length() < 0.08:
				reached = absf(diff.y) < 0.16
				break
			player.rotation.y = atan2(-diff.x, -diff.z)
			await physics_frame
		if not reached:
			Input.action_release(&"walk_forward")
			for j in player.get_slide_collision_count():
				var hit := player.get_slide_collision(j)
				print("Blocked by ", hit.get_collider().get_path(), " at ", hit.get_position(), " normal ", hit.get_normal())
			require(false, "Seed %s stuck at %s toward %s, floor %s" % [level.current_seed, player.position, t, player.is_on_floor()])
			return false
	Input.action_release(&"walk_forward")
	return true


func teleport(at: Vector3) -> void:
	player.position = at + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	for i in 7:
		await physics_frame


func route() -> void:
	var p: Plan = level.plan
	var cell := player.position
	var hall := p.prisons[0].bounds.get_center()
	if not await walk([Vector3(cell.x, 0, hall.y)]):
		return
	print("Walked out of start cell: ", player.position.distance_to(cell))
	# От камер идём на запад к причалу, затем вдоль восточного берега.
	var n := p.network
	var graph := p.bank_graph(true)
	var pier := p.marks["FER"]
	if not await walk([Vector3(pier.x, 0, hall.y), pier]):
		return
	var from := graph.get_closest_point(pier)
	for to: int in [p.key_rooms[0], Network.MAIN_STAIR, n.basin, Network.HIDDEN_STAIR, n.dock]:
		var at := p.marks["FER"] if to == n.dock else Vector3(p.rooms[to].hub.x, p.rooms[to].ceiling_area.base, p.rooms[to].hub.y)
		var target := graph.get_closest_point(at)
		if not await walk(Array(graph.get_point_path(from, target))):
			return
		if to == Network.MAIN_STAIR or to == Network.HIDDEN_STAIR:
			var stair := main_stair() if to == Network.MAIN_STAIR else hidden_stair()
			if not await walk(stair):
				return
			stair.reverse()
			if not await walk(stair):
				return
		from = target
	# Подход к каждому мосту и выход из воды проверяем отдельно.
	require(not p.bridges.is_empty(), "No bridges")
	for bridge in p.bridges:
		var bank := bridge.span + 1.30 if bridge == p.bridges[0] else Plan.BANK_LINE
		var points := Plan.bridge_route(bridge, bank)
		await teleport(points[0])
		if not await walk(points):
			return
	var quay := p.rooms[n.dock].box
	for ramp in p.areas:
		if ramp.kind != Plan.Kind.SLIP or not quay.encloses(ramp.bounds):
			continue
		var uphill := ramp.gradient.normalized()
		var run := ramp.bounds.size.dot(uphill.abs())
		var toe := ramp.bounds.get_center() - uphill * (run * 0.5 + 0.45)
		var bank := ramp.bounds.get_center() + uphill * (run * 0.5 + 0.75)
		await teleport(Vector3(toe.x, Plan.WATER_Y, toe.y))
		if await walk([Vector3(bank.x, 0.0, bank.y)]):
			print("Walked from water to bank")
		return
	require(false, "No steps at the dock")


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].begins_with("--seed=") or not args[0].substr(7).is_valid_int() or int(args[0].substr(7)) < 0:
		printerr("Usage: godot --headless --fixed-fps 60 --script tests/traverse.gd -- --seed=19")
		quit(1)
		return
	if change_scene_to_file("res://scenes/test/f01_sewer/f01_sewer.tscn") != OK:
		quit(1)
		return
	await scene_changed
	level = current_scene
	player = level.get_node("Player")
	var expected := int(args[0].substr(7))
	require(level.current_seed == expected, "Seed mismatch")
	require(level.find_children("*", "Light3D", true, false).is_empty(), "Light present")
	require(level.find_children("*", "RigidBody3D", true, false).is_empty(), "Moving prop")
	for geo: GeometryInstance3D in level.generated.find_children("*", "GeometryInstance3D", true, false):
		var mat := geo.material_override as StandardMaterial3D
		require(mat and mat.albedo_color == Color.WHITE and mat.albedo_texture == null and mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and geo.cast_shadow == 0, "Surface " + str(geo.get_path()))
	for i in 7:
		await physics_frame
	require(player.is_on_floor(), "Start has no floor")
	await route()
	if not failed:
		print("Seed %d: both stairs and %d bridges passed" % [expected, level.plan.bridges.size()])
	quit(1 if failed else 0)


func main_stair() -> Array:
	return [Vector3(51.25, 0, 9.5), Vector3(51.25, -1.92, 3.5), Vector3(51.25, -1.92, 2),
			Vector3(53.5, -1.92, 2), Vector3(62.5, 2.04, 2), Vector3(64.75, 2.04, 2),
			Vector3(64.75, 2.04, 3.5), Vector3(64.75, 6, 12.5 - Plan.MIN_LANDING), level.plan.marks["M01_u"]]


func hidden_stair() -> Array:
	return [Vector3(16.625, 0, 51), Vector3(16.625, 3, 57),
			Vector3(16.625, 3, 61), Vector3(16.625, 6, 67 - Plan.MIN_LANDING), Vector3(16.625, 6, 68.5),
			level.plan.marks["H01_u"]]
