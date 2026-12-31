class_name MapperLiveWorld
extends Node3D
# Direct local world streaming. Model data stays reusable between camera positions.
signal changed
signal geometry_finished(key: String, result: Dictionary)
const EDIT = preload("res://scripts/world_edit.gd")
const INSTANCES = preload("res://scripts/world_instances.gd")
const MAP_SURFACE = preload("res://scripts/map_surface.gd")
var edits: Dictionary = {}
var edits_by_model: Dictionary = {}
var world_records: Dictionary = {}
# The edited originals displayed since the start and their identical neighbours, kept when their area unloads.
var edit_surroundings: Dictionary = {}
var replacements: Dictionary = {}
var compare_original := false
var plots: Array = []
var geometry_jobs: Dictionary = {}
var geometry_cache: Dictionary = {}
var geometry_thread: Thread
var geometry_current := ""
var camera: Camera3D
var context: MapperWorldStream
var enabled := true
const DEFAULT_RADIUS := 32.0
const STRUCTURE_MARGIN := 16.0
var radius := DEFAULT_RADIUS
var model_limit := 512
var available_models := 0
var pid := -1
var baker_pid := -1
var control_dir := ""
var seq := 0
var last_request := Vector3.INF
var request_clock := 1.0
var poll_clock := 0.0
var last_snapshot := ""
var selection_packet := {}
var last_camera_position := Vector3.INF
var travel_velocity := Vector3.ZERO
var fast_travel := false
var requested_fast_travel := false
var heartbeat := 30.0
var compilation_wait: Dictionary = {}
var early_imports: Dictionary = {}
var compiler_failed: Dictionary = {}
var compiler_ok := false
var wanted: Dictionary = {}
var definitions: Dictionary = {}
var groups: Dictionary = {}
var pending: Array = []
var native_pending: Array = []
var failures: Dictionary = {}
var workers: Array = []
var native_requests: Dictionary = {}
const RAW_IMPORT_LIMIT := 2
const EARLY_IMPORT_LIMIT := 2
const MOUNT_BUDGET_USEC := 3500
const MOUNTS_PER_FRAME := 12
var native_import_limit := 12
var lod_dirty := false
var lod_update_clock := 0.1
var mount_pending := false
var texture_pool: Dictionary = {}
var texture_mutex = Mutex.new()
var current := ""
var stopping := false
var remaining := 0
var total := 0
var message := ""
var native_ready := false
var geometry_ready := false
var used_bytes := 0
var budget_mb := 384.0
var lru: Array = []
var first_visible_ms := -1
var request_started := 0

