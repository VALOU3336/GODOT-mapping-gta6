extends SceneTree

var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, description: String) -> void:
	print(("PASS " if condition else "FAIL ") + description)
	if not condition: failures += 1

func scroll(direction: MouseButton, control := false, factor := 1.0, shift := false) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = direction
	event.pressed = true
	event.ctrl_pressed = control
	event.shift_pressed = shift
	event.factor = factor
	return event

func run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	var above := Vector3(-1138, 24, -223)
	var target := Vector3(-1138, 4, -224)
	app.cam.wheel_sensitivity = 1.0
	app.cam.jump(above, target)
	app.canvas_input(scroll(MOUSE_BUTTON_WHEEL_UP))
	var normal: float = above.distance_to(app.cam.position)
	check(normal > 0.1 and normal < 1.0, "One notch near the ground moves less than one metre")
	app.cam.jump(above, target)
	app.cam.speed = 4000.0
	app.canvas_input(scroll(MOUSE_BUTTON_WHEEL_UP))
	check(is_equal_approx(above.distance_to(app.cam.position), normal), "Wheel distance is independent of flight speed")
	app.cam.jump(above, target)
	app.canvas_input(scroll(MOUSE_BUTTON_WHEEL_UP, true))
	check(above.distance_to(app.cam.position) < normal * 0.25, "Ctrl-wheel takes a shorter step")
	app.cam.jump(above, target)
	app.canvas_input(scroll(MOUSE_BUTTON_WHEEL_UP, false, 0.25))
	check(above.distance_to(app.cam.position) < normal * 0.3, "High precision wheel delta is used")
	app.cam.jump(above, target)
	app.canvas_input(scroll(MOUSE_BUTTON_WHEEL_DOWN))
	check(app.cam.position.y > above.y, "Wheel down backs away")
	app.cam.jump(above, target)
	for i in 200:
		app.canvas_input(scroll(MOUSE_BUTTON_WHEEL_UP, false, 20.0, true))
	check(app.cam.position.y >= 4.24, "Fast scrolling stops before the surface")
	app.cam.looking = true
	app.cam.speed = 60.0
	var last: Vector3 = app.cam.position
	app._input(scroll(MOUSE_BUTTON_WHEEL_UP))
	check(app.cam.position == last and app.cam.speed > 60.0 and app.cam.speed < 70.0, "Wheel in flight adjusts speed without jumping")
	check(absf(app.speed_spin.value - app.cam.speed) <= 0.25, "Flight speed display follows the wheel")
	app.cam.stop()
	print("WHEEL TESTS failures=", failures)
	await app.shutdown()
	quit(0 if failures == 0 else 1)
