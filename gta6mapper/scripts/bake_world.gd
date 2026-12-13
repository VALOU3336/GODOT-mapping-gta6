extends SceneTree
# Offline native cache: resources are written once and referenced by every spatial tile.
# Usage: --script res://scripts/bake_world.gd -- source.glb output_dir ox oy oz cell
var seen: Dictionary = {}
var out := ""
var resource_seq := 0

func _initialize() -> void:
	if OS.get_cmdline_user_args().size() == 2 and OS.get_cmdline_user_args()[0] == "--annotate":
		call_deferred("annotate", OS.get_cmdline_user_args()[1])
	else: call_deferred("bake")

func externalize(resource: Resource) -> void:
	if resource == null or seen.has(resource.get_instance_id()): return
	seen[resource.get_instance_id()] = true
	if resource.resource_path.begins_with(out + "/resources/"): return
	if resource is BaseMaterial3D:
		for property in resource.get_property_list():
			var value = resource.get(str(property.name))
			if value is Texture2D: externalize(value)
	elif resource is ArrayMesh:
		for i in resource.get_surface_count(): externalize(resource.surface_get_material(i))
	else:
		if not resource is Texture2D: return
	resource_seq += 1
	var file = out + "/resources/r" + str(resource_seq) + ".res"
	var err = ResourceSaver.save(resource, file, ResourceSaver.FLAG_COMPRESS)
	if err != OK:
		push_error("Resource save failed: " + file)
		quit(1)
	resource.take_over_path(file)

func set_owners(node: Node, owner_node: Node) -> void:
	for child in node.get_children():
		child.owner = owner_node
		set_owners(child, owner_node)

func meshes(node: Node) -> Array:
	var result = []
	if node is MeshInstance3D: result.append(node)
	for child in node.get_children(): result.append_array(meshes(child))
	return result

func bake() -> void:
	var args = OS.get_cmdline_user_args()
	if args.size() != 6:
		printerr("source out ox oy oz cell")
		quit(1)
		return
	out = str(args[1]).replace("\\", "/")
	var origin = Vector3(float(args[2]), float(args[4]), -float(args[3]))
	var cell = float(args[5])
	DirAccess.make_dir_recursive_absolute(out + "/resources")
	var doc = GLTFDocument.new()
	var state = GLTFState.new()
	print("BAKE importing ", args[0])
	var scene: Node3D
	if str(args[0]).ends_with(".scn"):
		scene = load(args[0]).instantiate()
	else:
		if doc.append_from_file(args[0], state) != OK: quit(1); return
		scene = doc.generate_scene(state)
	if scene == null: quit(1); return
	root.add_child(scene)
	scene.position += origin
	var groups = {}
	var container = scene
	while container.get_child_count() == 1 and container.get_child(0) is Node3D and not container.get_child(0) is MeshInstance3D:
		container = container.get_child(0)
	for child in container.get_children().duplicate():
		if not child is Node3D: continue
		var box = MapperAssetStore.measure(child, container.global_transform)
		if box.size.length() < 0.0001: continue
		var centre = box.get_center()
		var key = "%d_%d" % [floori(centre.x / cell), floori(-centre.z / cell)]
		if not groups.has(key):
			var holder = Node3D.new()
			root.add_child(holder)
			groups[key] = {"node": holder, "bounds": box, "count": 0}
		var g = groups[key]
		g.bounds = g.bounds.merge(box)
		g.count += 1
		var transform = child.global_transform
		container.remove_child(child)
		g.node.add_child(child)
		child.transform = transform
		child.owner = g.node
		set_owners(child, g.node)
		for mi in meshes(child):
			externalize(mi.mesh)
			externalize(mi.material_override)
			for i in mi.get_surface_override_material_count(): externalize(mi.get_surface_override_material(i))
	print("BAKE resources=", resource_seq, " tiles=", groups.size())
	var tiles = []
	for key in groups:
		var g = groups[key]
		var packed = PackedScene.new()
		if packed.pack(g.node) != OK: quit(1); return
		var file = str(key) + ".scn"
		if ResourceSaver.save(packed, out + "/" + file, ResourceSaver.FLAG_COMPRESS) != OK: quit(1); return
		var box: AABB = g.bounds
		tiles.append({"id": key, "file": file, "min": [box.position.x, -box.end.z, box.position.y], "max": [box.end.x, -box.position.z, box.end.y], "nodes": g.count, "bytes": 0})
	var manifest = {"version": 2, "format": "godot-shared", "origin": [origin.x, -origin.z, origin.y], "cell": cell, "tiles": tiles, "resources": resource_seq}
	MapperDocument.write_atomic(out + "/manifest.json", JSON.stringify(manifest, "\t"))
	print("BAKE DONE ", out)
	annotate(out)
	scene.queue_free()
	for g in groups.values(): g.node.queue_free()
	quit()


func collect_dependencies(file: String, refs: Dictionary, sizes: Dictionary) -> void:
	for dependency in ResourceLoader.get_dependencies(file):
		var path = str(dependency).split("::")[-1]
		if refs.has(path): continue
		refs[path] = true
		if not sizes.has(path):
			var f = FileAccess.open(path, FileAccess.READ)
			sizes[path] = f.get_length() * 3 if f != null else 0
		collect_dependencies(path, refs, sizes)

func annotate(folder: String) -> void:
	var file = folder + "/manifest.json"
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(file))
	var sizes = {}
	for tile in manifest.tiles:
		var refs = {}
		collect_dependencies(folder + "/" + str(tile.file), refs, sizes)
		tile["resources"] = refs.keys()
		tile["bytes"] = 0
	manifest["resource_bytes"] = sizes
	MapperDocument.write_atomic(file, JSON.stringify(manifest, "\t"))
	print("ANNOTATED ", manifest.tiles.size(), " tiles, ", sizes.size(), " shared resources")
	quit()
