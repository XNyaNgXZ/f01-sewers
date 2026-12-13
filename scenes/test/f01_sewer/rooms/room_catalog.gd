@tool
extends RefCounted
## Локальная ось Z идёт от входа в комнату. Высоты отсчитываются от порога.
const Shipyard := preload("shipyard.tscn")
const GATE_Z := 14.0
const NECK := 2.5
const ENTRY_HALF := 1.35
const PIPE_CENTER := -3.5
const PIPE_HALF := 0.85

class Room:
	var title: String
	var scene: PackedScene
	var outline: PackedVector2Array
	var floor_y: float
	var ceiling_y: float
	var open_roof: bool
	var pipe_return: bool
	var placement: Transform2D
	var entry_length := NECK
	var elevation: float
	var map_point: Vector2

	func _init(label: String, model: PackedScene, polygon: PackedVector2Array,
			bottom: float, top: float, roof_open := false, has_return := false) -> void:
		title = label
		scene = model
		outline = polygon
		floor_y = bottom
		ceiling_y = top
		open_roof = roof_open
		pipe_return = has_return

	func build() -> Node3D:
		var node := scene.instantiate() as Node3D
		node.position = Vector3(placement.origin.x, elevation, placement.origin.y)
		node.rotation.y = atan2(placement.y.x, placement.y.y)
		return node


static func rooms() -> Array[Room]:
	return [
		Room.new("Подземная лодочная верфь", Shipyard,
				[Vector2(-6,0), Vector2(6,0), Vector2(6,GATE_Z), Vector2(-6,GATE_Z)], -4.72, 5.7),
		Room.new("Ливневый колодец под площадью", preload("storm_shaft.tscn"),
				[Vector2(-2,0), Vector2(2,0), Vector2(4.8,2.8), Vector2(4.8,6.8),
				Vector2(2,9.6), Vector2(-2,9.6), Vector2(-4.8,6.8), Vector2(-4.8,2.8)], 0, 11, true),
		Room.new("Корневой пролом", preload("root_breach.tscn"),
				[Vector2(-3,0), Vector2(3,0), Vector2(6,3), Vector2(5,8), Vector2(6,11),
				Vector2(2.5,15), Vector2(-3.5,14), Vector2(-6,10), Vector2(-5,6), Vector2(-6,3)], -1.8, 5.2),
		Room.new("Часовня у сточной воды", preload("drain_chapel.tscn"),
				[Vector2(-4,0), Vector2(4,0), Vector2(4,10), Vector2(2.3,13),
				Vector2(-2.3,13), Vector2(-4,10)], 0, 5.9, true),
		Room.new("Галерея керамических труб", preload("pipe_gallery.tscn"),
				[Vector2(-5,0), Vector2(3,0), Vector2(3,3), Vector2(5,3),
				Vector2(5,15), Vector2(3,17), Vector2(-5,17)], 0, 5.4, false, true),
	]
