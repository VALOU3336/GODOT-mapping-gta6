extends SceneTree

const BATCH_SIZE := 18
const SPACE_RESERVE := 1024 * 1024 * 1024
const Studio = preload("res://scripts/preview_studio.gd")
const PICTURES = preload("res://scripts/library_pictures.gd")
var directory: String
var spec: Dictionary
var output_dir: DirAccess
var thumbnail_view: SubViewport
var thumbnail_camera: Camera3D
var batches := 0
var done := 0
var ready_count := 0
var total := 0
var errors: Dictionary = {}
var last_report := 0

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		quit(2)
		return
	directory = args[0]
	var input = load_json("job.json")
	if not input is Dictionary:
		report("error", MapperI18n.text("Liste de modèles illisible"))
		quit(2)
		return
	spec = input
	if not spec.has("thumbnails"): spec["thumbnails"] = MapperPaths.cache() + "/thumbnails"
	if DirAccess.make_dir_recursive_absolute(str(spec.thumbnails)) != OK:
		report("error", MapperI18n.text("Dossier des miniatures inaccessible"))
		quit(1)
		return
	if spec.get("thumbnails_only", false):
		await fill_thumbnails()
		return
	output_dir = DirAccess.open(str(spec.output))
	if output_dir == null:
		report("error", MapperI18n.text("Dossier des scènes inaccessible"))
		quit(1)
		return
	var models: Dictionary = spec.models
	total = models.size()
	var local: Array[String] = []
	var missing: Array[String] = []
	var cached: Array[String] = []
	# Only their picture is prepared: the model itself is read from the game in a moment when it is chosen.
	var pictured: Array[String] = []
	var converted := {}
	for model in spec.get("converted", []): converted[model] = true
	var tool := not str(spec.get("tool", "")).is_empty()
	for model in models:
		if not model.is_valid_filename() or model in [".", ".."]:
			record(model, MapperI18n.text("Nom de modèle invalide"))
		elif FileAccess.file_exists(scene_path(model)):
			if FileAccess.file_exists(thumbnail_path(model)): record(model)
			else: cached.append(model)
		elif FileAccess.file_exists(str(models[model])) or bundled(str(models[model])):
			local.append(model)
		elif tool and not converted.has(model):
			if FileAccess.file_exists(thumbnail_path(model)): record(model)
			else: pictured.append(model)
		else:
			missing.append(model)
	report("running")
	# The first conversion looks for its models in the game while the pictures are drawn.
	var converting := start_batch(missing)
	if not pictured.is_empty():
		if not has_space(): return
		# What the tool cannot read goes the way of the vehicles.
		var pictures := PICTURES.new(self)
		missing.append_array(await pictures.draw(pictured))
		if pictures.without_index:
			report("error", MapperI18n.text("Prépare d’abord la carte depuis l’accueil. La bibliothèque lit ensuite le jeu en quelques minutes."))
			quit(1)
			return
	for model in cached:
		if cancelled(): break
		if not has_space(): return
		record(model, await render_existing(model, scene_path(model)))
	for model in local:
		if cancelled(): break
		if not has_space(): return
		record(model, await bake(model, str(models[model])))
	if converting.is_empty(): converting = start_batch(missing)
	while not converting.is_empty():
		while OS.is_process_running(converting.pid): await create_timer(0.02).timeout
		var results = load_json("batch-%d-result.json" % converting.number)
		if cancelled(): break
		if not results is Dictionary:
			report("error", MapperI18n.text("Échec de l’indexation ou du convertisseur. Voir conversion.log."))
			quit(1)
			return
		if not has_space(): return
		# The next models are converted while these are drawn.
		converting = start_batch(missing)
		for model in results:
			var source := str(results[model].get("path", ""))
			if not cancelled():
				record(model, await bake(model, source) if not source.is_empty() else str(results[model].error))
			if not source.is_empty(): DirAccess.remove_absolute(source)
	finish()

# Takes the next models of the list and has them converted. Empty when there are none left.
func start_batch(missing: Array[String]) -> Dictionary:
	if missing.is_empty() or cancelled(): return {}
	batches += 1
	var batch := missing.slice(0, BATCH_SIZE)
	for model in batch: missing.erase(model)
	var pid := -1
	if MapperDocument.write_atomic(directory + "/batch-%d.json" % batches, JSON.stringify(batch)) == OK:
		pid = OS.create_process(str(spec.python), [str(spec.converter), "catalogue-batch", directory, str(batches)], false)
	return {"pid": pid, "number": batches}

