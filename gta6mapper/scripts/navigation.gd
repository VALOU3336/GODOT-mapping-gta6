class_name MapperNavigation
extends Camera3D

var held_keys: Dictionary = {}
var yaw := 0.0
var pitch := -0.5
var speed := 60.0
var wheel_sensitivity := 1.0
var looking := false
var panning := false
var orbiting := false
var enabled := false
var target := Vector3.ZERO
var orbit_distance := 40.0

func _ready() -> void:
	near = 0.1
	far = 40000.0
	current = true
	jump(Vector3(-1110, 100, 1850), Vector3(-1125, 4, 1730))

func jump(pos: Vector3, focus: Vector3) -> void:
	position = pos
	target = focus
	look_at(focus)
	yaw = rotation.y
	pitch = rotation.x
	orbit_distance = maxf(position.distance_to(target), 1.0)

func focus_point(point: Vector3, distance := 15.0) -> void:
	target = point
	orbit_distance = maxf(distance, 1.0)
	position = target + global_basis.z * orbit_distance

func rotate_by(delta: Vector2) -> void:
	yaw -= delta.x * 0.004
	pitch = clampf(pitch - delta.y * 0.004, -1.56, 1.56)
	rotation = Vector3(pitch, yaw, 0.0)
	if orbiting: position = target + global_basis.z * orbit_distance

func pan_by(delta: Vector2) -> void:
	var scale = maxf(orbit_distance, 2.0) * 0.0015
	var motion = (-global_basis.x * delta.x + global_basis.y * delta.y) * scale
	position += motion
	target += motion

func wheel(ticks: float, shift: bool, precise: bool, surface = null) -> void:
	var modifier := 0.2 if precise else (2.0 if shift else 1.0)
	var amount := ticks * wheel_sensitivity * modifier
	if looking:
		speed = clampf(speed * pow(1.10, amount), 0.5, 4000.0)
		return

	var forward := -global_basis.z
	var projected := (target - position).dot(forward)
	var focus_distance := minf(projected, 100.0) if projected > 0.0 else 25.0
	if surface is Vector3:
		focus_distance = position.distance_to(surface)
	var step := minf(12.0 * absf(amount), focus_distance * (1.0 - exp(-0.035 * absf(amount))))
	if ticks > 0.0 and surface is Vector3:
		step = minf(step, maxf(focus_distance - 0.25, 0.0))
	position += forward * signf(ticks) * step
	if surface is Vector3 and not orbiting:
		target = surface
	orbit_distance = maxf(position.distance_to(target), 0.2)

func stop() -> void:
	held_keys.clear()
	looking = false
	panning = false
	orbiting = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _process(dt: float) -> void:
	if not enabled and not looking: return
	var v = Vector3.ZERO
	if key_down(KEY_W) or key_down(KEY_Z): v.z -= 1
	if key_down(KEY_S): v.z += 1
	if key_down(KEY_A) or key_down(KEY_Q): v.x -= 1
	if key_down(KEY_D): v.x += 1
	if key_down(KEY_E): v.y += 1
	if key_down(KEY_C): v.y -= 1
	if v.length_squared() > 0:
		var amount = speed * dt * (4.0 if key_down(KEY_SHIFT) else 1.0)
		var motion = (global_basis * v.normalized()) * amount
		position += motion
		target += motion


func handle_key(event: InputEventKey) -> void:
	if event.pressed: held_keys[event.keycode] = true
	else: held_keys.erase(event.keycode)

func key_down(key: int) -> bool:
	return held_keys.has(key) or Input.is_key_pressed(key)
