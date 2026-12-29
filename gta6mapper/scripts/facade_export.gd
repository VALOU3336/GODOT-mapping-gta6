class_name MapperFacadeExport
extends RefCounted

const MODEL := "0588c623"
const TRIAL := "/build/Tequesta-Test"
const ADDON_DIR := "/mods/TequestaFacade/files"
const ADDON_READY := "/tequesta.ready.rpfmod"
const ADDON_FILE := "/tequesta.rpfmod"
const MAPPING_DIR := "/mods/MapperFacades/files"
const MAPPING_FILE := "/mapping.rpfmod"
const RELEASE_TOOL := "/tools/facade-native/target/release/facade-native.exe"
const DEBUG_TOOL := "/tools/facade-native/target/debug/facade-native.exe"
const RESULT_PREFIX := "MAPPER_EXPORT_RESULT "
const NOTE_PREFIX := "MAPPER_EXPORT_NOTE "

static func collect(doc: MapperDocument) -> Dictionary:
	var tequesta := PackedStringArray()
	var rows := PackedStringArray()
	var ids := {}
	var order := doc.world_edits.keys()
	order.sort()
	for id in order:
		var edit: Dictionary = doc.world_edits[id]
		if edit.cuts.is_empty() or not MapperWorldEdit.active(edit, doc.world_layers): continue
		if edit.hidden or edit.removed or edit.replacement != "" or not MapperWorldEdit.vector(edit.offset).is_zero_approx(): continue
		if not is_zero_approx(fposmod(float(edit.yaw), 360.0)) or not MapperWorldEdit.vector(edit.scale).is_equal_approx(Vector3.ONE): continue
		var pose := MapperWorldEdit.unpack_transform(edit.origin)
		var axes := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
		var game := Transform3D(axes.inverse() * pose.basis * axes, axes.inverse() * pose.origin)
		var matrix := coordinates(MapperWorldEdit.pack_transform(game))
		var model_label := str(edit.label).replace("\t", " ").replace("\r", " ").replace("\n", " ")
		for cut in edit.cuts:
			var bounds := native_bounds(cut)
			if bounds.is_empty():
				var volume := native_oriented(cut, axes.inverse())
				if volume.is_empty():
					return {"ids": {}, "count": 0, "args": PackedStringArray(), "rows": PackedStringArray(),
						"error": MapperI18n.text("%s · La découpe est inclinée par rapport à la verticale du modèle. Choisis une surface verticale.") % model_label}
				rows.append("%s\t%s\t%s\t%s\toriented" % [edit.model, model_label, ",".join(matrix), ",".join(coordinates(volume))])
				continue
			var values := coordinates(bounds)
			var normal := axes.inverse() * MapperWorldEdit.unpack_transform(cut.transform).basis.z
			var depth := 0 if absf(normal.x) >= absf(normal.y) else 1
			rows.append("%s\t%s\t%s\t%s\t%d" % [edit.model, model_label, ",".join(matrix), ",".join(values), depth])
			if edit.model == MODEL: tequesta.append_array(values)
		ids[id] = true
	return {"ids": ids, "count": rows.size(), "args": tequesta, "rows": rows, "error": ""}

static func native_oriented(cut: Dictionary, to_game: Basis) -> Array:
	var local := MapperWorldEdit.unpack_transform(cut.transform)
	var width := to_game * local.basis.x
	var depth := to_game * local.basis.z
	var up := to_game * local.basis.y
	if absf(width.z) > 0.001 or absf(depth.z) > 0.001 or absf(absf(up.z) - 1.0) > 0.001:
		return []
	var centre := to_game * local.origin
	var half := MapperWorldEdit.vector(cut.half_size)
	return [centre.x, centre.y, centre.z, width.x, width.y, depth.x, depth.y, half.x, half.z, half.y]

static func coordinates(values: Array) -> PackedStringArray:
	var result := PackedStringArray()
	for value in values:
		result.append("%.7f" % value)
	return result

static func native_bounds(cut: Dictionary) -> Array:
	var pose := MapperWorldEdit.unpack_transform(cut.transform)
	var used := {}
	for i in 3:
		var axis := pose.basis[i].abs()
		var dominant := axis.max_axis_index()
		if used.has(dominant) or absf(axis[dominant] - 1.0) > 0.001: return []
		axis[dominant] = 0.0
		if axis.length() > 0.005: return []
		used[dominant] = true
	var half := MapperWorldEdit.vector(cut.half_size)
	# Preserve the measured width, height and thickness when snapping the local axes.
	var extent := Vector3.ZERO
	for i in 3:
		extent[pose.basis[i].abs().max_axis_index()] = half[i]
	var low := pose.origin - extent
	var high := pose.origin + extent
	return [low.x, -high.z, low.y, high.x, -low.z, high.y]

static func pending(root: String) -> bool:
	return FileAccess.file_exists(root + ADDON_DIR + ADDON_READY)