func fill_thumbnails() -> void:
	var models: Dictionary = spec.models
	total = models.size()
	for model in models:
		if cancelled(): break
		if model.is_valid_filename() and model not in [".", ".."]:
			record(model, await render_existing(model, str(models[model])))
	finish()

func finish() -> void:
	if not errors.is_empty():
		MapperDocument.write_atomic(directory + "/errors.json", JSON.stringify(errors, "\t"))
	report("stopped" if cancelled() else "complete")
	quit()

func record(model: String, error := "") -> void:
	done += 1
	if error.is_empty():
		ready_count += 1
	else:
		errors[model] = error
	if Time.get_ticks_msec() - last_report >= 300: report("running")

func bake(model: String, source: String) -> String:
	var node := read_geometry(source)
	if node == null: return MapperI18n.text("Lecture GLB impossible")
	var bounds := MapperAssetStore.measure(node)
	var saved := save_scene(model, node, bounds)
	if saved.is_empty():
		saved = await render_thumbnail(model, node, bounds)
	node.free()
	return saved

func save_scene(model: String, node: Node3D, bounds: AABB) -> String:
	var scene := PackedScene.new()
	if bounds.size.length_squared() <= 0.00000001 or scene.pack(node) != OK:
		return MapperI18n.text("Géométrie vide ou scène non enregistrable")
	var path := scene_path(model)
	var temp := str(spec.output) + "/." + model + "." + str(OS.get_process_id()) + ".scn"
	if ResourceSaver.save(scene, temp, ResourceSaver.FLAG_COMPRESS) != OK:
		if FileAccess.file_exists(temp): DirAccess.remove_absolute(temp)
		return MapperI18n.text("Écriture de la scène impossible")
	if DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)
		if FileAccess.file_exists(path): return ""
		return MapperI18n.text("Publication de la scène impossible")
	return ""

# The example prop comes with the editor, where only the resource loader finds it.
func bundled(source: String) -> bool:
	return source.begins_with("res://") and ResourceLoader.exists(source)

func read_geometry(source: String) -> Node3D:
	if source.ends_with(".scn") or bundled(source):
		var packed := ResourceLoader.load(source, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
		return packed.instantiate() as Node3D if packed != null else null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(source, state) != OK: return null
	return doc.generate_scene(state) as Node3D

func render_existing(model: String, source: String) -> String:
	if FileAccess.file_exists(thumbnail_path(model)): return ""
	var node := read_geometry(source)
	if node == null: return MapperI18n.text("Aperçu illisible")
	var error := await render_thumbnail(model, node, MapperAssetStore.measure(node))
	node.free()
	return error

func render_thumbnail(model: String, node: Node3D, bounds: AABB) -> String:
	var file := thumbnail_path(model)
	if FileAccess.file_exists(file): return ""
	if thumbnail_view == null:
		thumbnail_view = SubViewport.new()
		thumbnail_view.size = Studio.THUMBNAIL_SIZE
		root.add_child(thumbnail_view)
		thumbnail_camera = Studio.setup(thumbnail_view)
	thumbnail_view.add_child(node)
	thumbnail_camera.make_current()
	Studio.frame_model(thumbnail_camera, node, bounds)
	# A body that follows a skeleton is only drawn once the skeleton had a frame to settle.
	await process_frame
	await process_frame
	thumbnail_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	# Resume outside frame_post_draw so the next capture can schedule a new frame.
	await RenderingServer.frame_post_draw
	var error := Studio.save_thumbnail(thumbnail_view.get_texture().get_image(), file)
	thumbnail_view.remove_child(node)
	await process_frame
	return "" if error == OK else MapperI18n.text("Écriture de la miniature impossible")

func scene_path(model: String) -> String:
	return str(spec.output) + "/" + model + ".scn"

func thumbnail_path(model: String) -> String:
	return str(spec.thumbnails) + "/" + model + ".png"

func cancelled() -> bool:
	return FileAccess.file_exists(directory + "/stop")

func has_space() -> bool:
	if output_dir.get_space_left() >= SPACE_RESERVE: return true
	report("error", MapperI18n.text("Espace disque insuffisant. Les aperçus déjà préparés restent disponibles."))
	quit(1)
	return false

func load_json(file: String) -> Variant:
	var path := directory + "/" + file
	if not FileAccess.file_exists(path): return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func report(state: String, detail := "") -> void:
	last_report = Time.get_ticks_msec()
	MapperDocument.write_atomic(directory + "/progress.json", JSON.stringify({
		"state": state, "detail": detail, "done": done, "total": total,
		"ready": ready_count, "failed": errors.size(),
	}))
