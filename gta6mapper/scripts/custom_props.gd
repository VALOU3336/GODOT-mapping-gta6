class_name MapperCustomProps
extends RefCounted

const SAMPLE := "kenney_box"
const SAMPLE_RESOURCE := "res://data/kenney-box.glb"
const MAX_BYTES := 64 * 1024 * 1024
const GROUP := "Props personnalisés"

static func directory() -> String:
	return MapperPaths.root() + "/projects/assets/props"

static func models() -> Dictionary:
	var result := {}
	if ResourceLoader.exists(SAMPLE_RESOURCE, "PackedScene"):
		result[SAMPLE] = {"label": "Caisse Kenney", "path": SAMPLE_RESOURCE}
	else:
		var example := MapperPaths.root() + "/diagnostics/custom-props/kenney-box.glb"
		if FileAccess.file_exists(example): result[SAMPLE] = {"label": "Caisse Kenney", "path": example}
	if not DirAccess.dir_exists_absolute(directory()): return result
	for filename in DirAccess.get_files_at(directory()):
		var model := filename.get_basename()
		if not filename.ends_with(".glb") or not model.begins_with("custom_") or not model.is_valid_filename(): continue
		var label := model.trim_prefix("custom_").get_slice("--", 0).replace("_", " ").capitalize()
		result[model] = {"label": label, "path": directory() + "/" + filename}
	return result

static func import_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES: return {"error": "Le fichier GLB est illisible ou dépasse 64 Mio."}
	var data := file.get_buffer(file.get_length())
	if not embedded_static_glb(data): return {"error": "Choisis un GLB 2.0 statique avec géométrie et textures intégrées."}
	var doc := GLTFDocument.new()
	if doc.append_from_buffer(data, "", GLTFState.new()) != OK: return {"error": "Godot ne peut pas lire ce modèle."}
	var stem := ""
	for letter in path.get_file().get_basename().to_lower():
		stem += letter if letter in "abcdefghijklmnopqrstuvwxyz0123456789" else "_"
	stem = stem.left(36).strip_edges().trim_prefix("_").trim_suffix("_")
	if stem.is_empty(): stem = "prop"
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(data)
	var model := "custom_" + stem + "--" + hashing.finish().hex_encode().left(24)
	var destination := directory() + "/" + model + ".glb"
	if FileAccess.file_exists(destination): return {"model": model}
	var error := DirAccess.make_dir_recursive_absolute(directory())
	if error != OK: return {"error": error_string(error)}
	var staged := destination + ".%d.tmp" % OS.get_process_id()
	var out := FileAccess.open(staged, FileAccess.WRITE)
	if out == null: return {"error": error_string(FileAccess.get_open_error())}
	out.store_buffer(data)
	out.close()
	error = DirAccess.rename_absolute(staged, destination)
	return {"model": model} if error == OK else {"error": error_string(error)}

static func embedded_static_glb(bytes: PackedByteArray) -> bool:
	if bytes.size() < 24 or bytes.decode_u32(0) != 0x46546c67 or bytes.decode_u32(4) != 2 or bytes.decode_u32(8) != bytes.size(): return false
	var length := bytes.decode_u32(12)
	if bytes.decode_u32(16) != 0x4e4f534a or length > bytes.size() - 20: return false
	var gltf = JSON.parse_string(bytes.slice(20, 20 + length).get_string_from_utf8())
	if not gltf is Dictionary or not gltf.get("meshes") is Array or gltf.meshes.is_empty(): return false
	for key in ["skins", "animations"]:
		if not gltf.get(key, []) is Array or not gltf.get(key, []).is_empty(): return false
	for key in ["buffers", "images"]:
		var resources = gltf.get(key, [])
		if not resources is Array: return false
		for resource in resources:
			if not resource is Dictionary or resource.has("uri"): return false
	return true

static func launch_trial(root: String, game: String, item: Dictionary) -> Dictionary:
	var work := root + "/build/Kenney-Scale-Test/jobs/%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()]
	if not FileAccess.file_exists(root + "/build/Kenney-Story-Test/v2/resources/levels.rpf"):
		return {"error": "La copie de ressources Kenney n’est pas préparée sur ce poste."}
	var request := {"scale": MapperDocument.size_factor(item), "position": item.pos, "heading": fposmod(item.rot, 360.0)}
	var error := MapperDocument.write_atomic(work + "/placement.json", JSON.stringify(request))
	if error != OK: return {"error": error_string(error)}
	var pid := OS.create_process("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", root + "/scripts/test-mapper-prop-scale.ps1", "-DossierJeu", game, "-Travail", work, "-RapportMapper"], false)
	if pid < 0: return {"error": "Impossible de démarrer la préparation des ressources."}
	return {"path": work, "pid": pid}

static func trial_available(root: String) -> bool:
	return FileAccess.file_exists(root + "/scripts/test-mapper-prop-scale.ps1") \
		and FileAccess.file_exists(root + "/vodka.exe") \
		and FileAccess.file_exists(root + "/build/Kenney-Story-Test/v2/resources/levels.rpf")
