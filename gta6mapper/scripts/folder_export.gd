extends RefCounted

const GAME_BUILD := "xbox-series-1.0.2.1"
const MANIFEST := "manifest.json"
const CURRENT := "exports/current-mapping.txt"
const PropBundle = preload("res://scripts/prop_bundle.gd")
const PropModels = preload("res://scripts/prop_model_bundle.gd")
const StreamProps = preload("res://scripts/prop_stream_export.gd")
const StreamReuse = preload("res://scripts/prop_stream_reuse.gd")

static func run(root: String, source: String, parent: String, name: String, rows: PackedStringArray, data: Dictionary, use_stream_facades := false) -> Dictionary:
	var directory := DirAccess.open(parent)
	if directory == null: return {"error": MapperI18n.text("Le dossier choisi est inaccessible.")}
	var destination := directory.get_current_dir().simplify_path()
	var game := source.replace("\\", "/").simplify_path().trim_suffix("/").to_lower()
	var lower_destination := destination.trim_suffix("/").to_lower()
	if not game.is_empty() and (lower_destination == game or lower_destination.begins_with(game + "/")):
		return {"error": MapperI18n.text("Choisis un dossier en dehors de l’installation du jeu.")}

	var staging := destination.path_join(".gta6-export-%d-%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()])
	var created := DirAccess.make_dir_absolute(staging)
	if created != OK: return {"error": MapperI18n.text("Création du dossier d’export impossible. ") + error_string(created)}
	var bundle := prepare(root, source, staging, name, rows, data.duplicate(true), use_stream_facades)
	if not str(bundle.error).is_empty():
		discard_staging(staging)
		return bundle

	var base := name.strip_edges().validate_filename().replace(".", "_").left(80).strip_edges()
	if base.is_empty(): base = "Mapping"
	base += " - Export"
	var folder := destination.path_join(base)
	var suffix := 2
	while DirAccess.dir_exists_absolute(folder) or FileAccess.file_exists(folder):
		folder = destination.path_join("%s (%d)" % [base, suffix])
		suffix += 1
	var moved := DirAccess.rename_absolute(staging, folder)
	if moved != OK:
		discard_staging(staging)
		return {"error": MapperI18n.text("Publication du dossier impossible. ") + error_string(moved)}
	var stream_cache: Dictionary = bundle.get("streamCache", {})
	if not stream_cache.is_empty():
		StreamReuse.remember(root, folder, stream_cache.recipe, stream_cache.assets)
	bundle.erase("streamCache")
	bundle.path = folder
	return bundle

static func prepare(root: String, source: String, staging: String, name: String, rows: PackedStringArray, data: Dictionary, use_stream_facades := false) -> Dictionary:
	var files := {MapperRuntimeExport.FILE: MapperRuntimeExport.HEADER}
	var notes := PackedStringArray()
	var textures := []
	var stream_cache := {}
	var has_props: bool = not data.get("props", []).is_empty()
	var stream_facades := not rows.is_empty() and (use_stream_facades or OS.get_environment("GTA6_MAPPER_STREAM_FACADES") == "1")
	var stream_props := has_props and (rows.is_empty() or stream_facades)
	var streaming := stream_props or stream_facades
	var stock_files := 0
	var facade_notes := PackedStringArray()
	if stream_facades:
		if DirAccess.make_dir_absolute(staging.path_join("stream")) != OK:
			return {"error": MapperI18n.text("Impossible de créer le dossier des ressources streamées.")}
		var stock := staging.path_join("stream/stock")
		var native := MapperFacadeExport.prepare_stream(root, source, rows, stock, StreamProps.native_tool(root))
		if native.code != 0: return {"error": native.message}
		facade_notes = native.notes
		for filename in DirAccess.get_files_at(stock):
			var format := "STOCK-FACADES1" if filename == "facades.txt" else "RSC8-STOCK-" + filename.get_extension().to_upper()
			files["stream/stock/" + filename] = format
			stock_files += int(format != "STOCK-FACADES1")
		if not has_props:
			data.package = PropModels.VERSION + str(data.package).substr(MapperRuntimeExport.HEADER.length())
			files[MapperRuntimeExport.FILE] = PropModels.VERSION
	if has_props:
		var prepared := StreamProps.prepare(root, source, staging, data, stock_files) if stream_props else PropModels.prepare(root, source, staging, data)
		if not str(prepared.error).is_empty(): return prepared
		files[MapperRuntimeExport.FILE] = data.get("mapping_format", MapperRuntimeExport.HEADER)
		if stream_props:
			files.merge(prepared.resources)
			stream_cache = prepared.reuse
		else:
			files[PropBundle.RESOURCE] = "RPF9OVL1"
			textures = prepared.get("textures", [])
			if textures.is_empty(): files[PropBundle.DIFFUSE] = "PNG"
			for texture in textures: files[texture.file] = "PNG"
		notes.append_array(prepared.notes)
	notes.append_array(facade_notes)
	if not stream_facades and not rows.is_empty():
		var facade_file := MapperFacadeExport.MAPPING_FILE.get_file()
		var facade_path := staging.path_join(facade_file)
		var native := prepare_facades(root, source, rows, facade_path)
		if not str(native.error).is_empty(): return native
		if has_props:
			var prop_path := staging.path_join(PropBundle.RESOURCE)
			var combined := root.path_join("cache/mapper/jobs/combined-%d-%d.rpfmod" % [OS.get_process_id(), Time.get_ticks_usec()])
			var merged := MapperFacadeExport.execute(root, PackedStringArray(["merge-resource-overlays", source.path_join("levels.rpf"), source.path_join("game_scarlett_master.exe"), facade_path, prop_path, combined]))
			if merged.code != 0: return {"error": merged.message}
			var copied := DirAccess.copy_absolute(combined, facade_path)
			DirAccess.remove_absolute(combined)
			if copied != OK or DirAccess.remove_absolute(prop_path) != OK:
				return {"error": MapperI18n.text("Impossible de publier le paquet commun aux props et aux façades.")}
			files.erase(PropBundle.RESOURCE)
		files[facade_file] = "RPF9OVL1"
		notes.append_array(native.notes)

	var launcher := root.path_join("scripts/launch-prop-mapping.ps1")
	var batch := "@echo off\r\npowershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%~dp0Lancer le mapping.ps1\" %*\r\nif errorlevel 1 pause\r\n"
	if DirAccess.copy_absolute(launcher, staging.path_join(PropBundle.LAUNCH)) != OK or MapperDocument.write_atomic(staging.path_join("Jouer avec ce mapping.bat"), batch) != OK:
		return {"error": MapperI18n.text("Impossible d’écrire le lanceur du mapping.")}

	var saved := MapperRuntimeExport.save_package(staging, data, name)
	if saved.error != OK or saved.mirrors != OK:
		return {"error": MapperI18n.text("Écriture des placements impossible. ") + error_string(saved.error if saved.error != OK else saved.mirrors)}
	if streaming:
		var validated := StreamProps.verify(root, source, staging)
		if validated.code != 0: return {"error": validated.message}


	var entries := []
	var bytes := 0
	for file in files:
		var path := staging.path_join(file)
		var content := FileAccess.open(path, FileAccess.READ)
		if content == null: return {"error": MapperI18n.text("Fichier exporté introuvable. ") + str(file)}
		var size := content.get_length()
		content.close()
		bytes += size
		if streaming and bytes > StreamProps.MAX_PACKAGE_BYTES:
			return {"error": MapperI18n.text("Les ressources et placements dépassent les 512 Mio autorisés par le profil de streaming.")}
		var digest := FileAccess.get_sha256(path)
		if digest.is_empty(): return {"error": MapperI18n.text("Vérification du fichier impossible. ") + str(file)}
		entries.append({"name": file, "format": files[file], "size": size, "sha256": digest})
		if files[file] == "RSC8-ZDR":
			var asset: Dictionary = stream_cache.assets[str(file).get_file().get_basename()]
			asset.merge({"size": size, "sha256": digest})

	var manifest := {"schema": 2 if streaming else 1, "gameBuild": GAME_BUILD, "files": entries}
	if has_props and not streaming: manifest.customProps = data.props
	if streaming: manifest.streamProfile = StreamProps.PROFILE
	if not textures.is_empty(): manifest.textures = textures
	var runtime := {}
	var executable := OS.get_environment("GTA6_VODKA_EXE")
	var loader := root.path_join("mods/MapLoader.asi")
	if not textures.is_empty():
		loader = root.path_join("build/maploader/MapLoader-v3.asi")
		if not FileAccess.file_exists(loader): loader = root.path_join("Kit-Props-Custom-VODKA/bin/MapLoader-v3.asi")
	if FileAccess.file_exists(executable): runtime.vodkaSha256 = FileAccess.get_sha256(executable)
	if FileAccess.file_exists(loader): runtime.mapLoaderSha256 = FileAccess.get_sha256(loader)
	if not streaming and not runtime.is_empty(): manifest.runtime = runtime
	manifest.release = "mapping-" + JSON.stringify(manifest).sha256_text().left(24)
	var written := MapperDocument.write_atomic(staging.path_join(MANIFEST), JSON.stringify(manifest, "\t") + "\n")
	if written != OK: return {"error": MapperI18n.text("Écriture du manifeste impossible. ") + error_string(written)}
	return {"error": "", "notes": notes, "props": has_props, "streamCache": stream_cache}

static func prepare_facades(root: String, source: String, rows: PackedStringArray, output: String) -> Dictionary:
	var jobs := root.path_join("cache/mapper/jobs")
	var made := DirAccess.make_dir_recursive_absolute(jobs)
	if made != OK: return {"error": MapperI18n.text("Dossier de compilation inaccessible. ") + error_string(made)}
	# The native compiler uses a hard link to publish its output. Keep that
	# operation on the workspace volume, including exports to removable drives.
	var temporary := jobs.path_join("facades-%d-%d.rpfmod" % [OS.get_process_id(), Time.get_ticks_usec()])
	var native := MapperFacadeExport.prepare(root, source, rows, temporary)
	if native.code != 0: return {"error": str(native.message)}
	var copied := DirAccess.copy_absolute(temporary, output)
	DirAccess.remove_absolute(temporary)
	if copied != OK: return {"error": MapperI18n.text("Copie du paquet de façades impossible. ") + error_string(copied)}
	return {"error": "", "notes": native.notes}

static func discard_staging(path: String) -> void:
	var staging := DirAccess.open(path)
	if staging == null: return
	for file in staging.get_files():
		staging.remove(file)
	for directory in staging.get_directories():
		if staging.is_link(directory):
			staging.remove(directory)
		else:
			discard_staging(path.path_join(directory))
	DirAccess.remove_absolute(path)
