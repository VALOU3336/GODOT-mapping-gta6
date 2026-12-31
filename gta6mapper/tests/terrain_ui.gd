extends SceneTree

# The terrain workspace, used with real mouse and key events.
var failures := 0
var editor

func _initialize():
	run.call_deferred()

func check(ok: bool, message: String):
	print("PASS " if ok else "FAIL ", message)
	if not ok: failures += 1

func settle():
	for i in 3: await process_frame
	while editor.terrain_tools.jobs.size() > 0: await process_frame
	await physics_frame
	await physics_frame

func mouse(at: Vector2, pressed: bool, button := MOUSE_BUTTON_LEFT, ctrl := false):
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed and button == MOUSE_BUTTON_LEFT else 0
	ev.pressed = pressed
	ev.ctrl_pressed = ctrl
	ev.position = at
	ev.global_position = at
	root.push_input(ev, true)

func click(control: Control):
	mouse(control.get_global_rect().get_center(), true)
	await process_frame
	mouse(control.get_global_rect().get_center(), false)
	await settle()

func stroke(from: Vector2, to: Vector2):
	mouse(from, true)
	for i in 6:
		var ev := InputEventMouseMotion.new()
		ev.position = from.lerp(to, (i + 1) / 6.0)
		ev.global_position = ev.position
		ev.relative = (to - from) / 6.0
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(ev, true)
		await process_frame
	mouse(to, false)
	await settle()

func press(key: Key, ctrl := false):
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = key
		ev.physical_keycode = key
		ev.ctrl_pressed = ctrl
		ev.pressed = down
		root.push_input(ev, true)
	await settle()

func inside(control: Control) -> bool:
	return Rect2(Vector2.ZERO, editor.ui.size).grow(0.5).encloses(control.get_global_rect())

