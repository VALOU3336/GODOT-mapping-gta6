class_name MapperCustomProps
extends RefCounted

const SAMPLE := "kenney_box"
const SAMPLE_RESOURCE := "res://data/kenney-box.glb"
const MAX_BYTES := 64 * 1024 * 1024
const GROUP := "Props personnalisés"
const GLB_MAGIC := 0x46546c67
const GLB_JSON := 0x4e4f534a
const GLB_BIN := 0x004e4942

static func directory() -> String:
	return MapperPaths.root() + "/projects/assets/props"

static func models(library := "") -> Dictionary:
	var result := {}
	if ResourceLoader.exists(SAMPLE_RESOURCE, "PackedScene"):
		result[SAMPLE] = {"label": "Caisse Kenney", "path": SAMPLE_RESOURCE}
	else:
		var example := MapperPaths.root() + "/diagnostics/custom-props/kenney-box.glb"
		if FileAccess.file_exists(example): result[SAMPLE] = {"label": "Caisse Kenney", "path": example}
	if library.is_empty(): library = directory()
	if not DirAccess.dir_exists_absolute(library): return result
	for filename in DirAccess.get_files_at(library):
		var model := filename.get_basename()
		if not filename.ends_with(".glb") or not model.begins_with("custom_") or not model.is_valid_filename(): continue
		var label := model.trim_prefix("custom_").get_slice("--", 0).replace("_", " ").capitalize()
		result[model] = {"label": label, "path": library.path_join(filename)}
	return result

static func import_file(path: String, library := "") -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES: return {"error": MapperI18n.text("Le fichier GLB est illisible ou dépasse 64 Mio.")}
	var prepared := prepare_glb(file.get_buffer(file.get_length()), path.get_base_dir())
	if prepared.has("error"): return prepared
	var data: PackedByteArray = prepared.data
	var doc := GLTFDocument.new()
	if doc.append_from_buffer(data, "", GLTFState.new()) != OK: return {"error": MapperI18n.text("Godot ne peut pas lire ce modèle.")}
	var stem := ""
	for letter in path.get_file().get_basename().to_lower():
		stem += letter if letter in "abcdefghijklmnopqrstuvwxyz0123456789" else "_"
	stem = stem.left(36).strip_edges().trim_prefix("_").trim_suffix("_")
	if stem.is_empty(): stem = "prop"
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(data)
	var model := "custom_" + stem + "--" + hashing.finish().hex_encode().left(24)
	var imported := {"model": model, "static_pose": prepared.get("static_pose", false)}
	if library.is_empty(): library = directory()
	var destination := library.path_join(model + ".glb")
	if FileAccess.file_exists(destination): return imported
	var error := DirAccess.make_dir_recursive_absolute(library)
	if error != OK: return {"error": error_string(error)}
	var staged := destination + ".%d.tmp" % OS.get_process_id()
	var out := FileAccess.open(staged, FileAccess.WRITE)
	if out == null: return {"error": error_string(FileAccess.get_open_error())}
	out.store_buffer(data)
	error = out.get_error()
	out.close()
	if error != OK:
		DirAccess.remove_absolute(staged)
		return {"error": error_string(error)}
	error = DirAccess.rename_absolute(staged, destination)
	if error != OK:
		DirAccess.remove_absolute(staged)
		if not FileAccess.file_exists(destination): return {"error": error_string(error)}
	return imported

static func prepare_glb(bytes: PackedByteArray, source_dir: String) -> Dictionary:
	var invalid := {"error": MapperI18n.text("Choisis un GLB 2.0 statique avec géométrie.")}
	if bytes.size() < 24 or bytes.decode_u32(0) != GLB_MAGIC or bytes.decode_u32(4) != 2 or bytes.decode_u32(8) != bytes.size(): return invalid
	var length := bytes.decode_u32(12)
	if bytes.decode_u32(16) != GLB_JSON or length > bytes.size() - 20 or length % 4 != 0: return invalid
	var gltf = JSON.parse_string(bytes.slice(20, 20 + length).get_string_from_utf8())
	if not gltf is Dictionary or not gltf.get("meshes") is Array or gltf.meshes.is_empty(): return invalid
	var skins = gltf.get("skins", [])
	var animations = gltf.get("animations", [])
	if not skins is Array or not animations is Array: return invalid
	if not skins.is_empty(): return {"error": MapperI18n.text("Ce modèle utilise un squelette. Importe une version avec la pose appliquée.")}
	var buffers = gltf.get("buffers", [])
	var images = gltf.get("images", [])
	if not buffers is Array or not images is Array: return invalid
	for buffer in buffers:
		if not buffer is Dictionary or buffer.has("uri"):
			return {"error": MapperI18n.text("Les données de géométrie doivent être intégrées au GLB.")}
	var external := []
	for entry in images:
		if not entry is Dictionary or (entry.has("uri") and not entry.uri is String): return invalid
		if entry.has("uri") and not entry.uri.begins_with("data:"): external.append(entry)
	# Preserve the identity of props already imported with an embedded texture.
	if external.is_empty() and animations.is_empty(): return {"data": bytes}
	if not animations.is_empty(): gltf.erase("animations")
	var result := embed_images(bytes, 20 + length, gltf, external, source_dir)
	if not animations.is_empty() and not result.has("error"): result.static_pose = true
	return result