static func prerequisites(root: String, source: String) -> String:
	if not FileAccess.file_exists(tool(root)): return MapperI18n.text("Outil de découpe native introuvable.")
	if not FileAccess.file_exists(source + "/levels.rpf"): return MapperI18n.text("Archive source introuvable dans le dossier du jeu configuré.")
	if not FileAccess.file_exists(source + "/game_scarlett_master.exe"): return MapperI18n.text("Exécutable du jeu source introuvable.")
	if source.replace("\\", "/").simplify_path().to_lower().trim_suffix("/") == (root + TRIAL + "/game").replace("\\", "/").simplify_path().to_lower():
		return MapperI18n.text("Indique le dossier source du jeu dans les paramètres du mappeur.")
	return ""

static func run(root: String, source: String, rows: PackedStringArray) -> Dictionary:
	if rows.is_empty():
		var legacy := execute(root, PackedStringArray(["install-tequesta-addon", root]))
		return {"exported": true, "installed": legacy.code == 0, "message": legacy.message}
	var folder := root + MAPPING_DIR
	var made := DirAccess.make_dir_recursive_absolute(folder)
	if made != OK: return {"exported": false, "installed": false, "message": error_string(made)}
	var stage := folder + "/export-%d-%d.rpfmod" % [OS.get_process_id(), Time.get_ticks_usec()]
	var prepared := prepare(root, source, rows, stage)
	if prepared.code != 0:
		return {"exported": false, "installed": false, "message": prepared.message}
	var published := DirAccess.rename_absolute(stage, folder + MAPPING_FILE)
	var notes: String = "\n" + "\n".join(prepared.notes) if not prepared.notes.is_empty() else ""
	if published != OK:
		return {"exported": true, "installed": false, "message": MapperI18n.text("Paquet vérifié et conservé dans %s (%s).") % [stage.get_file(), error_string(published)] + notes}
	return {"exported": true, "installed": true, "message": MapperI18n.text("Redémarre avec « Jouer avec le mapping.bat » pour charger les ouvertures.") + notes}

static func prepare(root: String, source: String, rows: PackedStringArray, output: String) -> Dictionary:
	return compile_request(root, source, rows, output, "export-mapper-addon", "")

static func prepare_stream(root: String, source: String, rows: PackedStringArray, output: String, native: String) -> Dictionary:
	return compile_request(root, source, rows, output, "export-stream-facades", native, names_folder(root))

# The vocabulary that gives the game's resources their real file names.
static func names_folder(root: String) -> String:
	for folder: String in [OS.get_environment("OPENRAGE_GTA6_NAMES"),
			root.path_join("Kit-Props-Custom-VODKA/bin/stream/names"),
			root.path_join("tools/openrage-facade-src/assets/gta6_names")]:
		if not folder.is_empty() and FileAccess.file_exists(folder.path_join("vocabulary.txt")):
			return folder
	return ""

static func compile_request(root: String, source: String, rows: PackedStringArray, output: String, command: String, native: String, names_dir := "") -> Dictionary:
	var request := output + ".tsv"
	var written := MapperDocument.write_atomic(request, "\n".join(rows) + "\n")
	if written != OK:
		if FileAccess.file_exists(request + ".tmp"): DirAccess.remove_absolute(request + ".tmp")
		return {"code": written, "message": error_string(written), "notes": PackedStringArray()}
	var args := PackedStringArray([command, source + "/levels.rpf", source + "/game_scarlett_master.exe", request, output])
	if not names_dir.is_empty(): args.append(names_dir)
	var result := execute(root, args, native)
	DirAccess.remove_absolute(request)
	return result

static func active(root: String) -> bool:
	return FileAccess.file_exists(root + MAPPING_DIR + MAPPING_FILE)

static func retire(root: String) -> Error:
	if not active(root): return OK
	var path := root + MAPPING_DIR + MAPPING_FILE
	return DirAccess.rename_absolute(path, path + ".previous")

static func tool(root: String) -> String:
	var release := root + RELEASE_TOOL
	if FileAccess.file_exists(release): return release
	var debug := root + DEBUG_TOOL
	if FileAccess.file_exists(debug): return debug
	var bundled := root.path_join("Kit-Props-Custom-VODKA/bin/facade-native.exe")
	return bundled if FileAccess.file_exists(bundled) else release

static func execute(root: String, args: PackedStringArray, native := "") -> Dictionary:
	var output := []
	var code := OS.execute(tool(root) if native.is_empty() else native, args, output, true)
	var log := str(output[0]).strip_edges() if not output.is_empty() else ""
	var message := MapperI18n.text("Outil de découpe natif indisponible ou interrompu.")
	var notes := PackedStringArray()
	for raw_line in log.split("\n", false):
		var line := raw_line.strip_edges()
		if line.begins_with(RESULT_PREFIX):
			message = line.trim_prefix(RESULT_PREFIX).hex_decode().get_string_from_utf8()
		elif line.begins_with(NOTE_PREFIX):
			notes.append(line.trim_prefix(NOTE_PREFIX).hex_decode().get_string_from_utf8())
		else:
			print(MapperI18n.text("Export de façade · ") + line)
	return {"code": code, "message": message, "notes": notes}
