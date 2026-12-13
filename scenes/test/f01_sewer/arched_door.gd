@tool
extends RefCounted
## Арочные двери и распашные решётки F01. Размеры заданы в метрах, лицевая сторона смотрит в коридор.

const GratePanel := preload("res://scripts/level/grate_panel.gd")
const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const Layout := preload("res://scenes/test/f01_sewer/door_layout.gd")
const Shell := preload("res://scenes/test/f01_sewer/shell.gd")
const PropMesh := preload("res://scripts/level/prop_mesh.gd")
const PANEL_GRID := Vector2(96, 148)
const CLOSED_CHANCE := 0.75
const AJAR_CHANCE := 0.18
const HALF := 0.80
const HEIGHT := 2.50
const HALF_DEPTH := 0.045
const WINDOW_TEXELS := Rect2i(36, 44, 22, 20)
const FRAME_DEPTH := 0.145
const STOP_Z := -0.075
const SILL := 0.035
const CROWN_STEPS := 12
## Имя, пята и острота арки.
const STYLES := [
	["Claret", 1.76, 0.10],
	["Verdigris", 1.78, 0.0],
	["SmokedOak", 1.78, 0.0],
	["Copper", 1.69, 0.56],
	["Slate", 1.83, 0.12],
	["Honey", 1.94, 0.0],
	["Chestnut", 1.95, 0.0],
	["Oxblood", 1.91, 0.0],
	["Plum", 1.98, 0.0],
]

var leaf: Mesh
var frames := {}
var style: int
var leaf_collision: ConcavePolygonShape3D
var spring: float
var rise: float
var peak: float


static func populate(parent: Node3D, plan: Plan, layout_seed: int, shell: Shell = null) -> void:
	var doors := Node3D.new()
	doors.name = "RoomDoors"
	parent.add_child(doors)
	var rng := RandomNumberGenerator.new()
	rng.seed = layout_seed
	var remaining := range(STYLES.size())
	var palette: Array[int] = []
	var models := {}
	for i in 3:
		var style: int = remaining.pop_at(rng.randi_range(0, remaining.size() - 1))
		palette.append(style)
		models[style] = new(style)
	var layout := Layout.new(plan, rng)
	var grille = new(-1)
	var wood_index := 0
	for site in layout.sites:
		var model = grille
		var label := "CellGate" if site.kind == Layout.Kind.CELL else "CorridorGate"
		if site.kind == Layout.Kind.ROOM:
			# Чередуем выбранные для этажа арки.
			var slot := wood_index % palette.size()
			var pick := rng.randi_range(slot, palette.size() - 1)
			var selected := palette[pick]
			palette[pick] = palette[slot]
			palette[slot] = selected
			model = models[selected]
			label = STYLES[selected][0]
			wood_index += 1
		var with_leaf := site.has_leaf
		var surround: MeshInstance3D = model.instantiate(site.half_width, site.head, site.right_hinge, with_leaf)
		if not with_leaf:
			label = "OpenArch"
		surround.name = "%s_%03d" % [label, doors.get_child_count() + 1]
		surround.position = site.at
		surround.rotation.y = atan2(site.inward.x, site.inward.y)
		if site.passage != null and shell != null:
			model._cut_wall_opening(shell, site.passage, site.inward, site.at.y)
		# Сохраняем исходную последовательность выбора арок для каждого зерна.
		var roll := rng.randf()
		if roll >= CLOSED_CHANCE and roll < CLOSED_CHANCE + AJAR_CHANCE:
			rng.randf_range(30.0, 55.0)
		doors.add_child(surround)

	var links := Node3D.new()
	links.name = "SectionShortcuts"
	parent.add_child(links)
	for site in plan.shortcuts:
		var y := site.roof.height(site.at)
		var surround: MeshInstance3D = models[palette[0]].instantiate(site.half_width,
				site.roof.ceiling(site.at) - y)
		surround.name = "Bolt%03d" % links.get_child_count()
		surround.position = Vector3(site.at.x, y, site.at.y)
		surround.rotation.y = atan2(site.toward.x, site.toward.y)
		if site.roof.id != "SideLink":
			var center := Layout.wall_center(site.roof, site.toward)
			surround.position = Vector3(center.x, y, center.y)
			if shell != null:
				models[palette[0]]._cut_wall_opening(shell, site.roof, site.toward, y)
		links.add_child(surround)
	var canal := plan.branch_canal
	var inward := canal.approach_start().direction_to(canal.door)
	var shortcut: MeshInstance3D = models[palette[0]].instantiate(canal.approach.ribbon_half_width(),
			canal.approach.ceiling(canal.door) - canal.host.base)
	shortcut.name = "CanalShortcut"
	var center := Layout.wall_center(canal.approach, inward)
	shortcut.position = Vector3(center.x, canal.host.base, center.y)
	shortcut.rotation.y = atan2(inward.x, inward.y)
	if shell != null:
		models[palette[0]]._cut_wall_opening(shell, canal.approach, inward, canal.host.base)
	parent.add_child(shortcut)


