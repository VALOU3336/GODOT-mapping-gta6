extends SceneTree

var failed := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, description: String) -> void:
	print(("PASS " if ok else "FAIL ") + description)
	if not ok: failed += 1

func mouse(position: Vector2, pressed: bool) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.position = position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	return event

func rotate_key(app: Node) -> void:
	var r := InputEventKey.new()
	r.pressed = true
	r.keycode = KEY_R
	app._input(r)

func run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	app.snap_check.button_pressed = false
	app.cam.jump(Vector3(0, 7, 11), Vector3(0, 0, 0))
	app.set_mode("rotate")
	app.chosen = "prop_barrier_windsock_01a"
	app.start_place()
	app.canvas_input(mouse(app.canvas.size * 0.5, true))
	check(app.doc.selection.size() == 1 and app.gizmo.mode == "move", "new prop has movement handles")
	var id: String = app.doc.selection[0]
	var controls: MapperGizmo = app.gizmo
	for axis in 3:
		var start: Vector3 = controls.point
		# Nearly straight down the requested axis is the hardest view to drag from.
		var direction: Vector3 = MapperGizmo.AXES[axis]
		app.cam.jump(start + direction * 11.0 + Vector3(0.1, 0.2, 0.1), start)
		check(controls.update_handles(), "axis handles projected")
		var handle := controls.endpoints[axis]
		check(controls.hit_test(handle) == axis, "axis %d wins at its own arrow" % axis)
		var motion := InputEventMouseMotion.new()
		var target := handle + (handle - controls.centre).normalized() * 40.0
		motion.position = app.canvas.get_global_transform_with_canvas() * target
		app.canvas_input(mouse(handle, true))
		check(not controls.drag_fine, "arrow keeps the normal drag")
		app._input(motion)
		var displacement: Vector3 = app.nodes[id].position - start
		check(displacement.dot(direction) > 0.1 and displacement.cross(direction).length() < 0.0001,
			"axis %d moves only on its world axis" % axis)
		check(controls.point.distance_to(app.nodes[id].position) < 0.0001, "handles follow the prop during drag")
		app._input(mouse(target, false))
		check(controls.drag_axis == -1, "world drag ends on mouse release")
	app.snap_check.button_pressed = true
	app.snap_size.value = 5.0
	for axis in 3:
		var start: Vector3 = controls.point
		var direction: Vector3 = MapperGizmo.AXES[axis]
		app.cam.jump(start + direction * 11.0 + Vector3(0.1, 0.2, 0.1), start)
		check(controls.update_handles(), "square handles projected")
		var handle := controls.square_rect(axis).get_center()
		check(controls.hit_test(handle) == axis, "square %d selects its own axis" % axis)
		var screen_direction := (controls.endpoints[axis] - controls.centre).normalized()
		var normal_scale := controls.drag_scales[axis]
		app.canvas_input(mouse(handle, true))
		check(controls.drag_fine and is_equal_approx(controls.drag_scale, normal_scale * MapperGizmo.FINE_SENSITIVITY),
			"square starts a fine drag")
		var target := handle + screen_direction * 24.0 + screen_direction.orthogonal() * 7.0
		var motion := InputEventMouseMotion.new()
		motion.position = app.canvas.get_global_transform_with_canvas() * target
		app._input(motion)
		var displacement: Vector3 = app.nodes[id].position - start
		check(absf(displacement.dot(direction) - 24.0 * normal_scale * MapperGizmo.FINE_SENSITIVITY) < 0.001
			and displacement.cross(direction).length() < 0.001,
			"square %d moves only on its axis below the grid step" % axis)
		app._input(mouse(target, false))
		check(controls.drag_axis == -1 and not controls.drag_fine, "square drag ends on mouse release")
		app.undo()
		check(app.nodes[id].position.distance_to(start) < 0.001, "undo restores the prop after a square drag")
	app.snap_check.button_pressed = false
	rotate_key(app)
	check(controls.mode == "rotate" and app.mode_rotate.button_pressed, "R shows the rotation ring")
	controls.update_handles()
	var ring_centre := controls.centre
	var angle_before := float(app.doc.get_object(id).rot)
	app.canvas_input(mouse(ring_centre + Vector2(MapperGizmo.RING_PIXELS, 0), true))
	var turn := InputEventMouseMotion.new()
	turn.position = app.canvas.get_global_transform_with_canvas() * (ring_centre + Vector2(0, MapperGizmo.RING_PIXELS))
	app._input(turn)
	check(is_equal_approx(fposmod(angle_before - float(app.doc.get_object(id).rot), 360.0), 90.0),
		"dragging the ring rotates the prop")
	app._input(mouse(turn.position, false))
	rotate_key(app)
	check(controls.mode == "move" and app.mode_move.button_pressed, "R again restores all three axes")
	app.search.grab_focus()
	rotate_key(app)
	check(controls.mode == "move", "typing in the catalogue leaves the gizmo mode alone")
	await app.shutdown()
	quit(0 if failed == 0 else 1)
