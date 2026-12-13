@tool
extends RefCounted
## Каменная кладка временного макета F01. Координата u идёт поперёк ручья.

const Plan := preload("res://scenes/test/f01_sewer/plan.gd")
const MASONRY := preload("res://white.tres")
const STEPS := 4
var surface := SurfaceTool.new()
var treads := SurfaceTool.new()
var has_stone := false
var has_treads := false
var collision := PackedVector3Array()
var bridge: Plan.Bridge


func _init() -> void:
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	treads.begin(Mesh.PRIMITIVE_TRIANGLES)
	treads.set_material(preload("res://white.tres"))


func build() -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = "StoneBridges"
	surface.set_material(MASONRY)
	node.mesh = ArrayMesh.new()
	if has_stone:
		surface.index()
		surface.commit(node.mesh)
	if has_treads:
		treads.index()
		treads.commit(node.mesh)
	return node


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, facing: Vector3,
		draw := true, solid := true) -> void:
	for tri: Array in [[a, b, c], [a, c, d]]:
		var normal: Vector3 = (tri[2] - tri[0]).cross(tri[1] - tri[0])
		if normal.length_squared() < 0.0000000001:
			continue
		if normal.dot(facing) < 0:
			tri.reverse()
			normal = -normal
		normal = normal.normalized()
		if draw:
			has_stone = true
			for pt: Vector3 in tri:
				surface.set_normal(normal)
				surface.add_vertex(pt)
		if solid:
			collision.append_array(PackedVector3Array(tri))


func _strip(a: Vector2, b: Vector2, facing: Vector3, draw := true, solid := true) -> void:
	var w := bridge.width * 0.5
	_quad(bridge.point(a.x,-w,a.y), bridge.point(b.x,-w,b.y),
			bridge.point(b.x,w,b.y), bridge.point(a.x,w,a.y), facing, draw, solid)