func _cut_wall_opening(shell: Shell, passage: Plan.Area, inward: Vector2, floor_y: float) -> void:
	var depth := Layout.wall_depth(passage, inward)
	var crown := PackedVector2Array()
	for i in CROWN_STEPS + 1:
		var point := _arch_edge(PI * i / CROWN_STEPS, HALF + 0.085, true, depth * 0.5)
		crown.append(Vector2(point.x, floor_y + point.y + 0.015))
	shell.cut_doorway(passage, inward, depth, crown)


func _init(selected_style: int) -> void:
	style = selected_style
	var spec: Array = STYLES[maxi(0, style)]
	spring = spec[1]
	rise = HEIGHT - spring
	peak = spec[2]
	var panel := PropMesh.new()
	var grille: GratePanel
	if style < 0:
		grille = GratePanel.new(Vector2(0.40, 0.56), Vector2(0, 0.08))
		var crown := PackedVector2Array()
		for i in range(CROWN_STEPS, -1, -1):
			crown.append(_profile(PI * i / CROWN_STEPS, HALF, rise))
		grille.set_leaf(Rect2(-HALF, SILL, HALF * 2, HEIGHT - SILL), crown)
	else:
		var aperture := _wood_panel(panel)
		var texel := (2.0 * HALF) / PANEL_GRID.x
		grille = GratePanel.new(Vector2(texel * 8, aperture.size.y),
				aperture.position + Vector2(7.5 * texel, 0))
		grille.contours.append(GratePanel.rectangle(aperture))
	leaf = grille.build_mesh() if style < 0 else grille.build_mesh(panel.build(_material))
	leaf_collision = leaf.create_trimesh_shape()


func _material(_key: String) -> Material:
	return Shell.MASONRY


func instantiate(half_width := Plan.SIDE_DOOR_HALF, head := Plan.DRY_SPRING,
		right_hinge := false, with_leaf := true) -> MeshInstance3D:
	var size := Vector2(snappedf(half_width, 0.001), snappedf(head, 0.05))
	if not frames.has(size):
		var masonry := PropMesh.new()
		_masonry(masonry, size.x, size.y, false)
		_masonry(masonry, size.x, size.y, true)
		var mesh := masonry.build(_material, Shell.WALL)
		frames[size] = [mesh, mesh.create_trimesh_shape()]
	var surround := MeshInstance3D.new()
	surround.mesh = frames[size][0]
	var body := StaticBody3D.new()
	body.set_meta(&"surface", "stone")
	var fixed_shape := CollisionShape3D.new()
	fixed_shape.shape = frames[size][1]
	body.add_child(fixed_shape)
	surround.add_child(body)
	if not with_leaf:
		return surround
	var door := _make_leaf(right_hinge)
	door.name = "Door"
	surround.add_child(door)
	return surround


