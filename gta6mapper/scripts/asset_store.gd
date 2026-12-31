class_name MapperAssetStore
extends Node

signal ready_model(model: String)
signal message(text: String)
signal catalogue_progress(progress: Dictionary)
var index: Dictionary = {}
var raw_index: Dictionary = {}
var custom_sources: Dictionary = {}
var scenes: Dictionary = {}
var bounds: Dictionary = {}
var pending: Array = []
var failures: Dictionary = {}
var worker: Thread
var current := ""
var jobs: Dictionary = {}
var job_seq := 0
var conversion_queue: Array = []
var pinned: Array = []
var lru: Array = []
var stopping := false
var catalogue_pid := -1
var catalogue_job := ""
var catalogue_status := ""
var catalogue_poll := 0.0
var catalogue_stopping := false
var catalogue_output := ""
var thumbnails_directory := MapperPaths.cache() + "/thumbnails"
var thumbnail_pid := -1
var thumbnail_job := ""
const LIMIT := 48
const TOOL := "/tools/mapper-stream-8.exe"
# Vehicles and people, which ViceRPF shows better than the detail tool: it knows their colours and parts.
var converted: Dictionary = {}
# Asks the detail provider for models by name; false when it is not running.
var provider := Callable()
var asked: Dictionary = {}
var native_pid := -1
var native_job := ""

func _ready() -> void:
	reload_index()

func reload_index() -> void:
	var file = MapperPaths.cache() + "/models.json"
	raw_index = {}
	if FileAccess.file_exists(file):
		var data = JSON.parse_string(FileAccess.get_file_as_string(file))
		if data is Dictionary: raw_index = data
	catalogue_output = MapperPaths.cache() + "/catalogue/scenes-v1/" + MapperPaths.game().replace("\\", "/").trim_suffix("/").to_lower().sha256_text().left(16)
	index = raw_index.duplicate()
	index.merge(custom_sources, true)
	if DirAccess.dir_exists_absolute(thumbnails_directory): index_pictures()
	if not DirAccess.dir_exists_absolute(catalogue_output): return
	for file_name in DirAccess.get_files_at(catalogue_output):
		if file_name.ends_with(".scn") and not file_name.begins_with("."):
			index[file_name.get_basename()] = catalogue_output + "/" + file_name

# Models with a picture: ready too, since the game's files give the model itself at once.
func index_pictures() -> void:
	for file_name in DirAccess.get_files_at(thumbnails_directory):
		if not file_name.ends_with(".png"): continue
		var model := file_name.get_basename()
		if not index.has(model) and not converted.has(model): index[model] = ""

func add_custom_sources(models: Dictionary) -> void:
	for model in models:
		custom_sources[model] = str(models[model].path)
		index[model] = custom_sources[model]

func start_catalogue(models: Array) -> void:
	if catalogue_pid >= 0: return
	reload_index()
	var inputs := {}
	for model in models:
		inputs[model] = str(custom_sources.get(model, raw_index.get(model, "")))
	var job := MapperPaths.cache() + "/catalogue/jobs/%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()]
	if DirAccess.make_dir_recursive_absolute(catalogue_output) != OK:
		message.emit(MapperI18n.text("Impossible d’écrire dans le cache du catalogue"))
		return
	clear_left_pictures()
	catalogue_pid = launch_catalogue_worker(job, inputs, false)
	if catalogue_pid < 0:
		message.emit(MapperI18n.text("Impossible de lancer le préparateur du catalogue"))
		return
	stop_thumbnail_fill()
	catalogue_job = job
	catalogue_status = ""
	catalogue_poll = 0.0
	catalogue_stopping = false
	catalogue_progress.emit({"state": "running", "total": inputs.size()})

# A preparation that was cut short leaves the models it was drawing.
func clear_left_pictures() -> void:
	var jobs_folder := MapperPaths.cache() + "/catalogue/jobs"
	for name in DirAccess.get_directories_at(jobs_folder):
		var last := FileAccess.get_modified_time(jobs_folder + "/" + name + "/progress.json")
		if DirAccess.dir_exists_absolute(jobs_folder + "/" + name + "/pictures") and Time.get_unix_time_from_system() - last > 600:
			preload("res://scripts/library_pictures.gd").remove(jobs_folder + "/" + name + "/pictures")

func fill_cached_thumbnails(priority: Array) -> void:
	if stopping or catalogue_pid >= 0 or thumbnail_pid >= 0 or DisplayServer.get_name() == "headless": return
	var sources := {}
	for model in priority:
		if index.has(model): sources[model] = index[model]
	sources.merge(index)
	var inputs := {}
	for model in sources:
		# Without a file of their own they are known by their picture.
		if str(sources[model]).is_empty(): continue
		if not FileAccess.file_exists(thumbnail_path(model)): inputs[model] = sources[model]
	if inputs.is_empty(): return
	thumbnail_job = MapperPaths.cache() + "/catalogue/jobs/thumbnails_%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()]
	thumbnail_pid = launch_catalogue_worker(thumbnail_job, inputs, true)
	if thumbnail_pid < 0:
		message.emit(MapperI18n.text("Impossible de générer les miniatures du catalogue"))

