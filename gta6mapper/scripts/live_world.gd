class_name MapperLiveWorld
extends Node3D
# Direct local world streaming. Model data stays reusable between camera positions.
signal changed
signal geometry_finished(key: String, result: Dictionary)
const EDIT = preload("res://scripts/world_edit.gd")
const INSTANCES = preload("res://scripts/world_instances.gd")
const PROVIDER := "/tools/mapper-stream-8.exe"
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
var control_dir := ""
var seq := 0
var last_request := Vector3.INF
var request_clock := 1.0
var poll_clock := 0.0
var library_seq := 0
# What the library and the terrain have asked the provider for so far.
var library_request := {"models": []}
# Digests of grounds the project paints with whose picture is gone. The provider writes them again
# when their area is shown: it is told which grounds are in sight.
var lost_grounds: Array = []
var sought := {}
var sought_for: Array = []
var last_snapshot := ""
var shown_answer := []
var selection_packet := {}
var last_camera_position := Vector3.INF
var travel_velocity := Vector3.ZERO
var fast_travel := false
var requested_fast_travel := false
var heartbeat := 30.0
var process_clock := 0.0
var wanted: Dictionary = {}
var definitions: Dictionary = {}
var groups: Dictionary = {}
var failures: Dictionary = {}
# Models are read by a few threads: what the view needs first, then the next streets.
var loaders: Array[Thread] = []
var load_signal := Semaphore.new()
var load_mutex := Mutex.new()
var load_queue: Array = []
var loaded_models: Array = []
var loading: Dictionary = {}
var ahead: Array = []
# Models come over a line to the provider. Through files only where something forbids that line.
var by_files := false
var line_refused := false
var line_lost := false
const MOUNT_BUDGET_USEC := 4000
const SOLID_BUDGET_USEC := 1500
const RELEASE_BUDGET_USEC := 1500
const LOAD_BUDGET_USEC := 3000
var lod_dirty := false
var lod_update_clock := 0.1
var mount_pending := false
# Models shown whose collisions are not built yet: they are when a ray needs them, or in quiet moments.
var hollow: Dictionary = {}
var stopping := false
var remaining := 0
var total := 0
var message := ""
var native_ready := false
var geometry_ready := false
var used_bytes := 0
var spare_checked := 0
var released := false
# Kept for the models around the view that are not shown.
var budget_mb := 384.0
var lru: Array = []
var first_visible_ms := -1
var request_started := 0

