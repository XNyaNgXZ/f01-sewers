@tool
extends StaticBody3D
## Решётка для проёма, заданного прямо в сцене. Контур лежит в локальной плоскости XY.

const GratePanel := preload("res://scripts/level/grate_panel.gd")

@export var outline: PackedVector2Array
@export var cell := Vector2(0.52, 0.58)
@export var grid_origin := Vector2.ZERO
@export var plane := Transform3D.IDENTITY


func _ready() -> void:
	if outline.size() < 3:
		return
	var panel := GratePanel.new(cell, grid_origin)
	panel.contours.append(outline)
	var iron := MeshInstance3D.new()
	iron.name = "Grille"
	iron.mesh = panel.build_mesh()
	iron.transform = plane
	add_child(iron)
	var collider := CollisionShape3D.new()
	collider.transform = plane
	collider.shape = panel.fixed_shape()
	add_child(collider)
	set_meta(&"surface", "metal")
