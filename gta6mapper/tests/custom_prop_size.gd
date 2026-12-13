extends SceneTree

var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition: failures += 1

func run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.world.active = false
	var model := MapperCustomProps.SAMPLE
	var placed: Dictionary = app.doc.add(app.cat.by_name[model], [-1127.40, -1730.56, 3.129])
	app.doc.selection = [placed.id]
	app.refresh_objects()
	var deadline := Time.get_ticks_msec() + 60000
	while not app.assets.bounds.has(model) and Time.get_ticks_msec() < deadline: await process_frame
	var id := str(placed.id)
	check(app.size_panel.visible and app.size_input.value == 100 and app.size_trial.visible, "The Kenney crate has an accessible size control")
	app.size_input.value = 200
	var box: AABB = app.object_bounds(placed)
	var holder: Node3D = app.nodes[id]
	check(holder.basis.get_scale().is_equal_approx(Vector3.ONE * 2.0) and (box.size * 2.0).is_equal_approx(Vector3.ONE * 0.5), "200% doubles the mesh and the editor selection box")
	check(app.size_dimensions.text.contains("0.50 × 0.50 × 0.50"), "The inspector displays the dimensions in metres")
	var text: String = app.doc.project_json()
	var opened := MapperDocument.new()
	check(opened.load_text(text, app.cat.by_name) and MapperDocument.size_factor(opened.get_object(id)) == 2.0, "Reopening the project preserves custom sizes")
	check(not opened.load_text(text.replace('"size_factor": 2', '"size_factor": -2'), app.cat.by_name), "Invalid saved scales are refused")
	app.undo()
	check(app.size_input.value == 100, "Undo restores the original size")
	app.redo()
	check(app.size_input.value == 200, "Redo restores the enlarged size")
	app.size_reset.pressed.emit()
	check(app.size_input.value == 100, "Reset returns to 100%")
	app.undo()
	var export := MapperRuntimeExport.build(app.doc, app.cat.by_name)
	check(export.count == 0 and export.skipped.size() == 1, "A custom prop is never exported as an unscaled stock replacement")
	if "--capture" in OS.get_cmdline_user_args():
		app.select_catalogue_model(model)
		app.cam.jump(app.g2v([-1126.20, -1731.75, 4.04]), app.g2v([-1127.4, -1730.56, 3.39]))
		for i in 12: await process_frame
		await RenderingServer.frame_post_draw
		var path := MapperPaths.root() + "/diagnostics/prop-bench/mapper-scale.png"
		check(root.get_texture().get_image().save_png(path) == OK, "Inspector capture saved")
	if "--launch-trial" in OS.get_cmdline_user_args() and failures == 0:
		app.size_trial.pressed.emit()
		while not app.prop_trial.is_empty(): await process_frame
		check(app.status_label.text.contains("VODKA lancé"), str(app.status_label.text))
	await app.shutdown()
	quit(0 if failures == 0 else 1)