func _ready() -> void:
	control_dir = MapperPaths.cache() + "/live/session_" + str(OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(control_dir)
	for file in ["stop", "alive", "request.json", "selection.json", "snapshot.json", "library.json", "library-models.json", "provider.json", "error.txt"]:
		if FileAccess.file_exists(control_dir + "/" + file): DirAccess.remove_absolute(control_dir + "/" + file)
	var cfg = ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		enabled = bool(cfg.get_value("live", "enabled", true))
		var saved_radius := float(cfg.get_value("live", "radius", DEFAULT_RADIUS))
		if not cfg.has_section_key("live", "radius_profile") and is_equal_approx(saved_radius, 85.0):
			saved_radius = DEFAULT_RADIUS
		radius = clampf(saved_radius, 18.0, 100.0)
		model_limit = int(cfg.get_value("live", "model_limit", 512))
	if context != null: context.before_ray = make_solid_on
	for i in clampi(OS.get_processor_count() / 3, 2, 6):
		var thread := Thread.new()
		if thread.start(load_models) == OK: loaders.append(thread)
	start_provider()

func start_provider() -> void:
	if not enabled or (pid >= 0 and OS.is_process_running(pid)): return
	pid = -1
	var game := MapperPaths.game()
	if game.is_empty() or not FileAccess.file_exists(game.path_join("levels.rpf")):
		message = MapperI18n.text("Choisis le dossier du jeu dans les Paramètres")
		return
	var exe := MapperPaths.root() + PROVIDER
	if not FileAccess.file_exists(exe):
		message = MapperI18n.text("Fournisseur de détail absent")
		return
	for file in ["request.json", "selection.json", "snapshot.json", "library.json", "library-models.json", "provider.json", "error.txt"]:
		if FileAccess.file_exists(control_dir + "/" + file): DirAccess.remove_absolute(control_dir + "/" + file)
	last_request = Vector3.INF
	last_snapshot = ""
	line_refused = false
	sought_for = []
	selection_packet.clear()
	MapperDocument.write_atomic(control_dir + "/alive", "active")
	pid = OS.create_process(exe, [game, control_dir, str(OS.get_process_id())] + (["files"] if by_files else []), false)
	if pid < 0:
		message = MapperI18n.text("Impossible de lancer le fournisseur de détail")
		return
	message = MapperI18n.text("Démarrage du détail autour de la caméra")

# Models the library needs, by name. The provider puts them before everything else.
func prepare_models(names: Array) -> bool:
	if not enabled or pid < 0 or not FileAccess.file_exists(control_dir + "/provider.json"): return false
	library_request.models = names
	return tell_library()

# One file for all of it: a message the provider has not read yet stays in the next one.
func tell_library(also := {}) -> bool:
	library_seq += 1
	var message := library_request.merged(also)
	message.seq = library_seq
	return MapperDocument.write_atomic(control_dir + "/library.json", JSON.stringify(message)) == OK

func seek_grounds() -> void:
	if lost_grounds.is_empty() or not native_ready: return
	var known := sought.size()
	for model in groups:
		for part in definitions.get(model, {}).get("parts", []):
			for i in part.mesh.get_surface_count():
				var material: Material = part.mesh.surface_get_material(i)
				if material != null and material.has_meta("terrain_atlas"): sought[str(material.get_meta("terrain_atlas"))] = true
	if sought.size() == known and sought_for == lost_grounds: return
	sought_for = lost_grounds.duplicate()
	library_request.sought = {"grounds": sought.keys(), "digests": sought_for}
	tell_library()

# The provider writes the pictures of these grounds, which projects name by their digest. Those digests.
func ground_digests(names: Array) -> Array:
	if names.is_empty() or not enabled or pid < 0 or not tell_library({"grounds": names}): return []
	var file := control_dir + "/library-models.json"
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 4000:
		OS.delay_msec(5)
		var told = JSON.parse_string(FileAccess.get_file_as_string(file)) if FileAccess.file_exists(file) else null
		if told is Dictionary and int(told.get("seq", 0)) == library_seq:
			return told.get("grounds", {}).values().filter(func(digest): return digest is String)
	return []

func focal_point() -> Vector3:
	var position := camera.global_position
	# Keep ground-level editing centred on the camera. A high camera can target the
	# ground it looks at without shifting the focus when working next to a wall.
	var direction = -camera.global_basis.z
	if context != null and direction.y < -0.3 and position.y > 28.0:
		# What is not solid yet is not worth a pause here: this only refines where to look.
		var actual_ground = context.pick_surface(position, direction, 240.0, [], false)
		if actual_ground is Vector3 and position.y - actual_ground.y > 28.0 and position.distance_to(actual_ground) < 240.0:
			return actual_ground
	var ground = Plane(Vector3.UP, 4.0).intersects_ray(camera.global_position, direction)
	if ground is Vector3 and position.y > 80.0 and direction.y < -0.35 and position.distance_to(ground) < 240.0:
		return ground
	return position

func request_at(point: Vector3, force := false) -> void:
	if not enabled or pid < 0: return
	var preview := fast_travel and not force
	if not force and last_request.is_finite() and point.distance_to(last_request) < radius * 0.25 and preview == requested_fast_travel: return
	var next_seq := seq + 1
	var limit := mini(model_limit, 192) if preview else model_limit
	var payload := {"seq": next_seq, "eye": [point.x, -point.z, point.y], "radius": radius, "max_models": limit, "preview": preview}
	var velocity := Vector3(travel_velocity.x, 0.0, travel_velocity.z)
	if not force and velocity.length_squared() > 9.0:
		var next := point + (velocity * 1.5).limit_length(radius * 1.8)
		payload.ahead = [next.x, -next.z, next.y]
	if MapperDocument.write_atomic(control_dir + "/request.json", JSON.stringify(payload)) != OK: return
	seq = next_seq
	requested_fast_travel = preview
	last_request = point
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
	finish_loads()
	if stopping: return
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
		if context != null and context.live_radius > 0:
			context.live_radius = 0
			context.update_lod()
		return
	request_clock += dt
	poll_clock += dt
	process_clock += dt
	lod_update_clock += dt
	if process_clock > 0.5:
		process_clock = 0.0
		if released:
			released = false
			MapperModelFile.trim()
		if pid >= 0: seek_grounds()
		if line_lost and pid >= 0:
			line_lost = false
			if line_refused and not by_files and OS.is_process_running(pid):
				by_files = true
				OS.kill(pid)
				pid = -1
				start_provider()
			else: queue_models()
		if pid >= 0 and not OS.is_process_running(pid):
			var error_file := control_dir + "/error.txt"
			message = FileAccess.get_file_as_string(error_file).left(180) if FileAccess.file_exists(error_file) else MapperI18n.text("Fournisseur de détail arrêté")
			if "search index" in message:
				message = MapperI18n.text("Détail en attente · prépare la carte depuis l’accueil")
			pid = -1
			changed.emit()
			return
	if request_clock > 0.1:
		request_clock = 0
		request_at(focal_point())
	if poll_clock > 0.03:
		poll_clock = 0
		read_snapshot()
	if mount_pending: mount_ready()
	elif not hollow.is_empty() and native_ready and loading.is_empty() and speed_sq < 1.0: make_solid()
	release_spare()
	if lod_dirty and (lod_update_clock >= 0.15 or (native_ready and not importing() and not mount_pending)):
		lod_dirty = false
		lod_update_clock = 0.0
		update_footprints()

# Shows what is loaded, nearest first, within the time a frame can give.
func mount_ready() -> void:
	var start := Time.get_ticks_usec()
	mount_pending = false
	for model in wanted:
		if not definitions.has(model): continue
		if groups.has(model) and int(groups[model].get_meta("signature", 0)) == int(wanted[model].signature): continue
		if Time.get_ticks_usec() - start >= MOUNT_BUDGET_USEC:
			mount_pending = true
			return
		mount_model(model)

# --- reading models

func load_models() -> void:
	var link := MapperModelLink.new(control_dir + "/provider.json")
	while true:
		load_signal.wait()
		load_mutex.lock()
		var model := str(load_queue.pop_front()) if not load_queue.is_empty() else ""
		load_mutex.unlock()
		if stopping: return
		if model.is_empty(): continue
		var data := MapperModelFile.read(MapperModelFile.path(model)) if by_files else MapperModelFile.read(model + MapperModelFile.EXTENSION, link)
		load_mutex.lock()
		loaded_models.append([model, data])
		if link.refused: line_refused = true
		load_mutex.unlock()

func queue_models() -> void:
	load_mutex.lock()
	for model in load_queue: loading.erase(model)
	load_queue = []
	load_mutex.unlock()
	var queue := []
	for model in wanted:
		if not definitions.has(model) and not failures.has(model) and not loading.has(model): queue.append(model)
	var room := int(budget_mb * 1048576.0) - inactive_bytes()
	for model in ahead:
		if room <= 0: break
		if definitions.has(model) or failures.has(model) or loading.has(model): continue
		queue.append(model)
		room -= 1048576
	for model in queue: loading[model] = true
	load_mutex.lock()
	load_queue = queue.duplicate()
	load_mutex.unlock()
	for model in queue: load_signal.post()

func finish_loads() -> void:
	load_mutex.lock()
	var done := loaded_models
	loaded_models = []
	load_mutex.unlock()
	var start := Time.get_ticks_usec()
	for i in done.size():
		var model: String = done[i][0]
		loading.erase(model)
		if stopping: continue
		if done[i][1].has("parts"): store_definition(model, done[i][1])
		elif done[i][1].has("lost"): line_lost = true
		elif not by_files: failures[model] = true
		elif FileAccess.file_exists(MapperModelFile.path(model)):
			# Damaged: the provider makes it again next time.
			failures[model] = true
			DirAccess.remove_absolute(MapperModelFile.path(model))
		if Time.get_ticks_usec() - start > LOAD_BUDGET_USEC:
			for rest in done.slice(i + 1): loading[rest[0]] = true
			load_mutex.lock()
			loaded_models = done.slice(i + 1) + loaded_models
			load_mutex.unlock()
			return

func importing() -> bool:
	if geometry_thread != null: return true
	for model in loading: if stopping or wanted.has(model): return true
	return false

func inactive_bytes() -> int:
	var bytes := 0
	for model in definitions: if not wanted.has(model) and not groups.has(model): bytes += int(definitions[model].bytes)
	return bytes

func read_snapshot() -> void:
	var file := control_dir + "/snapshot.json"
	if not FileAccess.file_exists(file): return
	var packet := FileAccess.get_file_as_string(file)
	if packet.is_empty() or packet == last_snapshot: return
	var data = JSON.parse_string(packet)
	if not data is Dictionary or not data.get("ready") is Array: return
	ahead = data.get("ahead", [])
	var answer := [int(data.seq), int(data.get("revision", 0))]
	if [int(selection_packet.get("seq", -1)), int(selection_packet.get("revision", 0))] != answer:
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(control_dir + "/selection.json"))
		if not parsed is Dictionary or [int(parsed.seq), int(parsed.get("revision", 0))] != answer: return
		selection_packet = parsed
	last_snapshot = packet
	native_ready = data.state == "ready" and int(data.seq) == seq
	if shown_answer == [answer, data.ready]:
		queue_models()
		return
	shown_answer = [answer, data.ready]
	# The camera may have moved on meanwhile: this is still nearer to it than what is shown.
	remaining = int(data.remaining)
	total = int(data.total)
	available_models = int(selection_packet.get("available_models", total))
	var available := {}
	for id in data.ready: available[id] = true
	var next := {}
	for item in selection_packet.instances:
		var model := str(item.model)
		if not available.has(model): continue
		var visual_only := bool(item.get("visual_only", false))
		next[model] = {"poses": item.poses, "signature": hash([item.poses, visual_only]), "label": item.get("label", model), "visual_only": visual_only}
	add_edit_placements(next, eye_of(selection_packet))
	wanted = next
	mount_pending = true
	geometry_ready = data.state == "ready" or available.size() >= total
	queue_models()
	message = MapperI18n.text("Détail automatique : %d / %d modèles prêts") % [groups.size(), total]
	lod_dirty = true
	changed.emit()