static func embed_images(bytes: PackedByteArray, bin_header: int, gltf: Dictionary, images: Array, source_dir: String) -> Dictionary:
	var invalid := {"error": MapperI18n.text("Le bloc de géométrie du GLB est invalide.")}
	if gltf.buffers.size() != 1 or bin_header + 8 > bytes.size() or bytes.decode_u32(bin_header + 4) != GLB_BIN: return invalid
	var bin_start := bin_header + 8
	var bin_length := bytes.decode_u32(bin_header)
	var length = gltf.buffers[0].get("byteLength")
	if not length is int and not length is float: return invalid
	if bin_length % 4 != 0 or bin_length > bytes.size() - bin_start or length < 0 or length > bin_length or fposmod(float(length), 1.0) != 0 or bin_length - length > 3: return invalid
	var bin := bytes.slice(bin_start, bin_start + int(length))
	var views = gltf.get("bufferViews", [])
	if not views is Array: return invalid
	for entry in images:
		var loaded := read_image(source_dir, entry.uri, MAX_BYTES - bytes.size() - bin.size() + int(length) - 3)
		if loaded.has("error"): return loaded
		bin.resize(align4(bin.size()))
		var texture: PackedByteArray = loaded.data
		entry.erase("uri")
		entry.bufferView = views.size()
		entry.mimeType = loaded.mime
		views.append({"buffer": 0, "byteOffset": bin.size(), "byteLength": texture.size()})
		bin.append_array(texture)
	gltf.bufferViews = views
	gltf.buffers[0].byteLength = bin.size()
	var result := pack_glb(JSON.stringify(gltf, "", false, true).to_utf8_buffer(), bin, bytes.slice(bin_start + bin_length))
	if result.size() > MAX_BYTES: return {"error": MapperI18n.text("Le GLB et ses textures dépassent 64 Mio.")}
	return {"data": result}

static func read_image(folder: String, uri: String, limit: int) -> Dictionary:
	var blocked := {"error": MapperI18n.text("La texture doit se trouver dans le dossier du GLB ou dans un de ses sous-dossiers.")}
	var relative := uri.uri_decode().replace("\\", "/")
	if relative.is_empty() or relative.begins_with("/") or ":" in relative or "?" in relative or "#" in relative: return blocked
	var parts := relative.split("/")
	for index in parts.size():
		var part := parts[index]
		if part == "." and index < parts.size() - 1: continue
		if not part.is_valid_filename() or part != part.strip_edges() or part.ends_with("."): return blocked
		var directory_access := DirAccess.open(folder)
		if directory_access == null: break
		if directory_access.is_link(part): return blocked
		folder = folder.path_join(part)
		if index == parts.size() - 1 and part in directory_access.get_files():
			var file := FileAccess.open(folder, FileAccess.READ)
			if file == null: break
			if file.get_length() > limit: return {"error": MapperI18n.text("Le GLB et ses textures dépassent 64 Mio.")}
			var data := file.get_buffer(file.get_length())
			if data.size() >= 8 and data.slice(0, 8).hex_encode() == "89504e470d0a1a0a": return {"data": data, "mime": "image/png"}
			if data.size() >= 3 and data.slice(0, 3).hex_encode() == "ffd8ff": return {"data": data, "mime": "image/jpeg"}
			return {"error": MapperI18n.text("La texture externe doit être une image PNG ou JPEG : ") + uri}
	return {"error": MapperI18n.text("Texture introuvable à côté du GLB : ") + uri}

static func align4(length: int) -> int:
	return (length + 3) & ~3

static func pack_glb(json: PackedByteArray, bin: PackedByteArray, tail: PackedByteArray) -> PackedByteArray:
	while json.size() % 4 != 0: json.append(0x20)
	bin.resize(align4(bin.size()))
	var result := PackedByteArray()
	result.resize(20)
	result.encode_u32(0, GLB_MAGIC)
	result.encode_u32(4, 2)
	result.encode_u32(8, 28 + json.size() + bin.size() + tail.size())
	result.encode_u32(12, json.size())
	result.encode_u32(16, GLB_JSON)
	result.append_array(json)
	var bin_header := result.size()
	result.resize(bin_header + 8)
	result.encode_u32(bin_header, bin.size())
	result.encode_u32(bin_header + 4, GLB_BIN)
	result.append_array(bin)
	result.append_array(tail)
	return result

static func launch_trial(root: String, game: String, item: Dictionary) -> Dictionary:
	var work := root + "/build/Kenney-Scale-Test/jobs/%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()]
	if not FileAccess.file_exists(root + "/build/Kenney-Story-Test/v2/resources/levels.rpf"):
		return {"error": MapperI18n.text("La copie de ressources Kenney n’est pas préparée sur ce poste.")}
	var request := {"scale": MapperDocument.size_factor(item), "position": item.pos, "heading": fposmod(item.rot, 360.0)}
	var error := MapperDocument.write_atomic(work + "/placement.json", JSON.stringify(request))
	if error != OK: return {"error": error_string(error)}
	var pid := OS.create_process("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", root + "/scripts/test-mapper-prop-scale.ps1", "-DossierJeu", game, "-Travail", work, "-RapportMapper"], false)
	if pid < 0: return {"error": MapperI18n.text("Impossible de démarrer la préparation des ressources.")}
	return {"path": work, "pid": pid}

static func trial_available(root: String) -> bool:
	return FileAccess.file_exists(root + "/scripts/test-mapper-prop-scale.ps1") \
		and FileAccess.file_exists(root + "/vodka.exe") \
		and FileAccess.file_exists(root + "/build/Kenney-Story-Test/v2/resources/levels.rpf")
