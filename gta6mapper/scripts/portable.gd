class_name MapperPortable
extends RefCounted

const PAYLOAD := "res://data/portable.zip"
const INDEX := "res://data/portable-index.json"

static func enabled() -> bool:
	return OS.has_feature("portable_mapper")

static func root() -> String:
	return ProjectSettings.globalize_path("user://workspace").simplify_path()

static func safe_destination(base: String, relative: String) -> bool:
	if relative.is_empty() or relative.is_absolute_path() or relative.contains("\\") or relative.contains(":"):
		return false
	var cursor := base
	var parts := relative.split("/")
	for component in parts:
		if component in ["", ".", ".."]: return false
		var folder := DirAccess.open(cursor)
		if folder != null and folder.is_link(component): return false
		cursor = cursor.path_join(component)
	return true

static func prepare() -> Error:
	if not enabled(): return OK
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(INDEX))
	if not manifest is Dictionary or manifest.get("schema") != 1: return ERR_FILE_CORRUPT
	var files: Dictionary = manifest.get("files", {})
	if files.is_empty() or files.size() > 200: return ERR_FILE_CORRUPT
	var base := root()
	if not safe_destination(base.get_base_dir(), base.get_file()): return ERR_INVALID_DATA
	var archive := ZIPReader.new()
	var result := archive.open(PAYLOAD)
	if result != OK: return result
	for key in files:
		var relative := str(key)
		if not safe_destination(base, relative) or not archive.file_exists(relative): return ERR_INVALID_DATA
		var record: Dictionary = files[key]
		var count := int(record.get("size", -1))
		var hash := str(record.get("sha256", ""))
		if count < 0 or count > 110 * 1024 * 1024 or hash.length() != 64: return ERR_INVALID_DATA
		var path := base.path_join(relative)
		if FileAccess.file_exists(path) and FileAccess.get_sha256(path) == hash: continue
		var bytes := archive.read_file(relative)
		if bytes.size() != count: return ERR_FILE_CORRUPT
		var context := HashingContext.new()
		if context.start(HashingContext.HASH_SHA256) != OK: return ERR_CANT_CREATE
		if not bytes.is_empty() and context.update(bytes) != OK: return ERR_FILE_CORRUPT
		if context.finish().hex_encode() != hash: return ERR_FILE_CORRUPT
		result = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		if result != OK: return result
		var temporary := path + ".mapper-%d-%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()]
		var output := FileAccess.open(temporary, FileAccess.WRITE)
		if output == null: return FileAccess.get_open_error()
		output.store_buffer(bytes)
		output.close()
		if FileAccess.get_sha256(temporary) != hash:
			DirAccess.remove_absolute(temporary)
			return ERR_FILE_CANT_WRITE
		if DirAccess.rename_absolute(temporary, path) != OK:
			DirAccess.remove_absolute(temporary)
			if not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != hash: return ERR_FILE_CANT_WRITE
	archive.close()
	return OK
