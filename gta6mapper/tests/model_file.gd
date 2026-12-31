extends SceneTree
# Prepared models: read as written, from a file or over the line to the tool, solid when a ray
# needs them, and handed to the library by name.

const NAME := "prop_essai_optimisation"
var failed := 0
var folder := ""

# Stands for mapper-stream: answers one caller with the files of a folder.
class Tool:
	extends RefCounted
	const KEY := "0123456789abcdef0123456789abcdef"
	var server := TCPServer.new()
	var thread := Thread.new()
	var folder := ""
	var calls := []

	func _init(from: String) -> void:
		folder = from
		server.listen(0, "127.0.0.1")
		thread.start(serve)

	func serve() -> void:
		while not server.is_connection_available(): OS.delay_msec(1)
		var peer := server.take_connection()
		if peer.get_data(32)[1].get_string_from_ascii() != KEY: return
		while true:
			var length: Array = peer.get_data(1)
			var name: String = peer.get_data(length[1][0])[1].get_string_from_ascii()
			calls.append(name)
			if name == "fin.model":
				server.stop()
				peer.disconnect_from_host()
				return
			var file := folder + ("/textures/" if name.ends_with(".tex") else "/") + name
			var bytes := FileAccess.get_file_as_bytes(file) if FileAccess.file_exists(file) else PackedByteArray()
			var head := PackedByteArray([0, 0, 0, 0])
			head.encode_u32(0, bytes.size())
			peer.put_data(head + bytes)

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failed += 1

