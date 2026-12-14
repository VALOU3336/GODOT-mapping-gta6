extends RefCounted

const GAME_BUILD := "xbox-series-1.0.2.1"
const MANIFEST := "manifest.json"
const PropBundle = preload("res://scripts/prop_bundle.gd")

static func run(root: String, source: String, parent: String, name: String, rows: PackedStringArray, data: Dictionary) -> Dictionary:
	var directory := DirAccess.open(parent)
	if directory == null: return {"error": "Le dossier choisi est inaccessible."}
	var destination := directory.get_current_dir().simplify_path()
	var game := source.replace("\\", "/").simplify_path().trim_suffix("/").to_lower()
	var lower_destination := destination.trim_suffix("/").to_lower()
	if not game.is_empty() and (lower_destination == game or lower_destination.begins_with(game + "/")):
		return {"error": "Choisis un dossier en dehors de l’installation du jeu."}

	var staging := destination.path_join(".gta6-export-%d-%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()])
	var created := DirAccess.make_dir_absolute(staging)
	if created != OK: return {"error": "Création du dossier d’export impossible. " + error_string(created)}
	var bundle := prepare(root, source, staging, name, rows, data.duplicate(true))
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
		return {"error": "Publication du dossier impossible. " + error_string(moved)}
	bundle.path = folder
	return bundle

static func prepare(root: String, source: String, staging: String, name: String, rows: PackedStringArray, data: Dictionary) -> Dictionary:
	var files := {MapperRuntimeExport.FILE: MapperRuntimeExport.HEADER}
	var notes := PackedStringArray()
	var has_props: bool = not data.get("props", []).is_empty()
	if has_props:
		if not rows.is_empty(): return {"error": "Ce montage ne combine pas encore les props et les ouvertures de façade dans le même paquet."}
		var prepared := PropBundle.prepare(root, source, staging, data)
		if not str(prepared.error).is_empty(): return prepared
		files[PropBundle.RESOURCE] = "RPF9OVL1"
		files[PropBundle.DIFFUSE] = "PNG"
		notes = prepared.notes
		var batch := "@echo off\r\npowershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%~dp0Lancer le mapping.ps1\" %*\r\nif errorlevel 1 pause\r\n"
		if MapperDocument.write_atomic(staging.path_join("Jouer avec ce mapping.bat"), batch) != OK:
			return {"error": "Impossible d’écrire le lanceur du mapping."}
	if not rows.is_empty():
		var facade_file := MapperFacadeExport.MAPPING_FILE.get_file()
		var native := prepare_facades(root, source, rows, staging.path_join(facade_file))
		if not str(native.error).is_empty(): return native
		files[facade_file] = "RPF9OVL1"
		notes = native.notes

	var saved := MapperRuntimeExport.save_package(staging, data, name)
	if saved.error != OK or saved.mirrors != OK:
		return {"error": "Écriture des placements impossible. " + error_string(saved.error if saved.error != OK else saved.mirrors)}

	var entries := []
	for file in files:
		var path := staging.path_join(file)
		var content := FileAccess.open(path, FileAccess.READ)
		if content == null: return {"error": "Fichier exporté introuvable. " + str(file)}
		var size := content.get_length()
		content.close()
		var digest := FileAccess.get_sha256(path)
		if digest.is_empty(): return {"error": "Vérification du fichier impossible. " + str(file)}
		entries.append({"name": file, "format": files[file], "size": size, "sha256": digest})

	var manifest := {"schema": 1, "gameBuild": GAME_BUILD, "files": entries}
	if has_props: manifest.customProps = data.props
	var runtime := {}
	var executable := root.path_join("vodka.exe" if has_props else "vodka-tequesta-compact.exe")
	var loader := root.path_join("mods/MapLoader.asi")
	if FileAccess.file_exists(executable): runtime["vodkaSha256" if has_props else "vodkaCompactSha256"] = FileAccess.get_sha256(executable)
	if FileAccess.file_exists(loader): runtime.mapLoaderSha256 = FileAccess.get_sha256(loader)
	if not runtime.is_empty(): manifest.runtime = runtime
	manifest.release = "mapping-" + JSON.stringify(manifest).sha256_text().left(24)
	var written := MapperDocument.write_atomic(staging.path_join(MANIFEST), JSON.stringify(manifest, "\t") + "\n")
	if written != OK: return {"error": "Écriture du manifeste impossible. " + error_string(written)}
	return {"error": "", "notes": notes, "props": has_props}

static func prepare_facades(root: String, source: String, rows: PackedStringArray, output: String) -> Dictionary:
	var jobs := root.path_join("cache/mapper/jobs")
	var made := DirAccess.make_dir_recursive_absolute(jobs)
	if made != OK: return {"error": "Dossier de compilation inaccessible. " + error_string(made)}
	# The native compiler uses a hard link to publish its output. Keep that
	# operation on the workspace volume, including exports to removable drives.
	var temporary := jobs.path_join("facades-%d-%d.rpfmod" % [OS.get_process_id(), Time.get_ticks_usec()])
	var native := MapperFacadeExport.prepare(root, source, rows, temporary)
	if native.code != 0: return {"error": str(native.message)}
	var copied := DirAccess.copy_absolute(temporary, output)
	DirAccess.remove_absolute(temporary)
	if copied != OK: return {"error": "Copie du paquet de façades impossible. " + error_string(copied)}
	return {"error": "", "notes": native.notes}

static func discard_staging(path: String) -> void:
	var staging := DirAccess.open(path)
	if staging == null: return
	for file in staging.get_files():
		staging.remove(file)
	DirAccess.remove_absolute(path)
