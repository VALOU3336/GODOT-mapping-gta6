class_name MapperWorldStream
extends Node3D

signal changed
var tiles: Array = []
var resource_bytes: Dictionary = {}
var loaded: Dictionary = {}
var errors: Dictionary = {}
var desired: Array = []
var camera: Camera3D
var worker: Thread
var current: Dictionary = {}
var elapsed := 1.0
var last_camera := Vector3.INF
var collision_cache: Dictionary = {}
var radius := 1800.0
var budget_mb := 512.0
var active := true
var stopping := false
var total_bytes := 0
var last_import_ms := 0
var started := 0
var ready_manifest := false
var timings: Array = []
var live_footprints: Array = []
var live_centre := Vector3.ZERO
var live_radius := 0.0
# Called with a ray before it is cast: detail around the camera builds its collisions late.
var before_ray := Callable()

func _ready() -> void:
	tiles.clear()
	resource_bytes.clear()
	var folder = MapperPaths.cache() + "/world"
	if FileAccess.file_exists(folder + "/native/manifest.json"): folder += "/native"
	read_manifest(folder, "far", "")
	var region_file = MapperPaths.cache() + "/regions.json"
	if FileAccess.file_exists(region_file):
		var regions = JSON.parse_string(FileAccess.get_file_as_string(region_file))
		if regions is Array:
			for region in regions:
				var dir = str(region.path)
				if FileAccess.file_exists(dir + "/native/manifest.json"): dir += "/native"
				read_manifest(dir, "hd", str(region.id) + ":")
	ready_manifest = not tiles.is_empty()

func read_manifest(folder: String, kind: String, prefix: String) -> void:
	var file = folder + "/manifest.json"
	if not FileAccess.file_exists(file): return
	var j = JSON.parse_string(FileAccess.get_file_as_string(file))
	if not j is Dictionary or j.get("version", 0) != 2: return
	resource_bytes.merge(j.get("resource_bytes", {}))
	for t in j.get("tiles", []):
		t["id"] = prefix + str(t.id)
		t["path"] = folder + "/" + str(t.file)
		t["kind"] = kind
		tiles.append(t)

func distance_to_tile(t: Dictionary, p: Vector3) -> float:
	var gp = Vector3(p.x, -p.z, p.y)
	var lo = Vector3(float(t.min[0]), float(t.min[1]), float(t.min[2]))
	var hi = Vector3(float(t.max[0]), float(t.max[1]), float(t.max[2]))
	var q = gp.clamp(lo, hi)
	# Vertical distance must not evict the ground when viewing from above.
	return Vector2(gp.x - q.x, gp.y - q.y).length()

func refresh() -> void:
	if camera == null: return
	last_camera = camera.global_position
	var ranked = []
	for t in tiles:
		var dist = distance_to_tile(t, camera.global_position)
		if t.kind == "hd" and (dist > 140 or camera.position.y >= 600): continue
		if dist < radius: ranked.append({"tile": t, "distance": dist - (300.0 if t.kind == "hd" else 0.0)})
	ranked.sort_custom(func(a, b): return a.distance < b.distance)
	desired.clear()
	var used := 0
	var resources = {}
	var hd_used = 0
	for r in ranked:
		var bytes = int(r.tile.bytes)
		for dependency in r.tile.get("resources", []):
			if not resources.has(dependency): bytes += int(resource_bytes.get(dependency, 0))
		if r.tile.kind == "hd" and hd_used + bytes > budget_mb * 0.75 * 1048576.0: continue
		if used + bytes > budget_mb * 1048576.0 and not desired.is_empty(): continue
		desired.append(str(r.tile.id))
		used += bytes
		if r.tile.kind == "hd": hd_used += bytes
		for dependency in r.tile.get("resources", []): resources[dependency] = true
	# Give the nearest far sector first so navigation always has its context.
	for r in ranked:
		if r.tile.kind == "far" and str(r.tile.id) in desired:
			desired.erase(str(r.tile.id))
			desired.push_front(str(r.tile.id))
			break
	for id in loaded.keys():
		if id not in desired:
			total_bytes -= int(loaded[id].bytes)
			loaded[id].node.queue_free()
			loaded.erase(id)
	update_lod()
	changed.emit()

