extends SceneTree

const FolderExport = preload("res://scripts/folder_export.gd")

var failed := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failed += 1

func confirm_export(app: Node) -> void:
	for child in app.ui.get_children():
		if child is AcceptDialog and child.title in ["Exporter vers un dossier", "Exporter le mapping et ses ressources"]:
			child.hide()
			child.confirmed.emit()
			break
	check(app.facade_worker != null, "Confirmation starts the folder export")
	while app.facade_worker != null:
		await process_frame
	for child in app.ui.get_children():
		if child is AcceptDialog and child.title == "Paquet de mapping exporté":
			child.hide()
			child.queue_free()

func check_bundle(path: String, has_facades: bool) -> String:
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("manifest.json")))
	var expected := ["mapping.rmp", "mapping.rpfmod"] if has_facades else ["mapping.rmp"]
	if not manifest is Dictionary or not manifest.get("files") is Array:
		check(false, "Readable manifest at " + path)
		return ""
	check(manifest.schema == 1 and manifest.gameBuild == "xbox-series-1.0.2.1"
		and manifest.files.size() == expected.size(), "Manifest describes the expected publication")
	for file in manifest.files:
		var payload := path.path_join(str(file.name))
		var handle := FileAccess.open(payload, FileAccess.READ)
		check(str(file.name) in expected and handle != null and handle.get_length() == file.size
			and FileAccess.get_sha256(payload) == file.sha256, "Manifest matches " + str(file.name))
	check(FileAccess.get_file_as_string(path.path_join("mapping.rmp")).begins_with("MAPLOADER_WORLD 1\n"),
		"Placements use the current loader format")
	check(FileAccess.file_exists(path.path_join("placements.txt"))
		and FileAccess.file_exists(path.path_join("placements.json")), "Compatibility placements are included")
	check(FileAccess.file_exists(path.path_join("Jouer avec ce mapping.bat"))
		and FileAccess.file_exists(path.path_join("Lancer le mapping.ps1")), "Original VODKA launcher is included")
	check(FileAccess.file_exists(path.path_join("mapping.rpfmod")) == has_facades, "Facade package is included only when requested")
	if has_facades:
		var native := FileAccess.open(path.path_join("mapping.rpfmod"), FileAccess.READ)
		check(native != null and native.get_buffer(8).get_string_from_ascii() == "RPF9OVL1", "Native package contains a compact overlay")
	return str(manifest.release)

func run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.world.active = false
	app.assets.stopping = true
	var workspace := MapperPaths.root()
	var game := MapperPaths.game()
	var parent := workspace.path_join("diagnostics").path_join("folder-export-test-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	check(DirAccess.make_dir_absolute(parent) == OK, "Isolated export destination")
	var rmp := workspace.path_join("mods/CustomMap/mapping.rmp")
	var rpf := workspace.path_join("mods/MapperFacades/files/mapping.rpfmod")
	var previous := [FileAccess.get_sha256(rmp), FileAccess.get_sha256(rpf)]
	var source := game.path_join("levels.rpf")
	var stamp := FileAccess.get_modified_time(source)

	app.doc.add(app.cat.by_name["prop_barrier_windsock_01a"], [10.0, 20.0, 30.0])
	app.project_action(7)
	var picker := app.ui.get_child(-1) as FileDialog
	check(picker != null and picker.use_native_dialog and picker.file_mode == FileDialog.FILE_MODE_OPEN_DIR,
		"Project menu opens the native folder picker")
	if picker != null: picker.dir_selected.emit(parent)
	await confirm_export(app)
	var first := parent.path_join("Mapping - Export")
	var release := check_bundle(first, false)

	var data := MapperRuntimeExport.build(app.doc, app.cat.by_name)
	var second := FolderExport.run(workspace, game, parent, "", PackedStringArray(), data)
	check(second.get("path", "") == first + " (2)" and check_bundle(first + " (2)", false) == release,
		"Repeated export creates a new folder without changing the revision")
	var rejected := FolderExport.run(workspace, game, parent, "Refus", PackedStringArray(["invalid"]), data)
	check(rejected.error != "" and DirAccess.get_directories_at(parent).size() == 2,
		"Invalid facade produces no partial publication")

	if "--real-facade" in OS.get_cmdline_user_args():
		app.open_file(workspace.path_join("projects/Downtown South - portes vitrees.json"))
		app.export_game(parent)
		await confirm_export(app)
		var mixed := parent.path_join("Downtown South - portes vitrees - Export")
		check_bundle(mixed, true)
		check("prop_am_door_com_03b_l" in FileAccess.get_file_as_string(mixed.path_join("mapping.rmp")),
			"Real mixed export includes the project’s placed props")

	check(previous == [FileAccess.get_sha256(rmp), FileAccess.get_sha256(rpf)], "Active game exports remain unchanged")
	check(stamp == FileAccess.get_modified_time(source), "Original game archive remains unchanged")
	for child in DirAccess.get_directories_at(parent):
		FolderExport.discard_staging(parent.path_join(child))
	DirAccess.remove_absolute(parent)
	await app.shutdown()
	quit(0 if failed == 0 else 1)
