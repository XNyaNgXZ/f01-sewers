@tool
extends Node3D
## Каменный портал и запертая решётка в дальнем торце временной верфи F01.

const GratePanel := preload("res://scripts/level/grate_panel.gd")
const MASONRY := preload("res://white.tres")
const HALF_WIDTH := 4.15
const SPRING := 1.55
const RISE := 2.85
const RIM := 0.43
const BED := -4.72
const JAMB_BASE := -1.6
const BLOCKS := 15

func _ready() -> void:
	var arch := PackedVector2Array()
	for i in BLOCKS + 1:
		var angle := PI * i / BLOCKS
		arch.append(Vector2(-HALF_WIDTH * cos(angle), SPRING + RISE * sin(angle)))
	var wall := PackedVector2Array([Vector2(-6, BED), Vector2(-HALF_WIDTH, BED)])
	wall.append_array(arch)
	wall.append_array(PackedVector2Array([Vector2(HALF_WIDTH, BED), Vector2(6, BED),
			Vector2(6, 5.7), Vector2(-6, 5.7)]))
	# Полотно стены примыкает к торцам кладки на границе русла.
	_block(wall, 0.82, 0.82, MASONRY, true)

	for i in BLOCKS:
		var a := arch[i]
		var b := arch[i + 1]
		var outer_a := a + (a - Vector2.UP * SPRING).normalized() * RIM
		var outer_b := b + (b - Vector2.UP * SPRING).normalized() * RIM
		var corners := PackedVector2Array([a.lerp(b, 0.015), b.lerp(a, 0.015),
				outer_b.lerp(outer_a, 0.015), outer_a.lerp(outer_b, 0.015)])
		_block(corners, 0.01, 0.20 if i == 7 else 0.13, MASONRY)
	for side: float in [-1, 1]:
		for row in 6:
			var y := lerpf(JAMB_BASE, SPRING, row / 6.0) + 0.012
			var top := lerpf(JAMB_BASE, SPRING, (row + 1) / 6.0) - 0.012
			var x := side * HALF_WIDTH
			var edge := x + side * (RIM + (0.08 if row == 5 else 0.0))
			_block([Vector2(x, y), Vector2(edge, y), Vector2(edge, top), Vector2(x, top)],
					0.01, 0.14, MASONRY)
	var grille := GratePanel.new(Vector2(0.58, 0.74), Vector2(0.29, 0.17))
	var opening := PackedVector2Array([Vector2(-HALF_WIDTH, BED)])
	opening.append_array(arch)
	opening.append(Vector2(HALF_WIDTH, BED))
	grille.contours.append(opening)
	var bars := MeshInstance3D.new()
	bars.name = "IronGrille"
	bars.position.z = 0.30
	bars.mesh = grille.build_mesh()
	grille.add_fixed_body(bars)
	add_child(bars)


func _block(points: PackedVector2Array, back: float, depth: float, stone: Material, solid := false) -> void:
	var block := CSGPolygon3D.new()
	block.polygon = points
	block.position.z = back
	block.depth = depth
	block.material = stone
	block.use_collision = solid
	add_child(block)