func launch_catalogue_worker(job: String, inputs: Dictionary, thumbnails_only: bool) -> int:
	var root := MapperPaths.root()
	var spec := {
		"models": inputs, "output": catalogue_output, "game": MapperPaths.game(),
		"python": MapperPaths.python(), "converter": root + "/tools/mapper_assets.py",
		"thumbnails": thumbnails_directory, "thumbnails_only": thumbnails_only,
		"tool": tool_path(), "converted": converted.keys(),
	}
	if MapperDocument.write_atomic(job + "/job.json", JSON.stringify(spec, "", false)) != OK:
		return -1
	return MapperPaths.start_render_worker("bake_catalogue.gd", job + "/engine.log", [job])

func thumbnail_path(model: String) -> String:
	return thumbnails_directory + "/" + model + ".png"

func stop_thumbnail_fill() -> void:
	if thumbnail_pid >= 0:
		MapperDocument.write_atomic(thumbnail_job + "/stop", "stop")

func thumbnails_updating() -> bool:
	var was_running := thumbnail_pid >= 0
	if was_running and not OS.is_process_running(thumbnail_pid): thumbnail_pid = -1
	return was_running or catalogue_pid >= 0

func stop_catalogue() -> void:
	if catalogue_pid < 0 or catalogue_stopping: return
	if MapperDocument.write_atomic(catalogue_job + "/stop", "stop") != OK:
		message.emit(MapperI18n.text("Impossible de demander l’arrêt de la préparation"))
		return
	catalogue_stopping = true
	catalogue_progress.emit({"state": "stopping"})

func poll_catalogue(dt: float) -> void:
	if catalogue_pid < 0: return
	catalogue_poll += dt
	if catalogue_poll < 0.4: return
	catalogue_poll = 0.0
	var file := catalogue_job + "/progress.json"
	var packet := FileAccess.get_file_as_string(file) if FileAccess.file_exists(file) else ""
	var status: Dictionary = {}
	if not packet.is_empty():
		var parsed = JSON.parse_string(packet)
		if parsed is Dictionary: status = parsed
	var state := str(status.get("state", "running"))
	if state in ["complete", "stopped", "error"] or not OS.is_process_running(catalogue_pid):
		catalogue_pid = -1
		catalogue_stopping = false
		reload_index()
		if state == "running":
			status = {"state": "error", "detail": MapperI18n.text("Le préparateur s’est arrêté")}
		status["log"] = catalogue_job
		catalogue_progress.emit(status)
	elif packet != catalogue_status and not catalogue_stopping:
		catalogue_progress.emit(status)
	catalogue_status = packet

func request(model: String, convert := true) -> void:
	if scenes.has(model) or model in pending or current == model or jobs.has(model) or asked.has(model) or model in conversion_queue:
		return
	var prepared := catalogue_output + "/" + model + ".scn"
	if custom_sources.has(model):
		index[model] = custom_sources[model]
		pending.append(model)
	elif model.is_valid_filename() and FileAccess.file_exists(prepared):
		index[model] = prepared
		pending.append(model)
	elif index.has(model) and FileAccess.file_exists(str(index[model])):
		pending.append(model)
	elif not converted.has(model) and FileAccess.file_exists(MapperModelFile.path(MapperModelFile.hash_of(model))):
		index[model] = MapperModelFile.path(MapperModelFile.hash_of(model))
		pending.append(model)
	elif convert and not failures.has(model):
		if not converted.has(model) and not tool_path().is_empty(): ask(model)
		else: conversion_queue.append(model)

static func tool_path() -> String:
	var tool := MapperPaths.root() + TOOL
	return tool if FileAccess.file_exists(tool) and FileAccess.file_exists(MapperPaths.game().path_join("levels.rpf")) else ""

# --- models read from the game by the detail tool

func ask(model: String) -> void:
	asked[model] = {"since": 0, "hash": MapperModelFile.hash_of(model)}

func poll_asked() -> void:
	if asked.is_empty() or stopping: return
	var fresh := []
	for model in asked: if asked[model].since == 0: fresh.append(model)
	if not fresh.is_empty():
		var told: bool = provider.is_valid() and provider.call(asked.keys())
		if not told and native_pid < 0:
			# Without the provider, the same tool runs for these models only.
			native_job = MapperPaths.cache() + "/catalogue/jobs/models_%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()]
			var job := {"models": asked.keys(), "folder": MapperModelFile.folder(), "side": 1024, "waiting": 0}
			if MapperDocument.write_atomic(native_job + "/job.json", JSON.stringify(job, "", false)) == OK:
				native_pid = OS.create_process(tool_path(), ["--library", MapperPaths.game(), native_job], false)
		elif not told: fresh = []
		for model in fresh: asked[model].since = Time.get_ticks_msec()
	var ended := native_pid >= 0 and not OS.is_process_running(native_pid)
	if ended:
		native_pid = -1
		for file in DirAccess.get_files_at(native_job): DirAccess.remove_absolute(native_job + "/" + file)
		DirAccess.remove_absolute(native_job)
	for model in asked.keys():
		var file := MapperModelFile.path(asked[model].hash)
		if FileAccess.file_exists(file):
			index[model] = file
			pending.append(model)
		elif asked[model].since > 0 and (ended or Time.get_ticks_msec() - int(asked[model].since) > 2500):
			# It may still be a model only ViceRPF finds.
			conversion_queue.append(model)
		else: continue
		asked.erase(model)