func write(path: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()

func words(values: Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(values.size() * 4)
	for i in values.size(): bytes.encode_u32(i * 4, values[i])
	return bytes

# An 8 x 8 picture of one colour, with every smaller level.
func write_texture(path: String) -> void:
	var data := PackedByteArray()
	for block in 7: data.append_array(PackedByteArray([0x00, 0xF8, 0x00, 0xF8, 0, 0, 0, 0]))
	write(path, "GM6T".to_ascii_buffer() + words([1, 8, 8, Image.FORMAT_DXT1, data.size(), 0, 0]) + data)

# A wall in the game's axes: `columns` squares wide, one metre each, two high.
func wall_arrays(columns: int) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for x in columns + 1:
		for z in [0.0, 2.0]:
			vertices.append(Vector3(x - columns / 2.0, 0, z))
			normals.append(Vector3(0, -1, 0))
			uvs.append(Vector2(x, z / 2.0))
	for x in columns: indices.append_array([x * 2, x * 2 + 1, x * 2 + 2, x * 2 + 2, x * 2 + 1, x * 2 + 3])
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays

func write_model(path: String, arrays: Array, materials: Array) -> void:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var surface: Dictionary = mesh.get("_surfaces")[0]
	var blob := PackedByteArray()
	var add := func(bytes: PackedByteArray) -> Array:
		while blob.size() % 16 != 0: blob.append(0)
		var at := blob.size()
		blob.append_array(bytes)
		return [at, bytes.size()]
	var corners := PackedFloat32Array()
	for i in arrays[Mesh.ARRAY_INDEX]:
		var v: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
		corners.append_array([v.x, v.y, v.z])
	var box: AABB = surface.aabb
	var head := {"name": NAME, "bytes": 1000, "textures": ["essai.tex"], "materials": materials, "parts": [{"name": NAME, "faces": add.call(corners.to_byte_array()), "surfaces": [{
		"material": 0, "format": surface.format, "vertices": surface.vertex_count, "indices": surface.index_count,
		"vertex": add.call(surface.vertex_data), "attribute": add.call(surface.attribute_data), "index": add.call(surface.index_data),
		"box": [box.position.x, box.position.y, box.position.z, box.size.x, box.size.y, box.size.z]}]}]}
	var json := JSON.stringify(head).to_utf8_buffer()
	while json.size() % 16 != 0: json.append(32)
	write(path, "GM6M".to_ascii_buffer() + words([1, json.size(), 0]) + json + blob)

func test_reading() -> void:
	var arrays := wall_arrays(3000)
	var plain := {"name": "mur", "tint": [1, 1, 1, 1], "alpha": "mask", "base": 0}
	var file := folder + "/0a0a0a0a.model"
	write_texture(folder + "/textures/essai.tex")
	write_model(file, arrays, [plain])
	var data := MapperModelFile.read(file)
	check(data.get("parts", []).size() == 1 and data.bytes == 1000, "A prepared model is read")
	MapperModelFile.dress(data)
	var mesh: ArrayMesh = data.parts[0].mesh
	var read := mesh.surface_get_arrays(0)
	check(read[Mesh.ARRAY_VERTEX] == arrays[Mesh.ARRAY_VERTEX] and read[Mesh.ARRAY_INDEX] == arrays[Mesh.ARRAY_INDEX] and read[Mesh.ARRAY_TEX_UV] == arrays[Mesh.ARRAY_TEX_UV], "Its surface is the one that was written")
	var material := mesh.surface_get_material(0) as StandardMaterial3D
	check(material != null and material.albedo_texture != null and material.albedo_texture.get_size() == Vector2(8, 8) and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, "It gets its material and its texture")
	var twin := MapperModelFile.read(file)
	MapperModelFile.dress(twin)
	check(twin.parts[0].mesh.surface_get_material(0) == material, "Models with the same material share it")
	check(MapperModelFile.pieces(data.parts[0]) == 3 and MapperModelFile.shape(data.parts[0], 2).get_faces().size() == (6000 - 4096) * 3, "Its collisions come in pieces")
	var layered := {"name": "sol", "tint": [1, 1, 1, 1], "alpha": "mask", "base": 0, "layers": 0, "lookup": null, "ground": "sol-1-1024"}
	write_model(folder + "/0b0b0b0b.model", wall_arrays(1), [layered])
	var ground := MapperModelFile.read(folder + "/0b0b0b0b.model")
	MapperModelFile.dress(ground)
	var painted: Material = ground.parts[0].mesh.surface_get_material(0)
	check(painted is ShaderMaterial and painted.get_shader_parameter("terrain") == true and painted.get_meta("terrain_atlas") == "sol-1-1024", "A ground keeps the layers it is painted with")
	var bare := {"name": "gris", "tint": [0.72, 0.72, 0.74, 1], "alpha": "blend", "base": null}
	write_model(folder + "/0c0c0c0c.model", wall_arrays(1), [bare])
	var grey := MapperModelFile.node(MapperModelFile.read(folder + "/0c0c0c0c.model"))
	check((MapperAssetStore.measure(grey).size - Vector3(1, 2, 0)).length() < 0.01, "A model stands upright in the editor's axes")
	check(is_equal_approx(grey.get_child(0).mesh.surface_get_material(0).albedo_color.r, 0.45), "A missing picture gives a neutral surface")
	grey.free()
	write(folder + "/0d0d0d0d.model", FileAccess.get_file_as_bytes(file).slice(0, 40))
	check(MapperModelFile.read(folder + "/0d0d0d0d.model").is_empty() and MapperModelFile.read(folder + "/absent.model").is_empty(), "A cut or missing file is refused")
	check(MapperModelFile.hash_of("Ambulance") == "45d56ada" and MapperModelFile.hash_of("comet2") == "c1ae4d16", "Names give the hashes of the game")

func test_line() -> void:
	var tool := Tool.new(folder)
	var address := folder + "/provider.json"
	check(MapperModelFile.read("0a0a0a0a.model", MapperModelLink.new(address)).has("lost"), "Before the tool has told where it is, nothing is lost for good")
	write(address, JSON.stringify({"state": "ready", "port": tool.server.get_local_port(), "key": Tool.KEY}).to_ascii_buffer())
	var link := MapperModelLink.new(address)
	var data := MapperModelFile.read("0a0a0a0a.model", link)
	var twin := MapperModelFile.read(folder + "/0a0a0a0a.model")
	check(data.get("parts", []).size() == 1 and data.pictures[0] != null and tool.calls == ["0a0a0a0a.model", "essai.tex"], "A model and its pictures come over the line")
	check(data.parts[0].mesh.surface_get_arrays(0) == twin.parts[0].mesh.surface_get_arrays(0) and data.parts[0].faces.data == twin.parts[0].faces.data, "They are the ones a file would give")
	check(MapperModelFile.read("absent.model", link).is_empty() and not link.refused, "What the tool does not have is not asked for again")
	check(MapperModelFile.read("fin.model", link).has("lost") and link.refused, "A line that breaks loses nothing for good")
	tool.thread.wait_to_finish()

func rows(at: Vector3) -> String:
	return Marshalls.raw_to_base64(PackedFloat32Array([1, 0, 0, 0, 1, 0, 0, 0, 1, at.x, at.y, at.z]).to_byte_array())

func test_world(app) -> void:
	var live := MapperLiveWorld.new()
	live.enabled = false
	live.camera = app.cam
	live.context = app.world
	app.world.active = true
	app.world_root.add_child(live)
	live.set_process(false)
	live.visible = true
	live.enabled = true
	app.live_world = live
	var at := Vector3(9000, 100, 9000)
	app.cam.jump(at + Vector3(0, 1, 6), at)
	live.store_definition("0a0a0a0a", MapperModelFile.read(folder + "/0a0a0a0a.model"))
	live.wanted["0a0a0a0a"] = {"poses": rows(at), "label": "mur", "signature": 1}
	live.mount_model("0a0a0a0a")
	check(live.groups.size() == 1 and live.hollow.has("0a0a0a0a"), "A model is shown before its collisions are built")
	check(live.pick_instance(at + Vector3(0, 40, 5), Vector3.FORWARD).is_empty() and live.hollow.has("0a0a0a0a"), "A ray that misses it builds nothing")
	var hit := live.pick_instance(at + Vector3(700, 1, 5), Vector3.FORWARD)
	check(not hit.is_empty() and live.world_records.has(hit.get("world_id", "")) and live.hollow.is_empty(), "A ray that meets it is stopped in the same frame")
	check(live.definitions["0a0a0a0a"].parts[0].faces.data.is_empty(), "Its triangles are not kept twice")
	live.wanted["0a0a0a0a"] = {"poses": rows(at + Vector3(0, 0, -2)), "label": "mur", "signature": 2}
	live.mount_model("0a0a0a0a")
	check(live.groups.size() == 1 and live.world_records.size() == 1, "New placements replace the previous ones at once")
	var ground = app.world.pick_surface(at + Vector3(3, 1, 5), Vector3.FORWARD)
	check(ground is Vector3 and absf(ground.z - (at.z - 2)) < 0.01, "Placing an object meets the detail too")
	# What the loading threads were asked for before stays asked for.
	live.budget_mb = 1.0
	live.wanted.clear()
	live.drop_group("0a0a0a0a")
	live.definitions["0a0a0a0a"].bytes = 2 * 1048576
	live.used_bytes = 2 * 1048576
	live.release_spare()
	check(live.definitions.is_empty() and live.used_bytes == 0, "Models over the memory budget leave once they are not shown")

func test_library(app) -> void:
	var assets: MapperAssetStore = app.assets
	var hash := MapperModelFile.hash_of(NAME)
	var target := MapperModelFile.path(hash)
	var names := []
	assets.provider = func(models: Array) -> bool:
		names.append_array(models)
		return true
	assets.ask(NAME)
	assets.poll_asked()
	check(names == [NAME] and assets.asked.has(NAME), "The library asks the provider for a model by name")
	write_texture(target.get_base_dir() + "/textures/essai.tex")
	write_model(target, wall_arrays(2), [{"name": "mur", "tint": [1, 1, 1, 1], "alpha": "mask", "base": 0}])
	var ready := []
	assets.ready_model.connect(func(model): ready.append(model))
	for i in 200:
		await process_frame
		if NAME in ready: break
	check(assets.scenes.has(NAME) and assets.asked.is_empty() and (assets.bounds[NAME].size - Vector3(2, 2, 0)).length() < 0.01, "The model is ready to place as soon as it is there")
	assets.set_process(false)
	assets.asked["prop_absent"] = {"since": 1, "hash": "ffffffff"}
	while Time.get_ticks_msec() < 2600: await process_frame
	assets.poll_asked()
	check("prop_absent" in assets.conversion_queue, "What the provider does not have goes to the other converter")
	assets.conversion_queue.clear()
	DirAccess.remove_absolute(target)
	DirAccess.remove_absolute(target.get_base_dir() + "/textures/essai.tex")

func run() -> void:
	folder = MapperPaths.root().path_join("diagnostics/modeles-%d" % OS.get_process_id())
	test_reading()
	test_line()
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await test_library(app)
	test_world(app)
	for name in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder + "/" + name)
	for name in DirAccess.get_files_at(folder + "/textures"): DirAccess.remove_absolute(folder + "/textures/" + name)
	DirAccess.remove_absolute(folder + "/textures")
	DirAccess.remove_absolute(folder)
	print("MODEL FILE TESTS failures=", failed)
	await app.shutdown()
	quit(0 if failed == 0 else 1)
