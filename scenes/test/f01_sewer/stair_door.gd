@tool
extends "res://scripts/level/prop_mesh.gd"
## Два выхода из F01. Полотна отмечают конец доступного этажа.

static func place(parent: Node3D, hidden_door: bool, at: Vector3, yaw: float) -> void:
	var art := new()
	art.door(hidden_door)
	var model := MeshInstance3D.new()
	model.name = "HiddenStairDoor" if hidden_door else "MainStairDoor"
	model.mesh = art.build(func(_part: String) -> Material: return preload("res://white.tres"))
	model.position = at
	model.rotation.y = yaw
	parent.add_child(model)
	model.create_trimesh_collision()


func ring(mat: String, center: Vector3, radius: float, thickness: float) -> void:
	for i in 8:
		var a := PI * i / 4.0
		var b := a + PI / 4.0
		var p := center + Vector3(cos(a), sin(a), 0) * radius
		var q := center + Vector3(cos(b), sin(b), 0) * radius
		add_cylinder(mat, p, q, thickness, thickness, 5, mat)

func wheat_stamp(at: Vector3, s: float) -> void:
	add_box("brass", at, Vector3(0.035, 0.34, 0.035)*s)
	for side: float in [-1, 1]:
		for i in 2:
			add_box("brass", at + Vector3(0.055*side, 0.090*i, 0)*s,
					Vector3(0.056, 0.15, 0.04)*s, Basis(Vector3.BACK, -side*0.68))

func door(hidden_door: bool) -> void:
	var w := 1.15 if hidden_door else 1.55
	for i in 6:
		add_box("wood", Vector3(w * ((i + 0.5) / 6.0 - 0.5), 1.05, 0.035),
				Vector3(w / 6.0 - 0.012, 2.10, 0.11))
	for sign_value: float in [-1, 1]:
		add_box("stone", Vector3(sign_value * (w * 0.5 + 0.10), 1.15, 0.04), Vector3(0.2, 2.3, 0.29))
	add_box("stone", Vector3(0, 2.23, 0.04), Vector3(w + 0.4, 0.24, 0.31))
	for y: float in [0.35, 1.68]:
		add_box("iron", Vector3(0, y, 0.116), Vector3(w * 0.93, 0.11, 0.045))
	if not hidden_door:
		wheat_stamp(Vector3(0, 1.38, 0.126), 1.0)
	var plate := Vector3(w * 0.28, 1.05, 0.138)
	add_box("iron" if hidden_door else "brass", plate, Vector3(0.22, 0.32, 0.04))
	ring("iron", plate + Vector3(0, -0.02, 0.057), 0.073, 0.018)
