class_name MapperModelFile
extends RefCounted
# Reads the models prepared by mapper-stream: surfaces already laid out for Godot 4.3
# and textures in the blocks the game stores. `read` belongs on a loading thread, `dress`
# on the main one: Godot 4.3 does not let another thread create a StandardMaterial3D.

const EXTENSION := ".model"
const MODEL_MAGIC := 0x4D364D47 # GM6M
const TEXTURE_MAGIC := 0x54364D47 # GM6T
const VERSION := 1
# The game's axes to the editor's: x, height, then the way back.
const AXES := Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3.ZERO)
# Triangles of one collision shape. Building the tree of a large one stalls the editor.
const SHAPE_TRIANGLES := 2048
const TRIANGLE_BYTES := 36

# Textures and materials in use, shared between all models. The lock is for the textures, read by several threads.
static var mutex := Mutex.new()
static var textures := {}
static var materials := {}
static var surface_shader: Shader

static func folder() -> String:
	return MapperPaths.cache() + "/live/models-v4"

# The hash the game knows a model by, in the notation of the prepared files.
static func hash_of(name: String) -> String:
	var value := 0
	for byte in name.to_lower().to_utf8_buffer():
		value = (value + byte) & 0xFFFFFFFF
		value = (value + (value << 10)) & 0xFFFFFFFF
		value ^= value >> 6
	value = (value + (value << 3)) & 0xFFFFFFFF
	value ^= value >> 11
	return "%08x" % ((value + (value << 15)) & 0xFFFFFFFF)

static func path(model: String) -> String:
	return folder() + "/" + model + EXTENSION

# {"parts": [...], "bytes": int} without materials, empty if unreadable. Over a link the file is
# only a name, and {"lost": true} says that the line is down.
static func read(file: String, link: MapperModelLink = null) -> Dictionary:
	var found = link.fetch(file) if link != null else FileAccess.get_file_as_bytes(file)
	if found == null: return {"lost": true}
	var data: PackedByteArray = found
	if data.size() < 16 or data.decode_u32(0) != MODEL_MAGIC or data.decode_u32(4) != VERSION: return {}
	var start := 16 + data.decode_u32(8)
	if start > data.size(): return {}
	var head = JSON.parse_string(data.slice(16, start).get_string_from_utf8())
	if not head is Dictionary: return {}
	var base := file.get_base_dir() + "/textures/" if link == null else ""
	var pictures := []
	for name in head.textures: pictures.append(texture(base + str(name), link))
	# Without its pictures it would stay grey.
	if link != null and link.peer == null: return {"lost": true}
	var parts := []
	for part in head.parts:
		var surfaces := []
		var palette := []
		for surface in part.surfaces:
			var box: Array = surface.box
			var entry := {
				"format": int(surface.format), "primitive": Mesh.PRIMITIVE_TRIANGLES,
				"vertex_data": bytes(data, start, surface.vertex), "vertex_count": int(surface.vertices),
				"index_data": bytes(data, start, surface.index), "index_count": int(surface.indices), "uv_scale": Vector4.ZERO,
				"aabb": AABB(Vector3(box[0], box[1], box[2]), Vector3(box[3], box[4], box[5])),
			}
			if int(surface.attribute[1]) > 0: entry.attribute_data = bytes(data, start, surface.attribute)
			surfaces.append(entry)
			palette.append(surface.material)
		var mesh := ArrayMesh.new()
		# Whole surfaces at once: created from this thread, without a trip through the main loop.
		mesh.set("_surfaces", surfaces)
		if mesh.get_surface_count() != surfaces.size(): return {}
		# Collisions are built when something needs them.
		var faces := {"data": bytes(data, start, part.faces), "triangles": int(part.faces[1]) / TRIANGLE_BYTES}
		parts.append({"mesh": mesh, "xf": AXES, "shape": null, "faces": faces, "palette": palette})
	return {"parts": parts, "bytes": int(head.bytes), "materials": head.materials, "textures": head.textures, "pictures": pictures, "base": base}

# Gives a model just read its materials, shared with the other models that have the same.
static func dress(data: Dictionary) -> void:
	var made := []
	for description in data.materials: made.append(material(description, data.textures, data.pictures, data.base))
	for part in data.parts:
		for i in part.palette.size():
			if part.palette[i] != null: part.mesh.surface_set_material(i, made[int(part.palette[i])])
	for key in ["materials", "textures", "pictures", "base"]: data.erase(key)

# A model as nodes, for a preview or a placed object; null if it could not be read.
static func node(data: Dictionary) -> Node3D:
	if not data.has("parts"): return null
	if data.has("materials"): dress(data)
	var root := Node3D.new()
	for part in data.parts:
		var shown := MeshInstance3D.new()
		shown.mesh = part.mesh
		shown.transform = part.xf
		root.add_child(shown)
		shown.owner = root
	return root

static func bytes(data: PackedByteArray, start: int, place: Array) -> PackedByteArray:
	return data.slice(start + int(place[0]), start + int(place[0]) + int(place[1]))