func _ready() -> void:
	control_dir = MapperPaths.cache() + "/live/session_" + str(OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(control_dir)
	for file in ["stop", "alive", "request.json", "selection.json", "snapshot.json", "prefetch.json", "compile-errors.json", "provider.json", "error.txt"]:
		if FileAccess.file_exists(control_dir + "/" + file): DirAccess.remove_absolute(control_dir + "/" + file)
	var cfg = ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		enabled = bool(cfg.get_value("live", "enabled", true))
		var saved_radius := float(cfg.get_value("live", "radius", DEFAULT_RADIUS))
		if not cfg.has_section_key("live", "radius_profile") and is_equal_approx(saved_radius, 85.0):
			saved_radius = DEFAULT_RADIUS
		radius = clampf(saved_radius, 18.0, 100.0)
		model_limit = int(cfg.get_value("live", "model_limit", 512))
	start_provider()

func start_provider() -> void:
	if not enabled or (pid >= 0 and OS.is_process_running(pid)): return
	pid = -1
	var game := MapperPaths.game()
	if game.is_empty() or not FileAccess.file_exists(game.path_join("levels.rpf")):
		message = MapperI18n.text("Choisis le dossier du jeu dans les Paramètres")
		return
	var exe := MapperPaths.root() + "/tools/mapper-stream-6.exe"
	if not FileAccess.file_exists(exe):
		message = MapperI18n.text("Fournisseur de détail absent")
		return
	for file in ["request.json", "selection.json", "snapshot.json", "provider.json", "error.txt"]:
		if FileAccess.file_exists(control_dir + "/" + file): DirAccess.remove_absolute(control_dir + "/" + file)
	last_request = Vector3.INF
	last_snapshot = ""
	selection_packet.clear()
	MapperDocument.write_atomic(control_dir + "/alive", "active")
	native_import_limit = clampi(OS.get_processor_count(), 6, 16)
	pid = OS.create_process(exe, [game, control_dir, str(OS.get_process_id())], false)
	if pid < 0:
		message = MapperI18n.text("Impossible de lancer le fournisseur de détail")
		return
	if baker_pid < 0 or not OS.is_process_running(baker_pid):
		baker_pid = MapperPaths.start_render_worker("bake_live_models.gd", control_dir + "/compiler.log",
			[MapperPaths.cache() + "/live/models-v3", control_dir])
	compiler_ok = baker_pid >= 0
	message = MapperI18n.text("Démarrage du détail autour de la caméra")

func focal_point() -> Vector3:
	var position := camera.global_position
	# Keep ground-level editing centred on the camera. A high camera can target the
	# ground it looks at without shifting the focus when working next to a wall.
	var direction = -camera.global_basis.z
	if context != null and direction.y < -0.3:
		var actual_ground = context.pick_surface(position, direction)
		if actual_ground is Vector3 and position.y - actual_ground.y > 28.0 and position.distance_to(actual_ground) < 240.0:
			return actual_ground
	var ground = Plane(Vector3.UP, 4.0).intersects_ray(camera.global_position, direction)
	if ground is Vector3 and position.y > 80.0 and direction.y < -0.35 and position.distance_to(ground) < 240.0:
		return ground
	return position

func request_at(point: Vector3, force := false) -> void:
	if not enabled or pid < 0: return
	var preview := fast_travel and not force
	if not force and last_request.is_finite() and point.distance_to(last_request) < radius * 0.4 and preview == requested_fast_travel: return
	var next_seq := seq + 1
	var limit := mini(model_limit, 192) if preview else model_limit
	var payload := {"seq": next_seq, "eye": [point.x, -point.z, point.y], "radius": radius, "max_models": limit, "preview": preview}
	var velocity := Vector3(travel_velocity.x, 0.0, travel_velocity.z)
	if not force and velocity.length_squared() > 225.0:
		var ahead := point + (velocity * 0.7).limit_length(radius * 1.6)
		payload.ahead = [ahead.x, -ahead.z, ahead.y]
	if MapperDocument.write_atomic(control_dir + "/request.json", JSON.stringify(payload)) != OK: return
	seq = next_seq
	requested_fast_travel = preview
	last_request = point
	early_imports.clear()
	for model in groups.keys():
		var box: AABB = groups[model].get_meta("bounds", AABB())
		var offset := Vector2(maxf(box.position.x - point.x, point.x - box.end.x), maxf(box.position.z - point.z, point.z - box.end.z))
		if offset.max(Vector2.ZERO).length() > radius + STRUCTURE_MARGIN + radius * 0.4:
			drop_group(model)
			lod_dirty = true
	request_started = Time.get_ticks_msec()
	first_visible_ms = -1
	message = MapperI18n.text("Lecture du détail autour de la caméra")
	native_ready = false
	geometry_ready = false

func _process(dt: float) -> void:
	poll_geometry()
	visible = enabled and camera != null and camera.position.y < 600
	if stopping:
		finish_workers()
		finish_native_requests()
		return
	if pid >= 0:
		heartbeat += dt
		if heartbeat > 25.0:
			heartbeat = 0.0
			MapperDocument.write_atomic(control_dir + "/alive", "active")
	if not enabled or camera == null: return
	var motion := camera.position - last_camera_position
	if last_camera_position.is_finite() and dt > 0.0:
		if motion.length_squared() < 3600.0:
			travel_velocity = travel_velocity.lerp(motion / dt, 1.0 - exp(-dt * 5.0))
		else:
			travel_velocity = Vector3.ZERO
	last_camera_position = camera.position
	var speed_sq := Vector2(travel_velocity.x, travel_velocity.z).length_squared()
	fast_travel = speed_sq > (3600.0 if fast_travel else 8100.0)
	if camera.position.y >= 600:
		finish_workers()
		finish_native_requests()
		if context != null and context.live_radius > 0:
			context.live_radius = 0
			context.update_lod()
		return
	request_clock += dt
	poll_clock += dt
	lod_update_clock += dt
	if request_clock > 0.45:
		request_clock = 0
		if pid >= 0 and not OS.is_process_running(pid):
			var error_file := control_dir + "/error.txt"
			message = FileAccess.get_file_as_string(error_file).left(180) if FileAccess.file_exists(error_file) else MapperI18n.text("Fournisseur de détail arrêté")
			if "search index" in message:
				message = MapperI18n.text("Détail en attente · prépare la carte depuis l’accueil")
			pid = -1
			changed.emit()
			return
		compiler_ok = baker_pid >= 0 and OS.is_process_running(baker_pid)
		request_at(focal_point())
	if poll_clock > 0.09:
		poll_clock = 0
		read_snapshot()
		if int(selection_packet.get("seq", -1)) == seq: refresh_compiled()
	finish_workers()
	finish_native_requests()
	var current_selection := int(selection_packet.get("seq", -1)) == seq
	if current_selection: start_imports()
	if mount_pending and current_selection:
		var frame_start = Time.get_ticks_usec()
		var count = 0
		mount_pending = false
		for model in wanted:
			if not definitions.has(model) or groups.has(model): continue
			mount_model(model)
			count += 1
			if count >= MOUNTS_PER_FRAME or Time.get_ticks_usec() - frame_start >= MOUNT_BUDGET_USEC:
				mount_pending = true
				break
	if lod_dirty and (lod_update_clock >= 0.1 or (native_ready and not importing() and not mount_pending)):
		lod_dirty = false
		lod_update_clock = 0.0
		update_footprints()

func start_imports() -> void:
	while not native_pending.is_empty() and native_requests.size() < native_import_limit:
		var job = native_pending.pop_front()
		if ResourceLoader.load_threaded_request(job.path, "Resource", false) == OK:
			native_requests[job.model] = job.path
		else:
			pending.append(job.model)
	while not pending.is_empty() and workers.size() < RAW_IMPORT_LIMIT:
		var model = pending.pop_front()
		if not wanted.has(model) or is_importing(model): continue
		var source := str(wanted[model].path)
		var thread = Thread.new()
		if thread.start(read_model.bind(source)) == OK:
			workers.append({"model": model, "path": source, "thread": thread})
		else:
			failures[model] = true
			lod_dirty = true

func read_snapshot() -> void:
	var file := control_dir + "/snapshot.json"
	if not FileAccess.file_exists(file): return
	var packet := FileAccess.get_file_as_string(file)
	if packet == last_snapshot: return
	var data = JSON.parse_string(packet)
	if not data is Dictionary or not data.get("ready") is Array or int(data.seq) != seq: return
	if int(selection_packet.get("seq", -1)) != int(data.seq):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(control_dir + "/selection.json"))
		if not parsed is Dictionary or int(parsed.seq) != int(data.seq): return
		selection_packet = parsed
	var eye: Array = selection_packet.eye
	var snapshot_eye := Vector3(float(eye[0]), float(eye[2]), -float(eye[1]))
	last_snapshot = packet
	remaining = int(data.remaining)
	total = int(data.total)
	available_models = int(selection_packet.get("available_models", total))
	var available := {}
	for id in data.ready: available[id] = true
	var enhanced := {}
	for id in data.get("materials", []): enhanced[id] = true
	var next := {}
	pending.clear()
	native_pending.clear()
	compilation_wait.clear()
	for item in selection_packet.instances:
		var model := str(item.model)
		if not available.has(model): continue
		var visual_only := bool(item.get("visual_only", false))
		var signature := hash([item.transforms, visual_only])
		var source := material_path(model) if enhanced.has(model) else legacy_path(model)
		next[model] = {"path": source, "transforms": item.transforms, "signature": signature,
			"label": item.get("label", model), "visual_only": visual_only}
	add_edit_placements(next, snapshot_eye)
	for model in next:
		queue_definition(model, str(next[model].path))
	for model in groups.keys():
		if next.has(model) and int(groups[model].get_meta("signature", 0)) != int(next[model].signature):
			drop_group(model)
	wanted = next
	mount_pending = true
	native_ready = data.state == "ready" and int(data.seq) == seq
	geometry_ready = native_ready or available.size() >= total
	trim()
	message = MapperI18n.text("Détail automatique : %d / %d modèles prêts") % [groups.size(), total]
	lod_dirty = true
	changed.emit()

