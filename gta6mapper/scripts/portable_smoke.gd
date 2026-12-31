extends RefCounted

static func check_first_run(app: Node) -> bool:
	var args := OS.get_cmdline_user_args()
	var screen := app.initial_language_screen as CanvasLayer
	if screen == null or app.ui != null or app.assets != null or not MapperI18n.saved_locale().is_empty():
		push_error("First-launch chooser is missing, editor started early or a language was preselected.")
		return false
	var labels := screen.find_children("*", "Label", true, false)
	var options := screen.find_children("*", "Button", true, false)
	var has_config := FileAccess.file_exists(MapperI18n.SETTINGS)
	if labels.is_empty() or labels[0].text != "Choose your language" or options.size() != 2 \
		or options[0].text != "English" or options[1].text != "Français" \
		or has_config != ("--expect-unconfirmed" in args):
		push_error("Wrong first screen, wrong language choices, or a language file was written automatically.")
		return false
	print("FIRST-RUN CHOOSER ", JSON.stringify({"headline": labels[0].text, "choices": [options[0].text, options[1].text],
		"has_config": has_config, "unchosen": true}))
	if "--expect-chooser" in args: return true
	var expected := "en" if "--first-run-en" in args else "fr"
	options[0 if expected == "en" else 1].pressed.emit()
	if app.initial_language_screen != null or MapperI18n.locale != expected or app.ui == null:
		push_error("Editor did not apply the first-launch language immediately.")
		return false
	var settings := "Settings" if expected == "en" else "Paramètres"
	var titled := false
	for option in app.shell.home.root.find_children("*", "Button", true, false):
		if option.text == settings and option.is_visible_in_tree(): titled = true
	var cfg := ConfigFile.new()
	if not titled or not app.shell.home.setup.visible or cfg.load(MapperI18n.SETTINGS) != OK or cfg.get_value("interface", "confirmed", false) != true:
		push_error("The home screen was not translated, hides the first steps, or the explicit choice was not written.")
		return false
	print("FIRST-RUN SETTINGS ", settings)
	return true

static func run(app: Node, portable_error: Error) -> bool:
	var args := OS.get_cmdline_user_args()
	var expected := "en" if "--expect-en" in args else "fr"
	var workspace := MapperPaths.root()
	var proof := workspace.path_join("smoke-result.json")
	var problem := ""
	if portable_error != OK: problem = "payload failed"
	for required in ["Kit-Props-Custom-VODKA/Vodka091.ps1", "Kit-Props-Custom-VODKA/bin/stream/MapLoader.asi", "tools/mapper-stream-8.exe"]:
		if not FileAccess.file_exists(workspace.path_join(required)): problem = "missing kit file " + required
	if "--expect-chooser" in args: problem = "first-run chooser was skipped"
	if "--expect-unset" in args and FileAccess.file_exists(MapperI18n.SETTINGS): problem = "headless startup wrote a language"
	if problem.is_empty() and MapperI18n.locale != expected: problem = "wrong locale"
	var menu := "Save" if expected == "en" else "Enregistrer"
	if problem.is_empty() and app.shell.project_menu.get_popup().get_item_text(0) != menu: problem = "missing project menu"
	if problem.is_empty() and app.world.ready_manifest != ("--expect-cached" in args): problem = "unexpected initial map state"
	if problem.is_empty() and "--switch-en" in args:
		app.language_dialog()
		var dialog := app.ui.get_child(-1) as AcceptDialog
		var options := dialog.find_children("*", "OptionButton", true, false)
		if options.size() != 1: problem = "language selector missing"
		else:
			options[0].select(1)
			dialog.confirmed.emit()
			if MapperI18n.saved_locale() != "en": problem = "language not persisted"
	if problem.is_empty() and "--fixture" in args:
		var path := MapperPaths.cache().path_join("world")
		var allowed := DirAccess.make_dir_recursive_absolute(path)
		var root := Node3D.new()
		var node := MeshInstance3D.new()
		var box := BoxMesh.new()
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		node.mesh = mesh
		root.add_child(node)
		node.owner = root
		var scene := PackedScene.new()
		var packed := scene.pack(root)
		root.free()
		var source := path.path_join("test.scn")
		var saved := ResourceSaver.save(scene, source) if packed == OK and allowed == OK else FAILED
		if saved != OK: problem = "cannot write fixture"
		else:
			var point: Array = app.v2g(app.cam.position)
			var py := "import sys, pathlib; sys.path.insert(0,sys.argv[1]); import mapper_assets; mapper_assets.bake_native(sys.argv[2],pathlib.Path(sys.argv[3]),list(map(float,sys.argv[4:])),512)"
			var output := []
			var code := OS.execute(MapperPaths.python(), ["-c", py, workspace.path_join("tools"), source,
				path.path_join("native"), str(point[0]), str(point[1]), str(point[2])], output, true)
			if code != 0: problem = "sector build failed: " + str(output)
			else:
				app.world._ready()
				app.world.refresh()
				var deadline := Time.get_ticks_msec() + 10000
				while app.world.loaded.is_empty() and Time.get_ticks_msec() < deadline:
					await app.get_tree().process_frame
				if app.world.loaded.is_empty(): problem = "fixture world did not load"
	if problem.is_empty() and "--fixture" in args:
		var target := workspace.path_join("test-exports")
		var made := DirAccess.make_dir_recursive_absolute(target)
		app.doc.add(app.cat.by_name["prop_barrier_windsock_01a"], [10.0, 20.0, 30.0])
		var data := MapperRuntimeExport.build(app.doc, app.cat.by_name)
		var result := preload("res://scripts/folder_export.gd").run(workspace, "", target, "Portable smoke", PackedStringArray(), data)
		if made != OK or not str(result.get("error", "")).is_empty(): problem = "folder export: " + str(result.get("error"))
		else:
			var package := str(result.path).path_join("mapping.rmp")
			var manifest = JSON.parse_string(FileAccess.get_file_as_string(str(result.path).path_join("manifest.json")))
			if not FileAccess.get_file_as_string(package).begins_with("MAPLOADER_WORLD 1\n") or not manifest is Dictionary:
				problem = "export format changed"
			elif manifest.files.size() != 1 or manifest.files[0].sha256 != FileAccess.get_sha256(package):
				problem = "export manifest mismatch"
	var engine_output := []
	var python_exit := OS.execute(MapperPaths.python(), ["--version"], engine_output, true)
	if problem.is_empty() and (python_exit != 0 or not MapperPaths.python().begins_with(workspace)): problem = "bundled Python not usable"
	for tool in ["tools/openrage/openrage-v0.8.0-windows-x86_64/openrage.exe", "tools/vicerpf/vicerpf-v0.3.0-windows-x64/vicerpf.exe"]:
		if not problem.is_empty(): break
		var tool_output := []
		if OS.execute(workspace.path_join(tool), ["--version"], tool_output, true) != 0:
			problem = "bundled tool did not start: " + tool + " " + str(tool_output)
	var report := {"ok": problem.is_empty(), "error": problem, "locale": MapperI18n.locale,
		"menu": menu, "fixture": "--fixture" in args, "python": str(engine_output)}
	print("PORTABLE SMOKE ", JSON.stringify(report))
	MapperDocument.write_atomic(proof, JSON.stringify(report))
	return report.ok
