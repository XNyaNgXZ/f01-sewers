@tool
extends RefCounted
## У подвесов начало координат в креплении цепи, у факела в настенной пластине.

enum Kind { CHANDELIER, LANTERN, TORCH }
const MODELS: Array[ArrayMesh] = [
	preload("res://assets/models/f01_lights/chandelier.res"),
	preload("res://assets/models/f01_lights/lantern.res"),
	preload("res://assets/models/f01_lights/wall_torch.res"),
]

func make(kind: Kind, size_factor := 1.0) -> MeshInstance3D:
	var model := MeshInstance3D.new()
	model.mesh = MODELS[kind]
	model.material_override = preload("res://white.tres")
	model.scale = Vector3.ONE * size_factor
	return model
