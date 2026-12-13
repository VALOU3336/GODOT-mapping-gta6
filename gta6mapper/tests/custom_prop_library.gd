extends SceneTree

const Props = preload("res://scripts/custom_props.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition: failures += 1

func write_bytes(path: String, data: PackedByteArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(data)
	file.close()

func glb_json(bytes: PackedByteArray) -> Dictionary:
	return JSON.parse_string(bytes.slice(20, 20 + bytes.decode_u32(12)).get_string_from_utf8())

func run() -> void:
	var work := MapperPaths.root() + "/build/custom-prop-library-tests/%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()]
	var source_dir := work.path_join("pack")
	var library := work.path_join("library")
	DirAccess.make_dir_recursive_absolute(source_dir.path_join("Textures"))
	var sample := FileAccess.get_file_as_bytes("res://data/kenney-box.glb")
	var doc := glb_json(sample)
	var image: Dictionary = doc.images[0]
	var image_view: Dictionary = doc.bufferViews[int(image.bufferView)]
	var bin_start := 28 + sample.decode_u32(12)
	var bin := sample.slice(bin_start, bin_start + int(doc.buffers[0].byteLength))
	var tex_start := int(image_view.get("byteOffset", 0))
	var image_bytes := bin.slice(tex_start, tex_start + int(image_view.byteLength))
	var texture := source_dir.path_join("Textures/colormap.png")
	write_bytes(texture, image_bytes)
	image.erase("bufferView")
	image.erase("mimeType")
	image.uri = "Textures/colormap.png"
	var external := source_dir.path_join("example-external.glb")
	write_bytes(external, Props.pack_glb(JSON.stringify(doc).to_utf8_buffer(), bin, []))
	var first := Props.import_file(external, library)
	check(first.has("model"), "Import accepts a local Kenney-style texture reference: " + str(first.get("error", "")))
	var embedded := source_dir.path_join("example-embedded.glb")
	write_bytes(embedded, sample)
	var second := Props.import_file(embedded, library)
	check(second.has("model"), "Already embedded GLBs still import")
	if failures > 0:
		quit(1)
		return
	var models := Props.models(library)
	var stored := FileAccess.get_file_as_bytes(models[first.model].path)
	var bundled := glb_json(stored)
	check(not bundled.images[0].has("uri") and bundled.images[0].has("bufferView"), "Imported texture is embedded in the stored GLB")
	check(FileAccess.get_file_as_bytes(models[second.model].path) == sample, "Existing embedded models retain their bytes and identifiers")
	check(Props.import_file(external, library).get("model") == first.model, "Importing the same file twice keeps one model")
	DirAccess.remove_absolute(texture)
	check(Props.import_file(external, library).get("error", "").contains("Textures/colormap.png"), "Missing texture errors identify the missing file")
	check(GLTFDocument.new().append_from_file(models[first.model].path, GLTFState.new()) == OK, "Stored model reopens without the original texture file")
	write_bytes(work.path_join("outside.png"), image_bytes)
	image.uri = "%2e%2e/outside.png"
	write_bytes(external, Props.pack_glb(JSON.stringify(doc).to_utf8_buffer(), bin, []))
	check(Props.import_file(external, library).has("error"), "External texture paths cannot escape the model directory")

	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.world.active = false
	app.cat.add_custom_models(models)
	app.assets.add_custom_sources(models)
	app.select_catalogue_model(first.model)
	app.select_catalogue_model(second.model)
	var names := []
	for i in app.catalogue.item_count: names.append(app.catalogue.get_item_metadata(i))
	check(first.model in names and second.model in names and app.chosen == second.model and app.search.text.is_empty(),
		"Selecting the latest import keeps all imported props visible")
	for model in [first.model, second.model]: app.doc.add(app.cat.by_name[model], [0.0, 0.0, 0.0])
	var reopened_catalogue := MapperCatalogue.new()
	reopened_catalogue.load_from("res://data/catalogue_full.json")
	reopened_catalogue.add_custom_models(Props.models(library))
	var reopened := MapperDocument.new()
	check(reopened.load_text(app.doc.project_json(), reopened_catalogue.by_name) and reopened.objects.size() == 2,
		"Reloading the library and project preserves both imported props")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--pack="): test_pack(arg.trim_prefix("--pack="), work.path_join("external-packs"))
	await app.shutdown()
	quit(0 if failures == 0 else 1)

func test_pack(path: String, library: String) -> void:
	var total := 0
	var accepted := 0
	for filename in DirAccess.get_files_at(path):
		if not filename.to_lower().ends_with(".glb"): continue
		total += 1
		var result := Props.import_file(path.path_join(filename), library)
		if result.has("model"): accepted += 1
		else: print(filename + " — " + result.error)
	for name in DirAccess.get_directories_at(path):
		if not name.begins_with(".") and name.to_lower() != "textures": test_pack(path.path_join(name), library)
	if total > 0: check(accepted == total, "%s: %d/%d models imported" % [path.get_file(), accepted, total])