static func eye_of(packet: Dictionary) -> Vector3:
	var eye: Array = packet.eye
	return Vector3(float(eye[0]), float(eye[2]), -float(eye[1]))

static func game_transform(array: Array) -> Transform3D:
	var convert = Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
	var basis = Basis(Vector3(float(array[0]), float(array[1]), float(array[2])), Vector3(float(array[4]), float(array[5]), float(array[6])), Vector3(float(array[8]), float(array[9]), float(array[10])))
	return Transform3D(convert * basis * convert.inverse(), convert * Vector3(float(array[12]), float(array[13]), float(array[14])))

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
			if not definitions.has(model) and (failures.has(model) or (by_files and not FileAccess.file_exists(MapperModelFile.path(str(model))))): continue
			next[model] = {"poses": "", "signature": 0}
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
		shown_answer = []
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
	hollow.erase(model)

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
	# The previous instances leave in the same frame: a shared model must not blink as the view moves.
	if groups.has(model): drop_group(model)
	add_child(holder)
	groups[model] = holder
	if holder.has_meta("hollow"): hollow[model] = true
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
	make_solid_on(from, direction, 2000.0)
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

# --- collisions

func make_solid() -> void:
	var start := Time.get_ticks_usec()
	for model in hollow.keys():
		if not INSTANCES.make_solid(groups[model], start + SOLID_BUDGET_USEC): return
		hollow.erase(model)