func is_importing(model: String) -> bool:
	if native_requests.has(model): return true
	for job in workers:
		if job.model == model: return true
	return false

func importing() -> bool:
	return not workers.is_empty() or not native_requests.is_empty() or geometry_thread != null

func finish_workers() -> void:
	var completed := false
	for job in workers.duplicate():
		if job.thread.is_alive(): continue
		var data = job.thread.wait_to_finish()
		workers.erase(job)
		completed = true
		var model = str(job.model)
		if data is Dictionary and not data.is_empty():
			data.erase("images") # Only the offline compiler needs unused source images.
			store_definition(model, str(job.path), data)
		elif not stopping and wanted.has(model) and job.path == material_path(model) and FileAccess.file_exists(legacy_path(model)):
			wanted[model].path = legacy_path(model)
			queue_definition(model, wanted[model].path)
		elif not definitions.has(model):
			failures[model] = true
	if completed:
		mount_pending = true
		lod_dirty = true
		trim()

func read_model(file: String) -> Dictionary:
	var native = file.trim_suffix(".glb") + ".res"
	if FileAccess.file_exists(native):
		var model = ResourceLoader.load(native)
		if model is MapperWorldModel:
			calibrate_missing_materials(model.parts)
			return {"parts": model.parts, "bytes": model.bytes_estimated}
	var doc = GLTFDocument.new()
	var state = GLTFState.new()
	if doc.append_from_file(file, state) != OK: return {}
	share_textures(file, state)
	MAP_SURFACE.apply(state)
	# ImporterMesh keeps vertex arrays on the CPU. No GPU readback to construct picking shapes.
	var shapes = {}
	var bytes := 0
	for gltf_mesh in state.get_meshes():
		var importer = gltf_mesh.mesh
		if importer == null: continue
		var faces = PackedVector3Array()
		for surface in importer.get_surface_count():
			var arrays = importer.get_surface_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			bytes += vertices.size() * 48 + indices.size() * 4
			if indices.is_empty(): faces.append_array(vertices)
			else:
				var previous = faces.size()
				faces.resize(previous + indices.size())
				for i in indices.size(): faces[previous + i] = vertices[indices[i]]
		var shape = ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		shape.backface_collision = true
		var mesh = importer.get_mesh()
		shapes[mesh.get_instance_id()] = shape
	for image in state.get_images():
		if image != null: bytes += image.get_width() * image.get_height() * 4
	var node = doc.generate_scene(state)
	if node == null: return {}
	var parts = []
	gather_parts(node, Transform3D.IDENTITY, shapes, parts)
	node.free()
	calibrate_missing_materials(parts)
	return {"parts": parts, "bytes": bytes, "images": state.get_images()}