# Null when the file is missing or damaged: the surface is then shown in plain colour.
static func texture(file: String, link: MapperModelLink = null) -> Texture2D:
	mutex.lock()
	var known = textures[file].get_ref() if textures.has(file) else null
	mutex.unlock()
	if known != null: return known
	var found = link.fetch(file) if link != null else FileAccess.get_file_as_bytes(file)
	if found == null: return null
	var data: PackedByteArray = found
	if data.size() < 32 or data.decode_u32(0) != TEXTURE_MAGIC or data.decode_u32(4) != VERSION: return null
	var image := Image.create_from_data(data.decode_u32(8), data.decode_u32(12), true, data.decode_u32(16) as Image.Format, data.slice(32, 32 + data.decode_u32(20)))
	if image == null or image.is_empty(): return null
	var made := ImageTexture.create_from_image(image)
	mutex.lock()
	# Another thread may have been quicker.
	known = textures[file].get_ref() if textures.has(file) else null
	if known == null: textures[file] = weakref(made)
	mutex.unlock()
	return made if known == null else known

static func at(pictures: Array, index: Variant) -> Texture2D:
	return pictures[int(index)] if index != null else null

static func material(description: Dictionary, names: Array, pictures: Array, base: String) -> Material:
	var named := description.duplicate()
	for slot in ["base", "layers", "lookup"]:
		if named.get(slot) != null: named[slot] = names[int(named[slot])]
	var key := base + JSON.stringify(named)
	var known = materials[key].get_ref() if materials.has(key) else null
	if known != null: return known
	var made := build_material(description, pictures)
	materials[key] = weakref(made)
	return made

static func build_material(description: Dictionary, pictures: Array) -> Material:
	var tint: Array = description.tint
	var colour := Color(tint[0], tint[1], tint[2], tint[3]).linear_to_srgb()
	var albedo := at(pictures, description.base)
	var layers := at(pictures, description.get("layers"))
	var ground := description.has("ground")
	if layers != null and (ground or albedo != null):
		if surface_shader == null: surface_shader = load("res://scripts/map_surface.gdshader")
		var layered := ShaderMaterial.new()
		layered.resource_name = description.name
		layered.shader = surface_shader
		layered.set_shader_parameter("tint", colour)
		layered.set_shader_parameter("terrain", ground)
		layered.set_shader_parameter("layers", layers)
		if ground:
			layered.set_meta("terrain_atlas", str(description.ground))
			var lookup := at(pictures, description.get("lookup"))
			if lookup != null:
				layered.set_shader_parameter("lookup_map", lookup)
				layered.set_shader_parameter("use_lookup", true)
		else:
			layered.set_shader_parameter("base_map", albedo)
			layered.set_shader_parameter("alpha_cutoff", 0.3)
			layered.set_shader_parameter("overlay_uv2", description.uv2)
			layered.set_shader_parameter("overlay_only", description.only)
		return layered
	var plain := StandardMaterial3D.new()
	plain.resource_name = description.name
	plain.roughness = 0.8
	plain.metallic = 0.0
	plain.cull_mode = BaseMaterial3D.CULL_DISABLED
	plain.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	plain.albedo_color = colour
	plain.albedo_texture = albedo
	if description.alpha == "blend":
		plain.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	elif description.alpha == "mask":
		plain.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		plain.alpha_scissor_threshold = 0.3
	# A missing RAGE albedo is a neutral editing surface, not an overexposed white plate.
	if albedo == null and colour.r > 0.65 and absf(colour.r - colour.g) < 0.02 and absf(colour.r - colour.b) < 0.02:
		plain.albedo_color = Color(0.45, 0.46, 0.47, colour.a)
	return plain

# Forgets the names of what no model uses any more.
static func trim() -> void:
	for key in materials.keys(): if materials[key].get_ref() == null: materials.erase(key)
	mutex.lock()
	for file in textures.keys(): if textures[file].get_ref() == null: textures.erase(file)
	mutex.unlock()

# Collision shapes of a part, a piece at a time: the order of the game's triangles keeps neighbours together.
static func shape(part: Dictionary, piece: int) -> ConcavePolygonShape3D:
	var made := ConcavePolygonShape3D.new()
	made.backface_collision = true
	var size := SHAPE_TRIANGLES * TRIANGLE_BYTES
	made.set_faces(points(part.faces.data.slice(piece * size, (piece + 1) * size)))
	return made

static func pieces(part: Dictionary) -> int:
	return ceili(part.faces.triangles / float(SHAPE_TRIANGLES))

# Raw coordinates as an array: Godot 4.3 only reads one from its own notation.
static func points(raw: PackedByteArray) -> PackedVector3Array:
	var head := PackedByteArray()
	head.resize(8)
	head.encode_u32(0, TYPE_PACKED_VECTOR3_ARRAY)
	head.encode_u32(4, raw.size() / 12)
	return bytes_to_var(head + raw)