func _make_leaf(right_hinge: bool) -> Node3D:
	var door := Node3D.new()
	if right_hinge:
		door.rotation.y = PI
	var pivot := StaticBody3D.new()
	pivot.position.x = -HALF
	pivot.rotation.y = deg_to_rad(160.0 if right_hinge else -160.0)
	door.add_child(pivot)
	var panel := MeshInstance3D.new()
	panel.name = "Mesh"
	panel.position.x = HALF
	if right_hinge:
		panel.scale.z = -1
	panel.mesh = leaf
	pivot.add_child(panel)
	if style < 0:
		pivot.set_meta(&"surface", "metal")
	var collider := CollisionShape3D.new()
	collider.position = panel.position
	collider.shape = leaf_collision
	pivot.add_child(collider)
	return door


func _wood_panel(mesh: PropMesh) -> Rect2:
	var size := Vector2(2.0 * HALF, HEIGHT - SILL)
	var texel := size / PANEL_GRID
	var aperture := Rect2(Vector2(-HALF + WINDOW_TEXELS.position.x * texel.x,
			HEIGHT - WINDOW_TEXELS.end.y * texel.y), Vector2(WINDOW_TEXELS.size) * texel)
	var outline := PackedVector2Array([Vector2(-HALF, SILL), Vector2(HALF, SILL)])
	for i in range(CROWN_STEPS, -1, -1):
		outline.append(_profile(PI * i / CROWN_STEPS, HALF, rise))

	# Четыре части обходят сквозное окошко. Те же контуры задают коллизию.
	for section: Rect2 in [
		Rect2(-HALF, SILL, size.x, aperture.position.y - SILL),
		Rect2(-HALF, aperture.end.y, size.x, HEIGHT - aperture.end.y),
		Rect2(-HALF, aperture.position.y, aperture.position.x + HALF, aperture.size.y),
		Rect2(aperture.end.x, aperture.position.y, HALF - aperture.end.x, aperture.size.y),
	]:
		var clipped := Geometry2D.intersect_polygons(outline, _corners(section))
		_panel_faces(mesh, clipped[0])
	_panel_rim(mesh, "timber", outline)
	var jamb := _corners(aperture)
	jamb.reverse()
	_panel_rim(mesh, "iron", jamb)
	return aperture


static func _corners(rect: Rect2) -> PackedVector2Array:
	return PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y),
			rect.end, Vector2(rect.position.x, rect.end.y)])


func _panel_faces(mesh: PropMesh, polygon: PackedVector2Array) -> void:
	var triangles := Geometry2D.triangulate_polygon(polygon)
	for z: float in [-HALF_DEPTH, HALF_DEPTH]:
		var side := PackedVector3Array()
		for p in polygon:
			side.append(Vector3(p.x, p.y, z))
		var normal := Vector3.BACK * signf(z)
		for i in range(0, triangles.size(), 3):
			mesh.add_triangle("timber", side[triangles[i]], side[triangles[i + 1]],
					side[triangles[i + 2]], normal, normal, normal)


static func _panel_rim(mesh: PropMesh, mat: String, outline: PackedVector2Array) -> void:
	for i in outline.size():
		var p := outline[i]
		var q := outline[(i + 1) % outline.size()]
		var a := Vector3(p.x, p.y, -HALF_DEPTH)
		var b := Vector3(q.x, q.y, -HALF_DEPTH)
		var depth := Vector3.BACK * (2.0 * HALF_DEPTH)
		mesh.add_quad(mat, a, b, b + depth, a + depth, (b - a).cross(depth).normalized())


func _profile(angle: float, half_width: float, lift: float) -> Vector2:
	var x := -cos(angle)
	return Vector2(half_width * x, spring + lift * sin(angle) * (1.0 - peak * absf(x)))