func gather_parts(node: Node, xf: Transform3D, shapes: Dictionary, result: Array) -> void:
	if node is Node3D: xf = xf * node.transform
	if node is MeshInstance3D and node.mesh != null:
		var materials = []
		for i in node.mesh.get_surface_count():
			var material = node.mesh.surface_get_material(i)
			if material is BaseMaterial3D: material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			materials.append(node.get_surface_override_material(i))
		result.append({"mesh": node.mesh, "xf": xf, "shape": shapes.get(node.mesh.get_instance_id()), "materials": materials})
	for child in node.get_children(): gather_parts(child, xf, shapes, result)

static func game_transform(array: Array) -> Transform3D:
	var convert = Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
	var basis = Basis(Vector3(float(array[0]), float(array[1]), float(array[2])), Vector3(float(array[4]), float(array[5]), float(array[6])), Vector3(float(array[8]), float(array[9]), float(array[10])))
	return Transform3D(convert * basis * convert.inverse(), convert * Vector3(float(array[12]), float(array[13]), float(array[14])))

func live_path(model: String) -> String:
	var path := material_path(model)
	return path if FileAccess.file_exists(path) else legacy_path(model)

func legacy_path(model: String) -> String:
	return MapperPaths.cache() + "/live/models-v2/" + model + ".glb"

