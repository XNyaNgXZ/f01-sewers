@tool
extends MeshInstance3D
## Открытая деревянная лодка в доке. Сечения идут от транца к форштевню.

const Timber := preload("res://scripts/level/prop_mesh.gd")
const FLOORBOARD_Y := -0.70
# Координата по длине, полуширина, высота борта, высота днища.
const STATIONS := [Vector4(4.8, 1.22, 0.15, -1.20), Vector4(6.1, 1.68, 0.02, -1.44),
		Vector4(8.5, 1.78, -0.08, -1.49), Vector4(10.5, 1.51, 0.0, -1.40),
		Vector4(12.1, 0.92, 0.19, -1.18), Vector4(13.45, 0.075, 0.53, -0.68)]

func _ready() -> void:
	var hull := Timber.new()
	var bands := ["bottom", "bottom", "side", "rim", "inside", "inside", "inside"]
	for side: float in [-1, 1]:
		var previous := PackedVector3Array()
		for station: Vector4 in STATIONS:
			var w := station.y * side
			var rim := station.z
			var bed := station.w
			var section := PackedVector3Array([Vector3(0, bed, station.x),
					Vector3(0.45 * w, bed + 0.06, station.x), Vector3(0.82 * w, bed + 0.53, station.x),
					Vector3(w, rim, station.x), Vector3(0.91 * w, rim, station.x),
					Vector3(0.73 * w, maxf(FLOORBOARD_Y, bed + 0.61), station.x),
					Vector3(0.41 * w, maxf(FLOORBOARD_Y, bed + 0.21), station.x),
					Vector3(0, maxf(FLOORBOARD_Y, bed + 0.18), station.x)])
			if not previous.is_empty():
				for i in bands.size():
					var a := previous[i]
					var b := previous[i + 1]
					var normal := (b - a).cross(section[i] - a).normalized() * side
					hull.add_quad(bands[i], a, b, section[i + 1], section[i], normal)
			previous = section
	for station: Vector4 in [STATIONS.front(), STATIONS.back()]:
		var z := station.x
		var w := station.y
		var top := station.z
		var bed := station.w
		var cap := PackedVector2Array([Vector2(w, top), Vector2(0.82 * w, bed + 0.53),
				Vector2(0.45 * w, bed + 0.06)])
		for i in cap.size() - 1:
			var high := cap[i]
			var low := cap[i + 1]
			hull.add_quad("inside", Vector3(-high.x, high.y, z), Vector3(high.x, high.y, z),
					Vector3(low.x, low.y, z), Vector3(-low.x, low.y, z), Vector3.FORWARD, true)
		var bottom := cap[-1]
		hull.add_flat_triangle("bottom", Vector3(-bottom.x, bottom.y, z), Vector3(bottom.x, bottom.y, z),
				Vector3(0, bed, z), Vector3.FORWARD, true)
	hull.add_box("seat", Vector3(0, -0.32, 6.65), Vector3(3.02, 0.11, 0.41))
	hull.add_box("seat", Vector3(0, -0.34, 10.35), Vector3(2.60, 0.11, 0.41))
	mesh = hull.build(_wood)
	create_trimesh_collision()

func _wood(_part: String) -> Material:
	return preload("res://white.tres")