func run():
	root.size = Vector2i(1480, 900)
	editor = load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.world.ready_manifest = false # A flat test ground, even when the real map is prepared.
	editor.assets.stopping = true
	await settle()
	var shell: MapperShell = editor.shell
	var tools: MapperTerrainTools = editor.terrain_tools
	shell.home.start_empty()
	await settle()
	await click(shell.space_buttons.terrain)
	check(shell.space == "terrain" and editor.world_tools.mode == 3, "The terrain button opens its workspace")
	check(shell.terrain_bar.is_visible_in_tree() and shell.brush.visible and not shell.build_bar.visible and not shell.city_bar.visible and not shell.drawer.visible, "Only terrain tools are shown")
	for control in [shell.dock, shell.brush, shell.hint_card]: check(inside(control), "Fits the window")
	check(not shell.dock.get_global_rect().intersects(shell.brush.get_global_rect()) and not shell.hint_card.get_global_rect().intersects(shell.brush.get_global_rect()), "The strip, the dock and the hints do not overlap")
	check(tools.ground_buttons.all(func(b): return b.icon != null and b.icon.get_width() == 24), "Grounds show their picture")

	editor.cam.position = Vector3(2, 14, 6)
	editor.cam.look_at(Vector3(2, editor.plane_height, -2))
	await settle()
	var centre: Vector2 = editor.canvas.size * 0.5
	tools.radius.value = 1.5
	var move := InputEventMouseMotion.new()
	move.position = centre
	move.global_position = centre
	root.push_input(move, true)
	mouse(centre, true, MOUSE_BUTTON_WHEEL_UP, true)
	mouse(centre, false, MOUSE_BUTTON_WHEEL_UP, true)
	await settle()
	check(is_equal_approx(tools.radius.value, 1.75), "Ctrl + wheel changes the brush, not the camera")
	tools.radius.value = 1.5
	await stroke(centre, centre + Vector2(2, 0))
	check(tools.tiles.size() == 1 and editor.doc.dirty and not tools.drawing, "A stroke raises the ground")
	var hit = editor.world.pick_surface(Vector3(2, 10, -2), Vector3.DOWN)
	check(hit != null and hit.y > editor.plane_height + 0.25, "The raised surface can be picked")
	check(tools.usage.text.begins_with("1 /") and not tools.usage.disabled, "The used area is shown")
	tools.show_collision(true)
	check(tools.tiles.values()[0].get_child_count() == 3, "Collisions can be inspected")
	tools.show_collision(false)
	check(tools.tiles.values()[0].get_child_count() == 2, "and hidden")

	await press(KEY_3)
	check(tools.tool == MapperTerrain.Tool.FLATTEN and tools.level_box.is_visible_in_tree() and not tools.ground_box.visible, "Number keys choose a tool and its settings")
	await click(tools.level_pick)
	check(tools.picking, "The pipette waits for a point")
	mouse(centre, true)
	mouse(centre, false)
	await settle()
	check(not tools.picking and tools.level.value > editor.plane_height + 0.2, "A click takes the height")
	await click(tools.ground_buttons[1])
	check(tools.tool == MapperTerrain.Tool.PAINT and tools.channel == 1 and tools.ground_box.is_visible_in_tree(), "A ground starts painting")
	await stroke(centre, centre + Vector2(2, 0))
	check(editor.doc.terrain.points.values().any(func(p): return p[3] > 0.2), "The chosen ground is painted")
	tools.start_sample()
	check(not tools.sampling, "Sampling needs the detailed city")
	tools.assign_layer("0".repeat(64) + "/0")
	check(tools.missing and tools.ground_buttons[1].text == MapperI18n.text("Sol absent"), "A missing texture is named")
	editor.undo()
	check(not tools.missing, "and its undo restores the ground")

	await click(tools.compare_button)
	check(editor.world_tools.original and not tools.tiles.values()[0].is_visible_in_tree(), "The original map hides the terrain")
	var before: String = editor.doc.project_json()
	await stroke(centre, centre + Vector2(2, 0))
	check(editor.doc.project_json() == before, "and cannot be sculpted")
	await click(tools.compare_button)
	editor.canvas.grab_focus()
	await press(KEY_Z, true)
	check(editor.doc.terrain.points.values().all(func(p): return p[3] == 0.0) and tools.tiles.size() == 1, "Ctrl+Z removes the paint")
	await press(KEY_Z, true)
	check(tools.tiles.is_empty() and tools.usage.disabled, "then the relief")
	await press(KEY_Y, true)
	check(tools.tiles.size() == 1, "Ctrl+Y brings it back")

	shell.export_screen.open()
	await settle()
	check(shell.export_screen.lines.get_child_count() == 1 and shell.export_screen.warning.visible, "Export lists the terrain and its limits")
	shell.export_screen.close()
	await settle()
	check(shell.space == "terrain", "Closing it returns to the terrain")
	var path := OS.get_environment("TEMP").path_join("terrain-ui.json")
	MapperDocument.write_atomic(path, editor.doc.project_json())
	var summary := MapperHome.read(path)
	check(summary.relief == 1 and summary.points.size() == 1, "The home screen recognises a terrain project")
	DirAccess.remove_absolute(path)

	await press(KEY_ESCAPE)
	check(shell.space == "build" and editor.world_tools.mode == 0 and not shell.brush.visible and not tools.cursor.visible, "Escape returns to building")
	check(tools.tiles.size() == 1, "The terrain stays on the map")
	editor.canvas.grab_focus()
	await press(KEY_T)
	check(shell.space == "terrain", "T opens the terrain")
	await click(shell.space_buttons.city)
	check(shell.space == "city" and editor.world_tools.mode != 3 and not shell.brush.visible, "The city workspace replaces it")
	shell.go("terrain")
	tools.clear_all()
	check(tools.tiles.is_empty(), "All the terrain can be removed")
	editor.undo()
	check(tools.tiles.size() == 1, "and restored")
	editor.ui.get_window().size = Vector2i(1100, 760)
	await settle()
	for index in [0, 2, 4]:
		tools.choose_tool(index)
		await settle()
		check(inside(shell.dock) and inside(shell.brush), "Fits the smallest window")
	editor.new_project()
	check(tools.tiles.is_empty(), "A new project has no terrain")
	await editor.shutdown()
	editor.queue_free()
	await process_frame
	quit(1 if failures else 0)