func material_path(model: String) -> String:
	return MapperPaths.cache() + "/live/models-v3/" + model + ".glb"

func queue_definition(model: String, path: String) -> void:
	if is_importing(model) or failures.has(model): return
	if definitions.has(model):
		var source := str(definitions[model].get("source", ""))
		if source == path or source == material_path(model): return
	var native = path.trim_suffix(".glb") + ".res"
	if FileAccess.file_exists(native):
		native_pending.append({"model": model, "path": native})
	elif (first_visible_ms < 0 and native_pending.is_empty() and native_requests.is_empty()
			and (early_imports.has(model) or early_imports.size() < EARLY_IMPORT_LIMIT) and FileAccess.file_exists(path)):
		early_imports[model] = true
		pending.append(model)
	elif compiler_ok and not compiler_failed.has(path):
		compilation_wait[model] = native
	elif FileAccess.file_exists(path):
		pending.append(model)

func refresh_compiled() -> void:
	if compilation_wait.is_empty(): return
	var error_file := control_dir + "/compile-errors.json"
	if FileAccess.file_exists(error_file):
		var value = JSON.parse_string(FileAccess.get_file_as_string(error_file))
		if value is Dictionary: compiler_failed = value
	for model in compilation_wait.keys():
		var native = compilation_wait[model]
		if FileAccess.file_exists(native):
			native_pending.append({"model": model, "path": native})
		elif not compiler_ok or compiler_failed.has(str(native).trim_suffix(".res") + ".glb"):
			pending.append(model)
		else: continue
		compilation_wait.erase(model)

func add_edit_placements(next: Dictionary, eye: Vector3) -> void:
	if compare_original: return
	for model in edits_by_model:
		var additional := []
		for id in edits_by_model[model]:
			var edit: Dictionary = edits_by_model[model][id]
			if edit.hidden or edit.removed: continue
			var pose := EDIT.effective_transform(edit)
			if Vector2(pose.origin.x - eye.x, pose.origin.z - eye.z).length() < radius + STRUCTURE_MARGIN:
				additional.append(id)
		if additional.is_empty(): continue
		if not next.has(model):
			var path := live_path(str(model))
			if not definitions.has(model) and not FileAccess.file_exists(path): continue
			next[model] = {"path": path, "transforms": [], "signature": 0}
		next[model].additional = additional
		next[model].signature = hash([next[model].signature, additional])

