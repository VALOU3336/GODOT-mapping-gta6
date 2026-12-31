extends RefCounted

static func apply(state: GLTFState) -> void:
	var json := state.get_json()
	var descriptions: Array = json.get("materials", [])
	var originals := state.get_materials()
	var replacements := {}
	var shader: Shader
	for index in mini(descriptions.size(), originals.size()):
		var extra: Dictionary = descriptions[index].get("extras", {})
		var atlas := extra.has("mapper_terrain")
		var texture_index := int(extra.get("mapper_terrain", extra.get("mapper_overlay", -1)))
		var layers := image_at(state, json, texture_index)
		var original = originals[index]
		if layers == null or not original is BaseMaterial3D or (not atlas and original.albedo_texture == null): continue
		if shader == null: shader = load("res://scripts/map_surface.gdshader")
		var material := ShaderMaterial.new()
		material.resource_name = original.resource_name
		material.shader = shader
		material.set_shader_parameter("tint", original.albedo_color)
		material.set_shader_parameter("terrain", atlas)
		material.set_shader_parameter("layers", layers)
		if atlas:
			var source := int(json.textures[texture_index].source)
			var uri := str(json.images[source].get("uri", ""))
			if uri.begins_with("textures/") and uri.ends_with(".png"):
				material.set_meta("terrain_atlas", uri.get_file().get_basename())
			var lookup := image_at(state, json, int(extra.get("mapper_lookup", -1)))
			if lookup != null:
				material.set_shader_parameter("lookup_map", lookup)
				material.set_shader_parameter("use_lookup", true)
		else:
			material.set_shader_parameter("base_map", original.albedo_texture)
			material.set_shader_parameter("alpha_cutoff", original.alpha_scissor_threshold)
			material.set_shader_parameter("overlay_uv2", extra.get("mapper_overlay_uv2", false))
			material.set_shader_parameter("overlay_only", extra.get("mapper_overlay_only", false))
		replacements[original] = material
	if replacements.is_empty(): return
	for entry in state.get_meshes():
		var mesh: ImporterMesh = entry.mesh
		if mesh == null: continue
		for i in mesh.get_surface_count():
			var original := mesh.get_surface_material(i)
			if replacements.has(original): mesh.set_surface_material(i, replacements[original])

static func image_at(state: GLTFState, json: Dictionary, index: int) -> Texture2D:
	var textures: Array = json.get("textures", [])
	if index < 0 or index >= textures.size(): return null
	var source := int(textures[index].get("source", -1))
	var images := state.get_images()
	return images[source] if source >= 0 and source < images.size() else null

static func texture_digest(source: FileAccess, json: Dictionary, index: int, bin_start: int) -> String:
	var images: Array = json.get("images", [])
	if index >= images.size(): return ""
	var image: Dictionary = images[index]
	var uri := str(image.get("uri", ""))
	if uri.begins_with("textures/") and uri.ends_with(".png"):
		var key := uri.get_file().get_basename()
		if key.length() == 64 and key.is_valid_hex_number(false): return key
	if not image.has("bufferView"): return ""
	var view: Dictionary = json.bufferViews[int(image.bufferView)]
	source.seek(bin_start + int(view.get("byteOffset", 0)))
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(source.get_buffer(int(view.byteLength)))
	return digest.finish().hex_encode()