## Выпуклый четырёхугольник в плоскости XY, с лицом и оборотом на разных глубинах.
static func _block(mesh: PropMesh, mat: String, corners: PackedVector2Array, front: float, back: float) -> void:
	var a := PackedVector3Array()
	var b := PackedVector3Array()
	for p in corners:
		a.append(Vector3(p.x, p.y, front))
		b.append(Vector3(p.x, p.y, back))
	mesh.add_quad(mat, a[0], a[1], a[2], a[3], Vector3.FORWARD)
	mesh.add_quad(mat, b[0], b[1], b[2], b[3], Vector3.BACK)
	for i in 4:
		var j := (i + 1) % 4
		var n := (a[j] - a[i]).cross(Vector3.BACK).normalized()
		mesh.add_quad(mat, a[i], a[j], b[j], b[i], n)


## Спереди четверть прикрывает стык закрытого полотна. За ней откос даёт
## петле и арочной верхушке место для поворота в пределах толщины косяка.
func _masonry(mesh: PropMesh, half_width: float, head: float, reveal: bool) -> void:
	var front := STOP_Z if reveal else -FRAME_DEPTH
	var back := FRAME_DEPTH if reveal else STOP_Z
	var depth := back - front
	var z := (front + back) * 0.5
	var inner := HALF + 0.075 if reveal else HALF - 0.018
	var outer := Plan.SIDE_DOOR_HALF + 0.012
	var wing := half_width + 0.012 - outer
	var foot := _arch_edge(0, inner, reveal).y
	var courses := 6 if style == 1 else 5
	var course := foot / courses
	for side: float in [-1, 1]:
		if wing > 0.001:
			mesh.add_box("stone", Vector3(side * (outer + wing * 0.5), head * 0.5, z),
					Vector3(wing, head, depth - 0.036))
		var x := side * (outer + inner) * 0.5
		mesh.add_box("stone", Vector3(x + side * 0.008, foot * 0.5, z),
				Vector3(outer - inner - 0.016, foot, depth - 0.018))
		for i in courses:
			mesh.add_box("stone", Vector3(x, course * (i + 0.5), z),
					Vector3(outer - inner, course - 0.018, depth))
	for i in CROWN_STEPS:
		var a := PI * i / CROWN_STEPS
		var b := PI * (i+1) / CROWN_STEPS
		var ia := _arch_edge(a, inner, reveal)
		var ib := _arch_edge(b, inner, reveal)
		var oa := Vector2(-outer * cos(a), ia.y + 0.245 * sin(a))
		var ob := Vector2(-outer * cos(b), ib.y + 0.245 * sin(b))
		_block(mesh, "stone", [ia, ib, ob, oa], front + 0.012, back - 0.012)
		_block(mesh, "stone", [oa, ob, Vector2(ob.x, head+0.02),
				Vector2(oa.x, head+0.02)], front + 0.018, back - 0.018)
		_block(mesh, "stone", [ia.lerp(ib, 0.024), ib.lerp(ia, 0.024),
				ob.lerp(oa, 0.024), oa.lerp(ob, 0.024)], front, back)
	if style >= 6:
		var y := _arch_edge(PI * 0.5, inner, reveal).y
		_block(mesh, "stone", [Vector2(-0.09,y), Vector2(0.09,y),
				Vector2(0.14,y+0.27), Vector2(-0.14,y+0.27)], front - 0.009, back + 0.009)


func _arch_edge(angle: float, inner: float, reveal: bool, half_depth := FRAME_DEPTH) -> Vector2:
	if not reveal:
		return _profile(angle, inner, rise - 0.018)
	var x := -inner * cos(angle)
	# Радиус дуги от ближайшей петли до тыльной стороны откоса.
	var radius := Vector2(HALF - absf(x), half_depth + 0.012).length()
	var sample_angle := acos(1.0 - minf(radius / HALF, 1.0))
	return Vector2(x, _profile(sample_angle, HALF, rise).y + 0.035)