func set_edits(source: Dictionary, layers: Dictionary, original: bool, areas := []) -> void:
	var filtered := {}
	var by_model := {}
	for id in source:
		var edit: Dictionary = source[id]
		if not EDIT.active(edit, layers): continue
		filtered[id] = edit.duplicate(true)
		if not by_model.has(edit.model): by_model[edit.model] = {}
		by_model[edit.model][id] = filtered[id]
	var affected := {}
	for model in edits_by_model:
		if edits_by_model[model] != by_model.get(model, {}) or original != compare_original: affected[model] = true
	for model in by_model:
		if not edits_by_model.has(model): affected[model] = true
	var shown_plots := [] if original else areas.duplicate(true)
	if shown_plots != plots:
		var boxes := (plots + shown_plots).map(func(plot): return MapperPlot.world_box(plot))
		for model in groups:
			var bounds: AABB = groups[model].get_meta("bounds", AABB())
			if groups[model].get_meta("plot_hidden", false) or boxes.any(func(box): return box.intersects(bounds)): affected[model] = true
		plots = shown_plots
	edits = filtered
	edits_by_model = by_model
	compare_original = original
	for model in affected: invalidate_model(model)
	if not affected.is_empty():
		last_snapshot = ""
		if not control_dir.is_empty() and FileAccess.file_exists(control_dir + "/snapshot.json"):
			read_snapshot()

func invalidate_model(model: String) -> void:
	if groups.has(model): drop_group(model)
	mount_pending = true
	lod_dirty = true

func drop_group(model: String) -> void:
	var group: Node3D = groups[model]
	for id in group.get_meta("world_records", {}): world_records.erase(id)
	# Deactivate immediately so the old collision cannot be picked while the new group mounts.
	group.hide()
	group.queue_free()
	groups.erase(model)

func remember_surroundings(records: Dictionary, edits: Dictionary) -> void:
	for id in edits:
		if not records.has(id) or records[id].get("relocated", false): continue
		var at: Vector3 = MapperWorldEdit.unpack_transform(records[id].base.origin).origin
		for other in records.values():
			if other.get("relocated", false): continue
			if at.distance_to(MapperWorldEdit.unpack_transform(other.base.origin).origin) <= MapperRuntimeExport.DEFAULT_RADIUS:
				edit_surroundings[other.id] = {"id": other.id, "base": other.base}

# What the export checks: it does not depend on where the camera is.
func export_records() -> Dictionary:
	var known := world_records.duplicate()
	known.merge(edit_surroundings, true)
	return known

func mount_model(model: String) -> void:
	if not wanted.has(model): return
	var model_edits: Dictionary = {} if compare_original else edits_by_model.get(model, {})
	var holder := INSTANCES.mount_group(model, wanted[model], definitions[model].parts, model_edits, resolve_edit_parts, plots)
	add_child(holder)
	groups[model] = holder
	world_records.merge(holder.get_meta("world_records", {}), true)
	remember_surroundings(holder.get_meta("world_records", {}), model_edits)
	lru.erase(model)
	lru.append(model)
	if first_visible_ms < 0: first_visible_ms = Time.get_ticks_msec() - request_started
	message = MapperI18n.text("Détail automatique : %d / %d modèles prêts") % [groups.size(), total]
	lod_dirty = true
	changed.emit()

func set_replacement(model: String, scene: PackedScene) -> void:
	if scene == null or replacements.has(model): return
	var instance := scene.instantiate()
	var parts := []
	gather_replacement(instance, Transform3D.IDENTITY, parts)
	instance.free()
	if parts.is_empty(): return
	replacements[model] = parts
	for id in edits:
		if edits[id].replacement == model: invalidate_model(edits[id].model)

func gather_replacement(node: Node, xf: Transform3D, parts: Array) -> void:
	if node is Node3D: xf *= node.transform
	if node is MeshInstance3D and node.mesh != null:
		var shape = node.mesh.create_trimesh_shape()
		if shape != null: shape.backface_collision = true
		parts.append({"mesh": node.mesh, "xf": xf, "shape": shape})
	for child in node.get_children(): gather_replacement(child, xf, parts)

func resolve_edit_parts(id: String, edit: Dictionary, base: Array) -> Array:
	if edit.replacement != "": return replacements.get(edit.replacement, base)
	if edit.cuts.is_empty(): return base
	var key := request_geometry(id, edit, base)
	return geometry_cache.get(key, {}).get("parts", base)