func make_model_solid(model: String) -> void:
	if not hollow.has(model): return
	INSTANCES.make_solid(groups[model])
	hollow.erase(model)

# A ray must meet what is shown, whether or not its collisions are built yet.
func make_solid_on(from: Vector3, direction: Vector3, distance: float) -> void:
	if not visible: return
	for model in hollow.keys():
		if INSTANCES.crosses(groups[model], from, from + direction * distance): make_model_solid(model)

# Active models still serve the current view. Spend the retention budget only on inactive
# definitions, newest first, so a short trip back can reuse RAM. A few leave at a time.
func release_spare() -> void:
	if used_bytes <= spare_checked: return
	var start := Time.get_ticks_usec()
	var spare := inactive_bytes() - int(budget_mb * 1048576)
	# The next streets go last, the farthest of them first.
	var order := lru.duplicate()
	if spare > 0:
		var next := {}
		for model in ahead: next[model] = true
		order = lru.filter(func(model): return not next.has(model))
		for i in range(ahead.size() - 1, -1, -1): if definitions.has(ahead[i]): order.append(ahead[i])
	for model in order:
		if spare <= 0: break
		if wanted.has(model) or groups.has(model): continue
		if Time.get_ticks_usec() - start > RELEASE_BUDGET_USEC: return
		var bytes := int(definitions[model].bytes)
		spare -= bytes
		used_bytes -= bytes
		definitions.erase(model)
		lru.erase(model)
		released = true
	# Nothing to do until something else is loaded, or the view changes.
	spare_checked = used_bytes

