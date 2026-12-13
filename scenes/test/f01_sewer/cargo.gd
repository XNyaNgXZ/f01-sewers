@tool
extends RefCounted
const PropMesh := preload("res://scripts/level/prop_mesh.gd")
var _meshes := {}


func _material(_name: String) -> Material:
	return preload("res://white.tres")


func make_crate(size := 0.55, _seed_value := 1) -> StaticBody3D:
	var prop := StaticBody3D.new()
	_mesh(prop, "Crate", _crate_mesh(size))
	var shape := BoxShape3D.new()
	shape.size = Vector3.ONE * size * 0.96
	_shape(prop, shape, Vector3(0.0, size * 0.5, 0.0))
	return prop


## Бочка с брюшком и двумя металлическими обручами.
func make_barrel(height := 0.85, _seed_value := 1) -> StaticBody3D:
	var prop := StaticBody3D.new()
	_mesh(prop, "Barrel", _barrel_mesh(height))
	var shape := CylinderShape3D.new()
	shape.radius = height * 0.36
	shape.height = height * 0.96
	_shape(prop, shape, Vector3(0.0, height * 0.5, 0.0))
	return prop


func make_pot(height := 0.44, _seed_value := 1) -> StaticBody3D:
	var prop := StaticBody3D.new()
	_mesh(prop, "Pot", _pot_mesh(height))
	var shape := CylinderShape3D.new()
	shape.radius = height * 0.42
	shape.height = height * 0.94
	_shape(prop, shape, Vector3(0.0, height * 0.5, 0.0))
	return prop


func make_bottle(height := 0.34, variant := 0, _seed_value := 1) -> StaticBody3D:
	var shape_variant := posmod(variant, 6)
	var prop := StaticBody3D.new()
	_mesh(prop, "Bottle", _bottle_mesh(height, shape_variant))
	var collision := CylinderShape3D.new()
	collision.radius = height * (0.20 if shape_variant == 1 else 0.17)
	collision.height = height * 0.96
	_shape(prop, collision, Vector3(0.0, height * 0.5, 0.0))
	return prop


func _mesh(prop: StaticBody3D, node_name: String, mesh: Mesh) -> void:
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	prop.add_child(instance)


func _shape(prop: StaticBody3D, shape: Shape3D, offset: Vector3) -> void:
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.position = offset
	prop.add_child(collision)


func _crate_mesh(size: float) -> ArrayMesh:
	var key := "crate_%.3f" % size
	if not _meshes.has(key):
		var pm := PropMesh.new()
		var h := size * 0.5
		pm.add_box("planks_prop", Vector3(0.0, h, 0.0), Vector3.ONE * size * 0.96)
		var t := size * 0.09
		for axis in 3:
			for sa in [-1.0, 1.0]:
				for sb in [-1.0, 1.0]:
					var center := Vector3(0.0, h, 0.0)
					var dims := Vector3.ONE * t
					dims[axis] = size
					center[(axis + 1) % 3] += sa * (h - t * 0.5)
					center[(axis + 2) % 3] += sb * (h - t * 0.5)
					pm.add_box("dark_wood", center, dims)
		_meshes[key] = pm.build(_material)
	var result: ArrayMesh = _meshes[key]
	return result


func _barrel_mesh(height: float) -> ArrayMesh:
	var key := "barrel_%.3f" % height
	if not _meshes.has(key):
		var pm := PropMesh.new()
		var r := height * 0.34
		var belly := r * 1.12
		# Три кольца дощатого тела: низ, брюшко, верх.
		pm.add_cylinder("planks_prop", Vector3(0.0, 0.0, 0.0), Vector3(0.0, height * 0.25, 0.0),
			r, belly, 9, "dark_wood")
		pm.add_cylinder("planks_prop", Vector3(0.0, height * 0.25, 0.0), Vector3(0.0, height * 0.75, 0.0),
			belly, belly, 9, "")
		pm.add_cylinder("planks_prop", Vector3(0.0, height * 0.75, 0.0), Vector3(0.0, height, 0.0),
			belly, r, 9, "dark_wood")
		# Обручи.
		for k in [0.18, 0.82]:
			pm.add_cylinder("metal_prop", Vector3(0.0, height * k - 0.015, 0.0),
				Vector3(0.0, height * k + 0.015, 0.0), belly + 0.012, belly + 0.012, 9, "")
		_meshes[key] = pm.build(_material)
	var result: ArrayMesh = _meshes[key]
	return result


