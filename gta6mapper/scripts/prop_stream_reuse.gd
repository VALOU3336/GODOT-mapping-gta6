extends RefCounted

const INDEX := "cache/mapper/dernier-export-stream.json"
const MAX_INDEX := 128 * 1024
const MAX_RESOURCE := 128 * 1024 * 1024

static func recipe(native: String, converter: String, archive: String, title: String, settings: Dictionary, profiles: Array) -> String:
	var game := []
	for path: String in [archive, title]:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null: return ""
		game.append([path.replace("\\", "/").simplify_path().to_lower(), file.get_length(), FileAccess.get_modified_time(path)])
		file.close()
	var tools: Array[String] = [native, converter, OS.get_executable_path()]
	if OS.has_feature("editor"):
		tools.append_array(["res://scripts/terrain.gd", "res://scripts/terrain_mesh.gd"])
		tools.append_array(["res://scripts/bake_prop_bundle.gd", "res://scripts/prop_texture_atlas.gd", "res://scripts/prop_model_bundle.gd", "res://scripts/prop_stream_export.gd"])
	else:
		var pack := OS.get_executable_path().get_basename() + ".pck"
		if FileAccess.file_exists(pack): tools.append(pack)
	var digests := PackedStringArray()
	for tool in tools:
		var digest := FileAccess.get_sha256(tool)
		if digest.is_empty(): return ""
		digests.append(digest)
	return JSON.stringify([game, digests, settings, profiles]).sha256_text()

static func previous(root: String, parent: String, recipe_key: String) -> Dictionary:
	if recipe_key.is_empty(): return {}
	var file := FileAccess.open(root.path_join(INDEX), FileAccess.READ)
	if file == null or file.get_length() > MAX_INDEX: return {}
	var cached = JSON.parse_string(file.get_as_text())
	file.close()
	if not cached is Dictionary or cached.get("recipe") != recipe_key or not cached.get("assets") is Dictionary:
		return {}
	var folder := str(cached.get("folder", "")).simplify_path()
	if folder.get_base_dir().nocasecmp_to(parent.simplify_path()) != 0: return {}
	var directory := DirAccess.open(parent)
	if directory == null or directory.is_link(folder.get_file()): return {}
	directory = DirAccess.open(folder)
	if directory == null or directory.is_link("stream"): return {}
	directory = DirAccess.open(folder.path_join("stream"))
	if directory == null or directory.is_link("addon"): return {}
	cached.folder = folder
	return cached

static func copy(previous_export: Dictionary, name: String, target: String) -> Dictionary:
	if previous_export.is_empty(): return {}
	var asset = previous_export.assets.get(name)
	if not asset is Dictionary or not MapperRuntimeExport.key_valid(str(asset.get("key", ""))): return {}
	var expected := str(asset.get("sha256", ""))
	var size = asset.get("size")
	if not (size is int or size is float): return {}
	var expected_size := int(size)
	if expected.length() != 64 or expected_size < 1 or expected_size > MAX_RESOURCE: return {}
	var resource := name + ".zdr"
	var directory := DirAccess.open(str(previous_export.folder).path_join("stream/addon"))
	if directory == null or directory.is_link(resource): return {}
	var path := directory.get_current_dir().path_join(resource)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return {}
	var length := file.get_length()
	file.close()
	if length != expected_size: return {}
	if DirAccess.copy_absolute(path, target) == OK and FileAccess.get_sha256(target) == expected: return asset
	if FileAccess.file_exists(target): DirAccess.remove_absolute(target)
	return {}

static func remember(root: String, folder: String, recipe_key: String, assets: Dictionary) -> void:
	if recipe_key.is_empty() or assets.is_empty(): return
	var path := root.path_join(INDEX)
	var source := path + ".%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var data := JSON.stringify({"folder": folder, "recipe": recipe_key, "assets": assets})
	if data.to_utf8_buffer().size() > MAX_INDEX: return
	if MapperDocument.write_atomic(source, data) != OK: return
	if DirAccess.rename_absolute(source, path) != OK: DirAccess.remove_absolute(source)