func update_footprints() -> void:
	if context == null: return
	var complete = geometry_ready and not wanted.is_empty()
	for model in wanted:
		if not groups.has(model) and not failures.has(model): complete = false; break
	if complete or (geometry_ready and wanted.is_empty()):
		for model in groups.keys():
			if not wanted.has(model):
				drop_group(model)
		# Around what is shown, which may be a step behind the camera.
		context.live_centre = eye_of(selection_packet) if selection_packet.has("eye") else last_request
		context.live_radius = radius * 0.85 if complete else 0.0
	var boxes = []
	for group in groups.values(): boxes.append_array(group.get_meta("footprints", []))
	context.live_footprints = boxes
	# Keep the already resolved area clear while the next area is being prepared.
	context.update_lod()
	spare_checked = 0

func status() -> String:
	if not enabled: return MapperI18n.text("Détail automatique désactivé")
	if pid < 0: return message
	var shown = 0
	for model in wanted:
		if groups.has(model): shown += 1
	var mode := MapperI18n.text(" · aperçu en déplacement") if requested_fast_travel else (MapperI18n.text(" · limite %d") % model_limit if available_models > total else "")
	return MapperI18n.text("HD auto %d/%d · à préparer %d") % [shown, total, remaining] + mode

func begin_shutdown() -> void:
	stopping = true
	MapperDocument.write_atomic(control_dir + "/stop", "stop")
	geometry_jobs.clear()
	load_mutex.lock()
	for model in load_queue: loading.erase(model)
	load_queue.clear()
	load_mutex.unlock()
	stop_loaders()

func stop_loaders() -> void:
	for thread in loaders: load_signal.post()
	# One may be waiting for an answer: the provider gives it, or ends the line as it stops.
	var start := Time.get_ticks_msec()
	while loaders.any(func(thread): return thread.is_alive()):
		OS.delay_msec(1)
		if pid >= 0 and Time.get_ticks_msec() - start > 3000:
			OS.kill(pid)
			pid = -1
	for thread in loaders: thread.wait_to_finish()
	loaders.clear()
	loading.clear()

func _exit_tree() -> void:
	if geometry_thread != null: geometry_thread.wait_to_finish()
	stopping = true
	stop_loaders()

func release_graphics() -> void:
	for group in groups.values(): group.queue_free()
	groups.clear()
	world_records.clear()
	geometry_cache.clear()
	replacements.clear()
	definitions.clear()
	hollow.clear()
	lru.clear()
	MapperModelFile.trim()

func store_definition(model: String, data: Dictionary) -> void:
	MapperModelFile.dress(data)
	if definitions.has(model): used_bytes -= int(definitions[model].bytes)
	data.source = MapperModelFile.path(model)
	definitions[model] = data
	used_bytes += int(data.bytes)
	lru.erase(model)
	lru.append(model)
	if wanted.has(model):
		mount_pending = true
		lod_dirty = true