func start_conversion(model: String) -> void:
	job_seq += 1
	DirAccess.make_dir_recursive_absolute(MapperPaths.cache() + "/jobs")
	var job = MapperPaths.cache() + "/jobs/" + str(OS.get_process_id()) + "_" + str(job_seq) + ".json"
	var pid = OS.create_process(MapperPaths.python(), [MapperPaths.root() + "/tools/mapper_assets.py", "model", model, MapperPaths.game(), job], false)
	if pid < 0:
		failures[model] = MapperI18n.text("Python introuvable. Configurez son chemin dans Paramètres.")
		message.emit(str(failures[model]))
		return
	jobs[model] = {"pid": pid, "file": job, "started": Time.get_ticks_msec()}
	message.emit(MapperI18n.text("Préparation du modèle : ") + model)

func _process(dt: float) -> void:
	poll_catalogue(dt)
	poll_asked()
	if not stopping and jobs.is_empty() and not conversion_queue.is_empty(): start_conversion(conversion_queue.pop_front())
	for model in jobs.keys():
		var job = jobs[model]
		if FileAccess.file_exists(job.file):
			var result = JSON.parse_string(FileAccess.get_file_as_string(job.file))
			jobs.erase(model)
			if result is Dictionary and result.get("ok", false):
				raw_index[model] = result.path
				index[model] = result.path
				pending.append(model)
			else:
				failures[model] = str(result.get("error", MapperI18n.text("Conversion échouée"))) if result is Dictionary else MapperI18n.text("Réponse de conversion invalide")
				message.emit(model + " : " + str(failures[model]))
				ready_model.emit(model)
		elif not OS.is_process_running(int(job.pid)) and Time.get_ticks_msec() - int(job.started) > 2000:
			jobs.erase(model)
			failures[model] = MapperI18n.text("Le préparateur s’est arrêté sans résultat. Vérifiez Python dans Paramètres.")
			message.emit(str(failures[model]))
			ready_model.emit(model)
	if worker != null and not worker.is_alive():
		var result = worker.wait_to_finish()
		worker = null
		if result is Dictionary:
			var packed: PackedScene = result.get("packed")
			var node = packed.instantiate() if packed != null else (MapperModelFile.node(result.model) if result.has("model") else result.doc.generate_scene(result.state))
			if node != null:
				if packed == null:
					packed = PackedScene.new()
					if packed.pack(node) != OK: packed = null
				if packed != null: bounds[current] = measure(node)
				node.free()
				if packed != null:
					failures.erase(current)
					scenes[current] = packed
					lru.erase(current)
					lru.append(current)
					trim_cache()
		if not scenes.has(current):
			failures[current] = MapperI18n.text("Échec de lecture GLB")
		ready_model.emit(current)
		current = ""
	if not stopping and worker == null and not pending.is_empty():
		current = pending.pop_front()
		worker = Thread.new()
		worker.start(_read.bind(str(index.get(current, "")), str(raw_index.get(current, ""))))

func _read(path: String, fallback: String):
	if path.ends_with(".scn") or path == MapperCustomProps.SAMPLE_RESOURCE:
		var packed := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
		if packed != null: return {"packed": packed}
		path = fallback
	if path.is_empty(): return null
	if path.ends_with(MapperModelFile.EXTENSION): return {"model": MapperModelFile.read(path)}
	var doc = GLTFDocument.new()
	var state = GLTFState.new()
	if doc.append_from_file(path, state) != OK: return null
	return {"doc": doc, "state": state}

func instance(model: String) -> Node3D:
	if not scenes.has(model): return null
	lru.erase(model)
	lru.append(model)
	return scenes[model].instantiate()

func trim_cache() -> void:
	for model in lru.duplicate():
		if scenes.size() <= LIMIT: break
		if model not in pinned and model != current:
			scenes.erase(model)
			lru.erase(model)

static func measure(node: Node, xf := Transform3D.IDENTITY) -> AABB:
	var box = AABB()
	var first = true
	if node is Node3D: xf = xf * node.transform
	if node is MeshInstance3D and node.mesh != null:
		box = xf * node.get_aabb()
		first = false
	for child in node.get_children():
		var b = measure(child, xf)
		if b.size.length() < 0.00001: continue
		box = b if first else box.merge(b)
		first = false
	return box

func _exit_tree() -> void:
	stop_catalogue()
	stop_thumbnail_fill()
	if worker != null: worker.wait_to_finish()