func _pot_mesh(height: float) -> ArrayMesh:
	var key := "pot_%.3f" % height
	if not _meshes.has(key):
		var pm := PropMesh.new()
		var r := height * 0.44
		# Профиль: дно, брюшко, сужение к горлышку, венчик.
		pm.add_cylinder("ceramic", Vector3(0.0, 0.0, 0.0), Vector3(0.0, height * 0.42, 0.0),
			r * 0.45, r, 9, "ceramic")
		pm.add_cylinder("ceramic", Vector3(0.0, height * 0.42, 0.0), Vector3(0.0, height * 0.85, 0.0),
			r, r * 0.55, 9, "")
		pm.add_cylinder("ceramic", Vector3(0.0, height * 0.85, 0.0), Vector3(0.0, height, 0.0),
			r * 0.55, r * 0.7, 9, "")
		# Тёмная заглушка в горлышке: через венчик горшок не просвечивает насквозь.
		pm.add_cylinder("ceramic_dark", Vector3(0.0, height * 0.7, 0.0),
			Vector3(0.0, height * 0.84, 0.0), r * 0.5, r * 0.5, 9, "ceramic_dark")
		# Внутренняя стенка горлышка и кромка венчика: у сетки односторонние
		# грани, поэтому без них горлышко сверху прозрачное.
		var r_out_top := r * 0.7
		var r_in_top := r * 0.62
		var r_in_bot := r * 0.46
		var y_top := height
		var y_bot := height * 0.84
		var slope := (r_in_top - r_in_bot) / (y_top - y_bot)
		for j in 9:
			var a0 := TAU * j / 9
			var a1 := TAU * (j + 1) / 9
			var d0 := Vector3(cos(a0), 0.0, sin(a0))
			var d1 := Vector3(cos(a1), 0.0, sin(a1))
			var n0 := (-d0 + Vector3.UP * slope).normalized()
			var n1 := (-d1 + Vector3.UP * slope).normalized()
			var p00 := d0 * r_in_top
			p00.y = y_top
			var p01 := d1 * r_in_top
			p01.y = y_top
			var p10 := d0 * r_in_bot
			p10.y = y_bot
			var p11 := d1 * r_in_bot
			p11.y = y_bot
			pm.add_triangle("ceramic", p00, p10, p11, n0, n0, n1)
			pm.add_triangle("ceramic", p00, p11, p01, n0, n1, n1)
			var q00 := d0 * r_out_top
			q00.y = y_top
			var q01 := d1 * r_out_top
			q01.y = y_top
			pm.add_triangle("ceramic", q00, p00, p01, Vector3.UP, Vector3.UP, Vector3.UP)
			pm.add_triangle("ceramic", q00, p01, q01, Vector3.UP, Vector3.UP, Vector3.UP)
		_meshes[key] = pm.build(_material)
	var result: ArrayMesh = _meshes[key]
	return result


func _bottle_mesh(height: float, variant: int) -> ArrayMesh:
	var key := "bottle_%.3f_%d" % [height, variant]
	if not _meshes.has(key):
		var pm := PropMesh.new()
		var glass: String = ["bottle_amber", "bottle_brown", "bottle_green", "bottle_teal",
			"bottle_blue", "bottle_red"][variant]
		var body_radius := height * (0.20 if variant == 1 else (0.16 if variant == 4 else 0.175))
		var neck_radius := body_radius * (0.48 if variant != 2 else 0.62)
		var shoulder_y := height * (0.52 if variant == 1 else 0.60)
		var neck_y := height * (0.78 if variant == 1 else 0.84)
		var sides := 6 if variant in [1, 4] else 8
		pm.add_cylinder(glass, Vector3(0.0, 0.0, 0.0), Vector3(0.0, shoulder_y, 0.0),
			body_radius * 0.88, body_radius, sides, glass)
		pm.add_cylinder(glass, Vector3(0.0, shoulder_y, 0.0), Vector3(0.0, neck_y, 0.0),
			body_radius, neck_radius, sides, "")
		pm.add_cylinder(glass, Vector3(0.0, neck_y, 0.0), Vector3(0.0, height * 0.94, 0.0),
			neck_radius, neck_radius * 0.92, sides, "")
		pm.add_cylinder("bottle_cork", Vector3(0.0, height * 0.935, 0.0),
			Vector3(0.0, height * 0.995, 0.0), neck_radius * 0.82, neck_radius * 0.82, sides,
			"bottle_cork")
		var label_material := "bottle_label_dark" if variant in [1, 4] else "bottle_label"
		var label_bottom := height * (0.26 if variant == 1 else 0.32)
		var label_top := height * (0.40 if variant == 1 else 0.47)
		pm.add_cylinder(label_material, Vector3(0.0, label_bottom, 0.0),
			Vector3(0.0, label_top, 0.0), body_radius * 1.008, body_radius * 1.008, sides, "")
		# Один короткий светлый поясок читается как блик даже при низком разрешении.
		pm.add_cylinder("bottle_glint", Vector3(0.0, height * 0.57, body_radius * 0.86),
			Vector3(0.0, height * 0.62, body_radius * 0.86), body_radius * 0.028,
			body_radius * 0.028, 4, "")
		_meshes[key] = pm.build(_material)
	var result: ArrayMesh = _meshes[key]
	return result