func request_geometry(id: String, edit: Dictionary, parts: Array) -> String:
	var source := str(definitions.get(str(edit.model), {}).get("source", ""))
	var key := id + "/" + JSON.stringify([edit.cuts, source]).sha256_text()
	if not geometry_cache.has(key) and not geometry_jobs.has(key) and geometry_current != key:
		geometry_jobs[key] = {"parts": parts, "cuts": edit.cuts.duplicate(true)}
	return key

func poll_geometry() -> void:
	if geometry_thread != null and not geometry_thread.is_alive():
		var result: Dictionary = geometry_thread.wait_to_finish()
		geometry_thread = null
		if geometry_cache.size() >= 32: geometry_cache.erase(geometry_cache.keys()[0])
		geometry_cache[geometry_current] = result
		if not stopping:
			var id := geometry_current.get_slice("/", 0) + "/" + geometry_current.get_slice("/", 1)
			if edits.has(id): invalidate_model(str(edits[id].model))
			geometry_finished.emit(geometry_current, result)
		geometry_current = ""
	if geometry_thread == null and not stopping and not geometry_jobs.is_empty():
		var key: String = geometry_jobs.keys()[0]
		var job: Dictionary = geometry_jobs[key]
		geometry_jobs.erase(key)
		geometry_thread = Thread.new()
		var err = geometry_thread.start(MapperWorldCut.build.bind(job.parts, job.cuts))
		if err == OK:
			geometry_current = key
		else:
			geometry_thread = null
			geometry_finished.emit(key, {"error": error_string(err)})

func pick_instance(from: Vector3, direction: Vector3) -> Dictionary:
	if not visible or camera == null: return {}
	var query := PhysicsRayQueryParameters3D.create(from, from + direction * 2000.0, 3)
	query.hit_back_faces = true
	var excluded: Array[RID] = []
	for attempt in 16:
		query.exclude = excluded
		var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty(): return {}
		var body = hit.collider
		if not body.is_visible_in_tree() or body.get_meta("map_kind", "") == "terrain":
			excluded.append(hit.rid)
			continue
		if body.get_meta("map_kind", "") != "live": return {}
		var owner = body.shape_owner_get_owner(body.shape_find_owner(hit.shape))
		if owner == null: return {}
		var id: String = owner.get_meta("world_id", "")
		if not world_records.has(id): return {}
		hit.world_id = id
		return hit
	return {}

func trim() -> void:
	# Active models still serve the current view. Spend the retention budget only on
	# inactive definitions, newest first, so a short trip back can reuse RAM.
	var bytes_left := int(budget_mb * 1048576)
	var count_left := 192
	for i in range(lru.size() - 1, -1, -1):
		var model = lru[i]
		if wanted.has(model) or groups.has(model): continue
		var bytes := int(definitions[model].bytes)
		if bytes <= bytes_left and count_left > 0:
			bytes_left -= bytes
			count_left -= 1
			continue
		used_bytes -= bytes
		definitions.erase(model)
		lru.remove_at(i)

func update_footprints() -> void:
	if context == null: return
	var complete = geometry_ready and not wanted.is_empty()
	for model in wanted:
		if not groups.has(model) and not failures.has(model): complete = false; break
	if complete or (geometry_ready and wanted.is_empty()):
		for model in groups.keys():
			if not wanted.has(model):
				drop_group(model)
		context.live_centre = last_request
		context.live_radius = radius * 0.85 if complete else 0.0
	var boxes = []
	for group in groups.values(): boxes.append_array(group.get_meta("footprints", []))
	context.live_footprints = boxes
	# Keep the already resolved area clear while the next area is being prepared.
	context.update_lod()
	trim()

func status() -> String:
	if not enabled: return MapperI18n.text("Détail automatique désactivé")
	if pid < 0: return message
	var shown = 0
	for model in wanted:
		if groups.has(model): shown += 1
	var mode := MapperI18n.text(" · aperçu en déplacement") if requested_fast_travel else (MapperI18n.text(" · limite %d") % model_limit if available_models > total else "")
	return MapperI18n.text("HD auto %d/%d · à préparer %d") % [shown, total, remaining + compilation_wait.size()] + mode