func _process(dt: float) -> void:
	visible = active
	elapsed += dt
	if elapsed > 0.5 and active and not stopping:
		elapsed = 0.0
		if not last_camera.is_finite() or camera.global_position.distance_to(last_camera) > 24: refresh()
	if worker != null and not worker.is_alive():
		var state = worker.wait_to_finish()
		worker = null
		var id = str(current.id)
		var mount_start = Time.get_ticks_usec()
		if state is Node3D and id in desired:
			var sample = state.get_meta("load_profile", {})
			sample["id"] = id
			sample["kind"] = current.kind
			timings.append(sample)
			var node = state
			if node != null:
				if current.kind == "far": configure_far(node)
				add_child(node) # Native sectors already use Godot coordinates
				loaded[id] = {"node": node, "bytes": int(current.bytes), "kind": current.kind}
				total_bytes += int(current.bytes)
		elif state is Node3D:
			state.free()
		else:
			errors[id] = true
		if not timings.is_empty(): timings.back()["mount_ms"] = (Time.get_ticks_usec() - mount_start) / 1000.0
		last_import_ms = Time.get_ticks_msec() - started
		current = {}
		update_lod()
		changed.emit()
	if worker == null and active and not stopping:
		for id in desired:
			if loaded.has(id) or errors.has(id): continue
			for t in tiles:
				if str(t.id) == id:
					current = t
					started = Time.get_ticks_msec()
					worker = Thread.new()
					worker.start(_read.bind(str(t.path), str(t.kind)))
					return

func _read(path: String, kind: String):
	var profile = {}
	var begin = Time.get_ticks_usec()
	var node: Node3D
	if path.ends_with(".scn"):
		var packed = ResourceLoader.load(path)
		if not packed is PackedScene: return null
		profile["load_ms"] = (Time.get_ticks_usec() - begin) / 1000.0
		begin = Time.get_ticks_usec()
		node = packed.instantiate()
		profile["instantiate_ms"] = (Time.get_ticks_usec() - begin) / 1000.0
	else:
		var doc = GLTFDocument.new()
		var state = GLTFState.new()
		if doc.append_from_file(path, state) != OK: return null
		node = doc.generate_scene(state)
	begin = Time.get_ticks_usec()
	if node != null:
		_add_colliders(node, kind)
		profile["collisions_ms"] = (Time.get_ticks_usec() - begin) / 1000.0
		node.set_meta("load_profile", profile)
	return node

func _add_colliders(node: Node, kind: String) -> void:
	if kind == "far": return # Coarse stand-ins are not accurate editing surfaces.
	for mi in _meshes(node):
		if mi.mesh == null: continue
		var key = mi.mesh.resource_path if not mi.mesh.resource_path.is_empty() else str(mi.mesh.get_instance_id())
		var shape = collision_cache.get(key)
		if shape == null:
			var collision_file = mi.mesh.resource_path.trim_suffix(".res") + ".collision.res"
			if FileAccess.file_exists(collision_file): shape = ResourceLoader.load(collision_file)
			else: shape = mi.mesh.create_trimesh_shape()
			if shape == null: continue
			if collision_cache.size() >= 256: collision_cache.erase(collision_cache.keys()[0])
			collision_cache[key] = shape
		shape.backface_collision = true
		var body = StaticBody3D.new()
		body.set_meta("map_kind", kind)
		body.collision_layer = 2
		body.collision_mask = 0
		var collision = CollisionShape3D.new()
		collision.shape = shape
		body.add_child(collision)
		mi.add_child(body)

func status() -> String:
	if not ready_manifest: return MapperI18n.text("Carte non préparée")
	var hd = 0
	for id in loaded:
		if ":" in str(id): hd += 1
	return MapperI18n.text("%d / %d secteurs · %d détaillés · %d erreur(s)") % [loaded.size(), desired.size(), hd, errors.size()]

func _exit_tree() -> void:
	if worker != null: worker.wait_to_finish()


