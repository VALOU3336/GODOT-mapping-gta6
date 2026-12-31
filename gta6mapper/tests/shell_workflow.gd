extends SceneTree

# The path of a user: home, build, edit the city, export. Uses real mouse and key events.
var failed := 0
var app

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition: failed += 1

func mouse(at: Vector2, pressed: bool, button := MOUSE_BUTTON_LEFT) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	ev.pressed = pressed
	ev.position = at
	ev.global_position = at
	root.push_input(ev, true)

func move(from: Vector2, to: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = to
	ev.global_position = to
	ev.relative = to - from
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(ev, true)

func click(control: Control) -> void:
	var at := control.get_global_rect().get_center()
	mouse(at, true)
	await process_frame
	mouse(at, false)
	await settle()

func press(key: Key, ctrl := false) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = key
		ev.physical_keycode = key
		ev.ctrl_pressed = ctrl
		ev.pressed = down
		root.push_input(ev, true)
	await settle()

func settle() -> void:
	for i in 4: await process_frame

func inside(control: Control) -> bool:
	return Rect2(Vector2.ZERO, app.ui.size).grow(0.5).encloses(control.get_global_rect())

func run() -> void:
	root.size = Vector2i(1480, 900)
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.world.active = false
	app.assets.stopping = true
	await settle()
	var shell: MapperShell = app.shell

	var seen := {}
	var repeated := 0
	for i in MapperFamilies.LIST.size():
		for group in MapperFamilies.groups(i, app.cat.groups):
			if seen.has(group): repeated += 1
			seen[group] = true
	check(seen.size() == app.cat.groups.size() and repeated == 0, "Every catalogue group belongs to exactly one family")

	shell.home.open()
	await settle()
	check(app.modal_open and shell.home.root.is_visible_in_tree(), "The home screen covers the editor")
	await press(KEY_DELETE)
	shell.home.start_empty()
	await settle()
	check(not app.modal_open and shell.space == "build" and shell.drawer.visible, "A new project opens the catalogue")
	await click(shell.family_buttons[0])
	check(not shell.drawer.visible or shell.family == 0, "A family button opens or closes its drawer")
	if not shell.drawer.visible: await click(shell.family_buttons[0])
	check(app.results.size() > 0 and app.results.all(func(m): return m.type == "vehicle"), "The vehicle family lists vehicles only")
	await click(shell.family_buttons[4])
	check(shell.family == 4 and app.results.all(func(m): return m.type == "object"), "Another family replaces the list")
	for control in [shell.dock, shell.drawer, shell.bubble, shell.scene_toggle, shell.activity]:
		if control.is_visible_in_tree(): check(inside(control), "%s stays inside the window" % control.name)
	check(not shell.dock.get_global_rect().intersects(shell.drawer.get_global_rect()), "The drawer sits above the dock")

	app.search.text = "windsock"
	app.refresh_catalogue()
	check(app.results.size() > 0 and app.results.all(func(m): return "windsock" in m.name), "A typed name searches outside the family")
	await settle()
	var tile: Vector2 = app.catalogue.global_position + app.catalogue.get_item_rect(0).get_center()
	var goal := Vector2(740, 330)
	move(tile, tile)
	mouse(tile, true)
	await process_frame
	for step in 8:
		move(tile.lerp(goal, step / 8.0), tile.lerp(goal, (step + 1) / 8.0))
		await process_frame
	check(app.placing and app.ghost.visible and not shell.drawer.visible, "Dragging a thumbnail clears the view and shows the model")
	mouse(goal, false)
	await settle()
	check(app.doc.objects.size() == 1 and "windsock" in app.doc.objects[0].model and not app.placing, "Dropping it on the map places one object")
	check(app.doc.selection.size() == 1 and shell.bubble.visible, "The new object shows its actions")
	shell.show_drawer(false)
	await settle()
	var id: String = app.doc.objects[0].id
	await click(app.duplicate_prop_button)
	check(app.doc.objects.size() == 2, "The bubble duplicates")
	app.canvas.grab_focus()
	await press(KEY_Z, true)
	check(app.doc.objects.size() == 1, "Ctrl+Z undoes the copy")
	app.doc.selection = [id]
	app.refresh_objects()
	await settle()
	var was_open: bool = shell.settings_open
	if was_open: shell.show_settings(false)
	await settle()
	await click(shell.settings_button)
	check(shell.card.visible and inside(shell.card) and app.fields[0].is_visible_in_tree(), "Settings appear on request")
	shell.show_settings(was_open)

	shell.show_scene(true)
	await settle()
	var line: TreeItem = app.scene_rows[id]
	app.scene_button(line, 0, 1, 1)
	await settle()
	check(app.doc.objects[0].locked, "The object list locks an object")
	app.undo()
	check(not app.doc.objects[0].locked, "Undo unlocks it")
	shell.show_scene(false)

	await press(KEY_K, true)
	check(shell.palette.visible() and app.modal_open, "Ctrl+K opens the search")
	shell.palette.field.text = "dessus"
	shell.palette.refresh()
	check(shell.palette.choices.size() >= 1, "Actions are found by one of their words")
	shell.palette.field.text = "comet7"
	shell.palette.refresh()
	await press(KEY_ENTER)
	check(not shell.palette.visible() and app.chosen == "comet7" and app.placing, "Enter picks up the model found")
	await press(KEY_ESCAPE)
	check(not app.placing, "Escape puts it down")
	check(shell.commands().all(func(c): return c[3] is Callable and c[3].is_valid() and MapperIcons.SHAPES.has(c[1])), "Every command can run and has its icon")

	await click(shell.space_buttons.city)
	check(shell.space == "city" and shell.city_bar.visible and not shell.build_bar.visible, "The city workspace has its own tools")
	check(inside(shell.dock), "Its dock fits")
	await click(shell.space_buttons.export)
	check(shell.export_screen.visible() and shell.export_screen.lines.get_child_count() == 1, "Export lists what leaves the project")
	await press(KEY_ESCAPE)
	check(not shell.export_screen.visible() and not app.modal_open and shell.space == "city", "Escape returns to the same workspace")
	await click(shell.space_buttons.build)
	check(shell.space == "build", "Back to building")
	await press(KEY_TAB)
	check(not shell.hud.visible, "Tab hides the interface")
	await press(KEY_TAB)
	check(shell.hud.visible, "Tab brings it back")

	app.ui.get_window().size = Vector2i(1100, 760)
	await settle()
	shell.show_drawer(true)
	shell.show_scene(true)
	await settle()
	for control in [shell.dock, shell.drawer, shell.scene_card, shell.search_button]: check(inside(control), "Fits the smallest window")
	check(not shell.project_menu.get_global_rect().grow(8).intersects(shell.space_buttons.build.get_global_rect()), "The project menu leaves room for the workspaces")
	check(not shell.scene_card.get_global_rect().intersects(shell.drawer.get_global_rect()), "The object list stops above the drawer")
	shell.show_drawer(false)

	var many := Time.get_ticks_msec()
	for i in 4000: app.doc.add(app.cat.by_name["prop_am_25cent_01a"], [i, 0, 0])
	many = Time.get_ticks_msec()
	app.refresh_scene_list()
	var first := Time.get_ticks_msec() - many
	many = Time.get_ticks_msec()
	app.refresh_scene_list()
	print("LIST 4000 objects: %d ms, unchanged %d ms" % [first, Time.get_ticks_msec() - many])
	check(Time.get_ticks_msec() - many < 60, "An unchanged list is not rebuilt")
	await app.shutdown()
	quit(0 if failed == 0 else 1)