func begin_shutdown() -> void:
	stopping = true
	MapperDocument.write_atomic(control_dir + "/stop", "stop")
	pending.clear()
	native_pending.clear()
	compilation_wait.clear()
	geometry_jobs.clear()

func _exit_tree() -> void:
	if geometry_thread != null: geometry_thread.wait_to_finish()
	for job in workers: job.thread.wait_to_finish()


func share_textures(file: String, state: GLTFState) -> void:
	var json = state.get_json()
	var images = state.get_images()
	var originals = {}
	var source = FileAccess.open(file, FileAccess.READ)
	if source == null: return
	source.seek(12)
	var bin_start = 28 + source.get_32()
	for i in images.size():
		if images[i] == null: continue
		var key := MAP_SURFACE.texture_digest(source, json, i, bin_start)
		if key.is_empty(): continue
		texture_mutex.lock()
		var shared = texture_pool[key].get_ref() if texture_pool.has(key) else null
		if shared == null:
			shared = images[i]
			texture_pool[key] = weakref(shared)
		texture_mutex.unlock()
		originals[images[i].get_instance_id()] = shared
		images[i] = shared
	state.set_images(images)
	for mat in state.get_materials():
		if not mat is BaseMaterial3D: continue
		for property in mat.get_property_list():
			if not str(property.name).ends_with("_texture"): continue
			var texture = mat.get(str(property.name))
			if texture is Texture2D and originals.has(texture.get_instance_id()):
				mat.set(str(property.name), originals[texture.get_instance_id()])

func release_graphics() -> void:
	for group in groups.values(): group.queue_free()
	groups.clear()
	world_records.clear()
	geometry_cache.clear()
	replacements.clear()
	definitions.clear()
	texture_pool.clear()
	lru.clear()

func calibrate_missing_materials(parts: Array) -> void:
	# A missing RAGE albedo is a neutral editing surface, not an overexposed white plate.
	for part in parts:
		for i in part.mesh.get_surface_count():
			var mat = part.mesh.surface_get_material(i)
			if not mat is BaseMaterial3D or mat.albedo_texture != null: continue
			var c = mat.albedo_color
			if c.r > 0.65 and absf(c.r - c.g) < 0.02 and absf(c.r - c.b) < 0.02:
				mat.albedo_color = Color(0.45, 0.46, 0.47, c.a)

func finish_native_requests() -> void:
	for model in native_requests.keys():
		var file = str(native_requests[model])
		var state = ResourceLoader.load_threaded_get_status(file)
		if state == ResourceLoader.THREAD_LOAD_IN_PROGRESS: continue
		native_requests.erase(model)
		lod_dirty = true
		if state != ResourceLoader.THREAD_LOAD_LOADED:
			if wanted.has(model) and not stopping: pending.append(model)
			continue
		var resource = ResourceLoader.load_threaded_get(file)
		if not resource is MapperWorldModel:
			if wanted.has(model) and not stopping: pending.append(model)
			continue
		calibrate_missing_materials(resource.parts)
		store_definition(model, file.trim_suffix(".res") + ".glb", {"parts": resource.parts, "bytes": resource.bytes_estimated})

func store_definition(model: String, source: String, data: Dictionary) -> void:
	var previous: Dictionary = definitions.get(model, {})
	if previous.get("source") == material_path(model) and source != material_path(model): return
	if not previous.is_empty():
		used_bytes -= int(previous.bytes)
		if groups.has(model): drop_group(model)
	data.source = source
	definitions[model] = data
	used_bytes += int(data.bytes)
	lru.erase(model)
	lru.append(model)
	mount_pending = true
	lod_dirty = true
	if not stopping and wanted.has(model) and str(wanted[model].path) != source:
		queue_definition(model, str(wanted[model].path))