func _cheek(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> void:
	for side: float in [-1, 1]:
		var v := side * bridge.width * 0.5
		var outward := bridge.across.orthogonal() * side
		_quad(bridge.point(a.x,v,a.y), bridge.point(b.x,v,b.y),
				bridge.point(c.x,v,c.y), bridge.point(d.x,v,d.y), Vector3(outward.x,0,outward.y))


## Проступи и подступенки лежат над гладкой коллизией марша.
func _step_face(a: Vector3, b: Vector3, c: Vector3, d: Vector3, facing: Vector3,
		near_v: float, far_v: float) -> void:
	has_treads = true
	var across := a.direction_to(b)
	var left_u := a.dot(across) * 0.8
	var right_u := b.dot(across) * 0.8
	var points := [a, b, c, d]
	var uv := [Vector2(left_u, near_v), Vector2(right_u, near_v),
			Vector2(right_u, far_v), Vector2(left_u, far_v)]
	var indices := [0, 1, 2, 0, 2, 3]
	if (c - a).cross(b - a).dot(facing) < 0:
		indices.reverse()
	for i: int in indices:
		treads.set_normal(facing)
		treads.set_uv(uv[i])
		treads.add_vertex(points[i])


func _steps(foot: Vector3, top: Vector3, half_width: Vector3, count: int, side_caps := false) -> void:
	var front := Vector3(foot.x - top.x, 0, foot.z - top.z).normalized()
	for i in count:
		var low := foot.lerp(top, float(i) / count)
		var next := foot.lerp(top, float(i + 1) / count)
		var nose := Vector3(low.x, next.y, low.z)
		if side_caps:
			_step_face(low - half_width, low + half_width, nose + half_width, nose - half_width, front, 0.978, 0.35)
			_step_face(nose - half_width, nose + half_width, next + half_width, next - half_width, Vector3.UP, 0.35, 0.022)
		else:
			_quad(low - half_width, low + half_width, nose + half_width, nose - half_width, front, true, false)
			_quad(nose - half_width, nose + half_width, next + half_width, next - half_width, Vector3.UP, true, false)
		if side_caps:
			for side: float in [-1, 1]:
				var offset := half_width * side
				_quad(low + offset, nose + offset, next + offset, low + offset, offset, true, false)


func add_bank_steps(area: Plan.Area) -> void:
	var along := area.gradient.normalized()
	var across := along.orthogonal()
	var half_run := along * area.bounds.size * 0.5
	var foot := area.bounds.get_center() - half_run
	var top := area.bounds.get_center() + half_run
	var low := Vector3(foot.x, area.height(foot), foot.y)
	var high := Vector3(top.x, area.height(top), top.y)
	var count := ceili((high.y - low.y) / (Plan.Bridge.RISE / STEPS))
	var width := area.bounds.size.dot(across.abs())
	_steps(low, high, Vector3(across.x, 0, across.y) * width * 0.5, count, true)


## Широкие плиты лежат вперевязку. Фаска на носике и продольных швах
## остаётся видимой при освещении с любой стороны. Коллизию даёт пол перехода.
func add_branch_steps(area: Plan.Area) -> void:
	var left := area.polygon[0]
	var end := area.polygon[1]
	if area.height(left) > area.height(end):
		left = area.polygon[1]
		end = area.polygon[0]
	var span := area.polygon[-1] - area.polygon[0]
	var width := span.length()
	var across := Vector3(span.x, 0, span.y) / width
	var count := roundi((area.height(end) - area.height(left)) / Plan.STEP_RISE)
	var tread := Vector3(end.x - left.x, 0, end.y - left.y) / count
	var front := Vector3(-area.gradient.x, 0, -area.gradient.y).normalized()
	var toe := Vector3(left.x, area.height(left), left.y)
	var block := width / maxi(2, roundi(width / 0.85))
	const BEVEL := 0.028
	for row in count:
		var nose := toe + tread * row + Vector3.UP * (Plan.STEP_RISE * (row + 1))
		var offset := 0.0
		var joint := block if row % 2 == 0 else block * 0.5
		while offset < width - 0.001:
			var a := nose + across * offset
			var b := nose + across * minf(joint, width)
			var lip_a := a - Vector3.UP * BEVEL
			var lip_b := b - Vector3.UP * BEVEL
			var inset := across * BEVEL * 0.6
			var cap_a := a + inset
			var cap_b := b - inset
			var bevel := tread.normalized() * BEVEL
			var rear_a := cap_a + tread - bevel
			var rear_b := cap_b + tread - bevel
			_quad(a - Vector3.UP * Plan.STEP_RISE, b - Vector3.UP * Plan.STEP_RISE, lip_b, lip_a, front, true, false)
			_quad(lip_a, lip_b, cap_b + bevel, cap_a + bevel, front + Vector3.UP, true, false)
			_quad(cap_a + bevel, cap_b + bevel, rear_b, rear_a, Vector3.UP, true, false)
			_quad(lip_a, cap_a + bevel, rear_a, lip_a + tread, Vector3.UP - across, true, false)
			_quad(lip_b, cap_b + bevel, rear_b, lip_b + tread, Vector3.UP + across, true, false)
			_quad(rear_a, rear_b, lip_b + tread, lip_a + tread, Vector3.UP - front, true, false)
			offset = joint
			joint += block


func add_bridge(spec: Plan.Bridge) -> void:
	bridge = spec
	var radius := bridge.span * 0.79
	var crown := bridge.crown_half()
	var foot := bridge.span + Plan.Bridge.RUN
	var rise := Plan.Bridge.RISE
	var arch_rise := minf(radius, 1.64)
	var spring := rise - 0.33 - arch_rise
	var segments := 9 if bridge.span < 2 else 17
	var stations: Array[float] = [-foot, -bridge.span, -radius, -crown, crown, radius, bridge.span, foot]
	var arch := PackedVector2Array()
	for i in segments + 1:
		var angle := PI * i / segments
		var joint := Vector2(-radius * cos(angle), spring + arch_rise * sin(angle))
		arch.append(joint)
		stations.append(joint.x)
	for side: float in [-1, 1]:
		var width_axis := bridge.across.orthogonal() * bridge.width * 0.5
		_steps(bridge.point(side * foot, 0, 0), bridge.point(side * crown, 0, rise),
				Vector3(width_axis.x, 0, width_axis.y), STEPS)
		for i in STEPS:
			var u := side * lerpf(foot, crown, float(i) / STEPS)
			stations.append(u)
		_strip(Vector2(side*foot,0), Vector2(side*crown,rise), Vector3.UP, false)
	_strip(Vector2(-crown,rise), Vector2(crown,rise), Vector3.UP)
	stations.sort()
	for i in range(1, stations.size()):
		var u := stations[i-1]
		var v := stations[i]
		if v-u < 0.0001:
			continue
		var mid := (u+v) * 0.5
		var top := rise * clampi(ceili((foot-absf(mid)) / (foot-crown) * STEPS), 1, STEPS) / STEPS
		var ya := 0.0
		var yb := 0.0
		if absf(mid) < bridge.span:
			ya = Plan.BED_Y
			yb = Plan.BED_Y
		if absf(mid) < radius:
			for j in range(1, arch.size()):
				if mid <= arch[j].x:
					var a := arch[j-1]
					var b := arch[j]
					ya = lerpf(a.y,b.y,inverse_lerp(a.x,b.x,u))
					yb = lerpf(a.y,b.y,inverse_lerp(a.x,b.x,v))
					break
			_strip(Vector2(u,ya), Vector2(v,yb), Vector3.DOWN)
		_cheek(Vector2(u,ya), Vector2(v,yb), Vector2(v,top), Vector2(u,top))
	for side: float in [-1, 1]:
		var inward := -side * Vector3(bridge.across.x,0,bridge.across.y)
		_strip(Vector2(side*radius,Plan.BED_Y), Vector2(side*radius,spring), inward)
	# Выступающие клинья обрамляют дугу. Узкие швы оставляют видимой кладку за ними.
	for i in segments:
		var a := arch[i].lerp(arch[i+1], 0.025)
		var b := arch[i].lerp(arch[i+1], 0.975)
		var radial := Vector2(-(b.y-a.y), b.x-a.x).normalized() * 0.16
		_arch_stone(PackedVector2Array([a,b,b+radial,a+radial]))


func _arch_stone(outline: PackedVector2Array) -> void:
	var center := (outline[0] + outline[1] + outline[2] + outline[3]) * 0.25
	for side: float in [-1, 1]:
		var foot := side * bridge.width * 0.5
		var shoulder := foot + side * 0.04
		var front := shoulder + side * 0.025
		var normal := bridge.across.orthogonal() * side
		var outward := Vector3(normal.x, 0, normal.y)
		var face := PackedVector3Array()
		for i in 4:
			var a := outline[i]
			var b := outline[(i+1) % 4]
			var bevel_a := a.move_toward(center, 0.018)
			var bevel_b := b.move_toward(center, 0.018)
			var edge := b-a
			var edge_normal := Vector3(bridge.across.x*edge.y, -edge.x, bridge.across.y*edge.y).normalized()
			_quad(bridge.point(a.x,foot,a.y), bridge.point(b.x,foot,b.y),
					bridge.point(b.x,shoulder,b.y), bridge.point(a.x,shoulder,a.y), edge_normal, true, false)
			_quad(bridge.point(a.x,shoulder,a.y), bridge.point(b.x,shoulder,b.y),
					bridge.point(bevel_b.x,front,bevel_b.y), bridge.point(bevel_a.x,front,bevel_a.y),
					edge_normal+outward, true, false)
			face.append(bridge.point(bevel_a.x,front,bevel_a.y))
		_quad(face[0], face[1], face[2], face[3], outward, true, false)