# Physics builds triangle acceleration in the background import thread.
func pick_surface(from: Vector3, direction: Vector3, distance := 40000.0, ignore: Array[RID] = [], exact := true):
	if not active or camera == null: return null
	if exact and before_ray.is_valid(): before_ray.call(from, direction, distance)
	var query = PhysicsRayQueryParameters3D.create(from, from + direction * distance, 2)
	query.hit_back_faces = true
	query.hit_from_inside = true
	var excluded: Array[RID] = ignore.duplicate()
	for i in 32:
		query.exclude = excluded
		var hit = camera.get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty(): return null
		if not hit.collider.is_visible_in_tree():
			excluded.append(hit.collider.get_rid())
			continue
		if hit.collider.get_meta("map_kind", "") == "far" and in_detail(hit.position):
			excluded.append(hit.collider.get_rid())
		else: return hit.position
	return null

func _meshes(node: Node) -> Array:
	var result = []
	if node is MeshInstance3D: result.append(node)
	for child in node.get_children(): result.append_array(_meshes(child))
	return result

var lod_materials: Dictionary = {}
var hd_cells: Array[Vector4] = []
var lod_shader: Shader

func configure_far(node: Node) -> void:
	if lod_shader == null: lod_shader = load("res://scripts/far_context.gdshader")
	var keys = {}
	for mi in _meshes(node):
		if mi.mesh == null: continue
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for i in mi.mesh.get_surface_count():
			var original = mi.mesh.surface_get_material(i)
			if not original is BaseMaterial3D: continue
			var key = original.resource_path if not original.resource_path.is_empty() else str(original.get_instance_id())
			if not lod_materials.has(key):
				var material = ShaderMaterial.new()
				material.shader = lod_shader
				material.set_shader_parameter("base_color", original.albedo_color)
				if original.albedo_texture != null:
					material.set_shader_parameter("has_texture", true)
					material.set_shader_parameter("albedo_map", original.albedo_texture)
				lod_materials[key] = material
			mi.set_surface_override_material(i, lod_materials[key])
			keys[key] = true
	node.set_meta("lod_keys", keys.keys())

func update_lod() -> void:
	hd_cells.clear()
	var footprints = []
	for box in live_footprints: footprints.append({"box": box, "area": box.size.x * box.size.z})
	for item in loaded.values():
		if item.kind != "hd": continue
		for mi in _meshes(item.node):
			var box = mi.global_transform * mi.get_aabb()
			# Flat surfaces (roads, ground, roofs) define where real detail replaces the distant mesh.
			if box.size.y <= 5 and box.size.x >= 5 and box.size.z >= 5:
				footprints.append({"box": box, "area": box.size.x * box.size.z})
	footprints.sort_custom(func(a, b): return a.area > b.area)
	for entry in footprints:
		var b: AABB = entry.box
		hd_cells.append(Vector4(b.position.x, b.position.z, b.end.x, b.end.z))
		if hd_cells.size() == 64: break
	var active_keys = {}
	for item in loaded.values():
		for key in item.node.get_meta("lod_keys", []): active_keys[key] = true
	for key in lod_materials.keys():
		if not active_keys.has(key): lod_materials.erase(key)
	for item in loaded.values():
		if item.kind == "hd": item.node.visible = live_radius <= 0
	var coverage := Vector4.ZERO
	if not hd_cells.is_empty():
		coverage = hd_cells[0]
		for b in hd_cells:
			coverage = Vector4(minf(coverage.x, b.x), minf(coverage.y, b.y), maxf(coverage.z, b.z), maxf(coverage.w, b.w))
	var boxes = PackedVector4Array(hd_cells)
	boxes.resize(64)
	for mat in lod_materials.values():
		mat.set_shader_parameter("live_centre", live_centre)
		mat.set_shader_parameter("live_radius", live_radius)
		mat.set_shader_parameter("hd_coverage", coverage)
		mat.set_shader_parameter("hd_count", hd_cells.size())
		mat.set_shader_parameter("hd_cells", boxes)

func in_detail(point: Vector3) -> bool:
	for b in hd_cells:
		if point.x >= b.x and point.z >= b.y and point.x <= b.z and point.z <= b.w: return true
	return false
