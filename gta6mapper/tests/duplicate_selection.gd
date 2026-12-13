extends SceneTree

var failed := 0

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition: failed += 1

func run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.world.active = false
	app.assets.stopping = true
	app.snap_size.value = 2.0
	var offset: float = app.snap_size.value
	var name := "prop_barrier_windsock_01a"
	var placed: Dictionary = app.doc.add(app.cat.by_name[name], [10.0, 20.0, 30.0])
	placed.rot = 35.0
	placed.locked = true
	app.doc.selection = [placed.id]
	app.refresh_objects()
	app.duplicate_prop_button.pressed.emit()
	var copied: Dictionary = app.doc.get_object(app.doc.selection[0])
	check(app.doc.objects.size() == 2 and copied.id != placed.id
		and app.g2v(copied.pos).is_equal_approx(Vector3(10.0 + offset, 30.0, -20.0))
		and copied.rot == 35.0 and placed.locked and not copied.locked, "Inspector duplicates a placed prop independently")
	app.undo()
	check(app.doc.objects.size() == 1, "Undo removes the duplicate")

	var live := MapperLiveWorld.new()
	live.enabled = false
	app.world_root.add_child(live)
	live.set_process(false)
	live.enabled = true
	app.live_world = live
	var pose := Transform3D(Basis(Vector3.UP, PI / 3), Vector3(40, 4, -50))
	var id := MapperWorldEdit.identity("01234567", pose)
	var stock := MapperWorldEdit.make_record("01234567", name + ".#dr", pose)
	app.world_tools.set_mode(1)
	app.world_tools.selected = {id: stock}
	app.world_tools.refresh()
	var shortcut := InputEventKey.new()
	shortcut.keycode = KEY_D
	shortcut.ctrl_pressed = true
	shortcut.pressed = true
	app._input(shortcut)
	var stock_copy: Dictionary = app.doc.get_object(app.doc.selection[0])
	check(app.world_tools.mode == 0 and app.doc.world_edits.is_empty() and stock_copy.model == name
		and app.g2v(stock_copy.pos).is_equal_approx(Vector3(40.0 + offset, 4.0, -50.0))
		and is_equal_approx(stock_copy.rot, 60.0),
		"Ctrl+D duplicates a world prop and selects the new placement")
	app.undo()
	app.redo()
	var exported := MapperRuntimeExport.build(app.doc, app.cat.by_name)
	check(exported.count == 2 and exported.masks == 0, "Undo, redo and export keep the original untouched")

	var tilted := Basis(Vector3.RIGHT, 0.25).scaled(Vector3(1.3, 1, 1))
	pose.basis *= tilted
	id = MapperWorldEdit.identity("01234567", pose)
	app.world_tools.set_mode(1)
	app.world_tools.selected = {id: MapperWorldEdit.make_record("01234567", name + ".#ft", pose)}
	app.world_tools.refresh()
	app.world_tools.controls.duplicate.pressed.emit()
	var angled: Dictionary = app.doc.get_object(app.doc.selection[0])
	var restored := MapperDocument.new()
	check(restored.load_text(app.doc.project_json(), app.cat.by_name)
		and MapperDocument.object_basis(restored.get_object(angled.id)).is_equal_approx(pose.basis),
		"World inspector preserves scale and tilt when the project is reopened")
	exported = MapperRuntimeExport.build(restored, app.cat.by_name)
	check(exported.count == 2 and exported.skipped.size() == 1, "Export reports the unsupported scale or tilt")
	await app.shutdown()
	quit(0 if failed == 0 else 1)
