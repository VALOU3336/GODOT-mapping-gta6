extends RefCounted
# Pictures of the library's models: mapper-stream reads them from the game, a few threads take
# them from its memory, and each frame draws a whole row of them. Nothing but the pictures is kept.

const Studio = preload("res://scripts/preview_studio.gd")
const VIEWS := 16
const LOADERS := 3
# Sharp enough for a picture this small, and much less to read.
const TEXTURE_SIDE := 256
# Models the tool may prepare before they are drawn.
const WAITING := 192

var worker # bake_catalogue.gd: the job, its progress and its files
var folder := ""
var views := []
var waiting: Array = []
var loaded: Array = []
var lock := Mutex.new()
var signal_work := Semaphore.new()
var threads: Array[Thread] = []
var closing := false
var saving: Array = []
# The tool finds the models through the index made with the map.
var without_index := false
# Models come over a line to the tool. Through files only where something forbids that line.
var by_files := false
var line_refused := false

func _init(job) -> void:
	worker = job
	folder = str(worker.directory) + "/pictures"

# The models that have to be prepared another way.
func draw(models: Array[String]) -> Array[String]:
	var left := await draw_all(models)
	if line_refused and not by_files and not worker.cancelled():
		by_files = true
		left = await draw_all(left)
	return left

func draw_all(models: Array[String]) -> Array[String]:
	var left: Array[String] = models
	DirAccess.make_dir_recursive_absolute(folder)
	var request := {"models": models, "side": TEXTURE_SIDE, "waiting": WAITING}
	if by_files: request.folder = folder + "/models"
	if MapperDocument.write_atomic(folder + "/job.json", JSON.stringify(request, "", false)) != OK: return left
	var tool := OS.create_process(str(worker.spec.tool), ["--library", str(worker.spec.game), folder], false)
	if tool < 0: return left
	closing = false
	for i in VIEWS: views.append(make_view())
	for i in LOADERS:
		var thread := Thread.new()
		if thread.start(load_models) == OK: threads.append(thread)
	var refused := {}
	var read_up_to := 0
	var expected := models.size()
	var finished := 0
	while finished < expected:
		if worker.cancelled() or (line_refused and not by_files):
			MapperDocument.write_atomic(folder + "/stop", "stop")
			break
		var lines := new_lines(read_up_to)
		read_up_to += lines[0]
		for line in lines[1]:
			var words: PackedStringArray = line.split(" ")
			var model := models[int(words[0])]
			if words[1] == "-":
				refused[model] = true
				finished += 1
			else:
				lock.lock()
				waiting.append([model, folder + "/models/" + words[1] + MapperModelFile.EXTENSION])
				lock.unlock()
				signal_work.post()
		finished += await draw_row(refused)
		if lines[1].is_empty() and not OS.is_process_running(tool) and idle() and new_lines(read_up_to)[1].is_empty(): break
	closing = true
	for thread in threads: signal_work.post()
	for thread in threads: thread.wait_to_finish()
	threads.clear()
	for task in saving: WorkerThreadPool.wait_for_task_completion(task)
	saving.clear()
	for view in views: view.port.queue_free()
	views.clear()
	waiting.clear()
	loaded.clear()
	while OS.is_process_running(tool): await worker.create_timer(0.05).timeout
	if finished == 0 and FileAccess.file_exists(folder + "/error.txt"):
		without_index = "search index" in FileAccess.get_file_as_string(folder + "/error.txt")
	remove(folder)
	left = []
	if not worker.cancelled():
		for model in models: if refused.has(model) or not FileAccess.file_exists(worker.thumbnail_path(model)): left.append(model)
	return left

func idle() -> bool:
	lock.lock()
	var none := waiting.is_empty() and loaded.is_empty()
	lock.unlock()
	return none

# Whole lines added to the tool's list, and their length in bytes.
func new_lines(from: int) -> Array:
	var file := FileAccess.open(folder + "/ready.txt", FileAccess.READ)
	if file == null or file.get_length() <= from: return [0, []]
	file.seek(from)
	var text := file.get_buffer(file.get_length() - from).get_string_from_ascii()
	text = text.left(text.rfind("\n") + 1)
	return [text.length(), text.split("\n", false)]

func load_models() -> void:
	var link := MapperModelLink.new(folder + "/line.json")
	while true:
		signal_work.wait()
		if closing: return
		lock.lock()
		var item = waiting.pop_front()
		lock.unlock()
		if item == null: continue
		var data := MapperModelFile.read(item[1]) if by_files else MapperModelFile.read(item[1].get_file(), link)
		lock.lock()
		loaded.append([item[0], item[1], data])
		if link.refused: line_refused = true
		lock.unlock()

func make_view() -> Dictionary:
	var port := SubViewport.new()
	port.size = Studio.THUMBNAIL_SIZE
	worker.root.add_child(port)
	return {"port": port, "camera": Studio.setup(port)}

# Draws the models that are loaded, one per view. How many are done.
func draw_row(refused: Dictionary) -> int:
	lock.lock()
	var row := loaded.slice(0, VIEWS)
	loaded = loaded.slice(VIEWS)
	lock.unlock()
	var drawn := []
	for item in row:
		var node := MapperModelFile.node(item[2])
		if by_files: DirAccess.remove_absolute(item[1])
		var bounds := MapperAssetStore.measure(node) if node != null else AABB()
		if bounds.size.length_squared() <= 0.00000001:
			if node != null: node.free()
			refused[item[0]] = true
			continue
		var view: Dictionary = views[drawn.size()]
		view.port.add_child(node)
		view.camera.make_current()
		Studio.frame_model(view.camera, node, bounds)
		view.port.render_target_update_mode = SubViewport.UPDATE_ONCE
		drawn.append([item[0], view, node])
	if drawn.is_empty():
		await worker.process_frame
		return row.size()
	# Resume outside frame_post_draw so the next capture can schedule a new frame.
	await RenderingServer.frame_post_draw
	for item in drawn:
		var picture: Image = item[1].port.get_texture().get_image()
		item[1].port.remove_child(item[2])
		item[2].free()
		saving.append(WorkerThreadPool.add_task(Studio.save_thumbnail.bind(picture, worker.thumbnail_path(item[0]))))
		worker.record(item[0])
	while saving.size() > 64: WorkerThreadPool.wait_for_task_completion(saving.pop_front())
	await worker.process_frame
	return row.size()

static func remove(path: String) -> void:
	for name in DirAccess.get_directories_at(path): remove(path + "/" + name)
	for name in DirAccess.get_files_at(path): DirAccess.remove_absolute(path + "/" + name)
	DirAccess.remove_absolute(path)
