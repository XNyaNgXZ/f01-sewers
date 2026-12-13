extends CharacterBody3D
## Обзор привязан к камере, направление ходьбы к горизонтальному повороту тела.

const WALK_SPEED := 4.3
const MOUSE_SENSITIVITY := 0.0022
@export var show_contours := true
var spawn := Transform3D.IDENTITY
@onready var camera: Camera3D = $Camera


func _ready() -> void:
	_bind(&"walk_left", KEY_A, JOY_AXIS_LEFT_X, -1)
	_bind(&"walk_right", KEY_D, JOY_AXIS_LEFT_X, 1)
	_bind(&"walk_forward", KEY_W, JOY_AXIS_LEFT_Y, -1)
	_bind(&"walk_back", KEY_S, JOY_AXIS_LEFT_Y, 1)
	_bind(&"look_left", KEY_LEFT, JOY_AXIS_RIGHT_X, -1)
	_bind(&"look_right", KEY_RIGHT, JOY_AXIS_RIGHT_X, 1)
	_bind(&"look_up", KEY_UP, JOY_AXIS_RIGHT_Y, -1)
	_bind(&"look_down", KEY_DOWN, JOY_AXIS_RIGHT_Y, 1)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	$Camera/Contours.visible = show_contours


func _bind(action: StringName, key: Key, axis: JoyAxis, direction: float) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.18)
	var button := InputEventKey.new()
	button.physical_keycode = key
	InputMap.action_add_event(action, button)
	var stick := InputEventJoypadMotion.new()
	stick.axis = axis
	stick.axis_value = direction
	InputMap.action_add_event(action, stick)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		get_tree().quit()
	elif event is InputEventJoypadButton and event.button_index == JOY_BUTTON_START and event.pressed:
		get_tree().quit()
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_look(event.screen_relative * MOUSE_SENSITIVITY)
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _look(turn: Vector2) -> void:
	rotate_y(-turn.x)
	camera.rotation.x = clampf(camera.rotation.x - turn.y, deg_to_rad(-88), deg_to_rad(88))


func _physics_process(delta: float) -> void:
	var turn := Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down")
	_look(turn * 2.1 * delta)
	var walk := Input.get_vector(&"walk_left", &"walk_right", &"walk_forward", &"walk_back")
	var direction := basis * Vector3(walk.x, 0.0, walk.y)
	velocity.x = direction.x * WALK_SPEED
	velocity.z = direction.z * WALK_SPEED
	velocity.y = 0.0 if is_on_floor() else velocity.y - 17.0 * delta
	move_and_slide()
	if position.y < -25.0:
		transform = spawn
		velocity = Vector3.ZERO
		camera.rotation.x = 0.0
