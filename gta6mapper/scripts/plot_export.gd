class_name MapperPlotExport
extends RefCounted

# Clears plots and repairs occlusion by editing copies of the game's own files.
# The native tool reads one plan and writes the changed files; the archives stay untouched.
const HEADER := "MAPPER_PLOT\t1"
const BINDINGS := "facades.txt"
const PLOT_BINDINGS := "plot.txt"
const REPORT := "report.json"
# Travels with the replaced files, wherever they are copied, and names the project they come from.
const MARKER := "projet.txt"
const MARKER_FORMAT := "MAPPER-PROJET1"
const MARKER_HEADER := "MAPPER_PROJECT1\t"
const SHARED_LIST := "fichiers-communs.txt"
const LISTED := 4
const FORMAT := "STOCK-BINDINGS2"
const EXTENSIONS := ["zmap", "zbn", "zdr", "zdd"]
const MAX_STOCK_FILES := 96
const MAX_FILE_BYTES := 128 * 1024 * 1024
const MAX_BINDINGS := 32768
const MAX_DELETIONS := 8192
const MAX_VOLUMES := 8192
# VI MP refuses a larger streamed file unless the server raises vimp_stream_max_file_mb.
const SERVER_FILE_BYTES := 64 * 1024 * 1024
# Smaller objects do not hide enough of the game's walls for its occlusion to matter.
const MIN_VOLUME := 1.0
const MAX_SERVER_DEPTH := 8
const MAX_SERVER_FOLDERS := 20000

static func volume(id: String, center: Array, zmin: float, zmax: float, heading: float, half: Array) -> String:
	return "%s\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f\t%.6f" % [id, center[0], center[1], zmin, zmax, fposmod(heading, 360.0), half[0], half[1]]

static func item(model: String, at: Array) -> String:
	return "%s\t%.6f\t%.6f\t%.6f" % [model.to_lower(), at[0], at[1], at[2]]

static func plot_rows(plots: Array, displaced := []) -> PackedStringArray:
	var rows := PackedStringArray()
	for plot in plots:
		rows.append("Z\t" + volume(plot.id, plot.center, float(plot.zmin), float(plot.zmax), float(plot.heading), plot.half))
	var kept := {}
	for plot in plots:
		for entry in plot.keep:
			# The project's own change wins over the box ticked earlier in the plot.
			if displaced.any(func(gone): return gone.model == entry.model and near(gone.position, entry.pos)): continue
			kept["K\t" + item(entry.model, entry.pos)] = true
	rows.append_array(PackedStringArray(kept.keys()))
	return rows

static func near(a: Array, b: Array) -> bool:
	return Vector3(a[0], a[1], a[2]).distance_to(Vector3(b[0], b[1], b[2])) <= MapperPlot.KEEP_TOLERANCE

# `data` is the result of MapperRuntimeExport.build: only what really leaves or enters the game counts.
static func build_plan(doc: MapperDocument, data: Dictionary, bounds: Dictionary) -> Dictionary:
	var plots := doc.enabled_plots()
	var rows := plot_rows(plots, data.displaced)
	var deletions := 0
	var in_plots := []
	for gone in data.displaced:
		# An original at the edge of a plot may be left to a neighbour: its own deletion still counts.
		if deletions + in_plots.size() < MAX_DELETIONS: rows.append("D\tw%s\t%s" % [str(gone.id).sha256_text().left(24), item(gone.model, gone.position)])
		if gone.plot: in_plots.append(gone)
		else: deletions += 1
	var volumes := 0
	var unknown := 0
	var custom := MapperCustomProps.models() if not data.props.is_empty() else {}
	var measured := {}
	for added in data.added:
		var model := str(added.model)
		if not measured.has(model): measured[model] = bounds.get(model, custom_bounds(custom[model].path) if custom.has(model) else AABB())
		var box: AABB = measured[model]
		if box.size.is_zero_approx():
			unknown += 1
			continue
		if volumes >= MAX_VOLUMES: break
		var row := object_volume(added, box)
		if row.is_empty(): continue
		rows.append(row)
		volumes += 1
	return {"rows": rows, "plots": plots.size(), "deletions": deletions, "volumes": volumes, "unknown": unknown, "in_plots": in_plots}

static func object_volume(added: Dictionary, box: AABB) -> String:
	var size := box.size.abs() * float(added.scale)
	if maxf(size.x, maxf(size.y, size.z)) < MIN_VOLUME: return ""
	var heading := float(added.heading)
	var at: Array = added.position
	var middle := Basis(Vector3.UP, deg_to_rad(heading)) * (box.get_center() * float(added.scale))
	var low := float(at[2]) + middle.y - size.y * 0.5
	return "V\ta%s\t" % str(added.id).sha256_text().left(24) + volume("", [float(at[0]) + middle.x, float(at[1]) - middle.z],
		low, low + maxf(size.y, MapperPlot.MIN_HALF * 2.0), heading,
		[clampf(size.x * 0.5, MapperPlot.MIN_HALF, MapperPlot.MAX_HALF), clampf(size.z * 0.5, MapperPlot.MIN_HALF, MapperPlot.MAX_HALF)]).trim_prefix("\t")

# The accessors of a GLB state its bounds: no need to decode meshes and textures.
static func custom_bounds(path: String) -> AABB:
	if path.begins_with("res://"):
		var scene := ResourceLoader.load(path, "PackedScene") as PackedScene
		if scene == null: return AABB()
		var node := scene.instantiate()
		var measured := MapperAssetStore.measure(node)
		node.free()
		return measured
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 24: return AABB()
	var head := file.get_buffer(20)
	if head.decode_u32(0) != MapperCustomProps.GLB_MAGIC or head.decode_u32(16) != MapperCustomProps.GLB_JSON \
			or head.decode_u32(12) > file.get_length() - 20: return AABB()
	var gltf = JSON.parse_string(file.get_buffer(head.decode_u32(12)).get_string_from_utf8())
	if not gltf is Dictionary or not gltf.get("nodes") is Array or not gltf.get("meshes") is Array: return AABB()
	var scenes = gltf.get("scenes", [])
	var first := int(gltf.get("scene", 0))
	var roots: Array = scenes[first].get("nodes", []) if scenes is Array and first < scenes.size() else range(gltf.nodes.size())
	var boxes := []
	for index in roots: node_bounds(gltf, int(index), Transform3D.IDENTITY, boxes, 0)
	if boxes.is_empty(): return AABB()
	var result: AABB = boxes[0]
	for box in boxes: result = result.merge(box)
	return result

static func node_bounds(gltf: Dictionary, index: int, parent: Transform3D, boxes: Array, depth: int) -> void:
	if index < 0 or index >= gltf.nodes.size() or depth > 64: return
	var node: Dictionary = gltf.nodes[index]
	var local := Transform3D.IDENTITY
	var m = node.get("matrix")
	if m is Array and m.size() == 16:
		local = Transform3D(Basis(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]), Vector3(m[8], m[9], m[10])), Vector3(m[12], m[13], m[14]))
	else:
		var t: Array = node.get("translation", [0, 0, 0])
		var r: Array = node.get("rotation", [0, 0, 0, 1])
		var s: Array = node.get("scale", [1, 1, 1])
		local = Transform3D(Basis(Quaternion(r[0], r[1], r[2], r[3]).normalized()) * Basis.from_scale(Vector3(s[0], s[1], s[2])), Vector3(t[0], t[1], t[2]))
	var pose := parent * local
	if node.has("mesh") and int(node.mesh) < gltf.meshes.size():
		for primitive in gltf.meshes[int(node.mesh)].get("primitives", []):
			var accessor := int(primitive.get("attributes", {}).get("POSITION", -1))
			if accessor < 0 or accessor >= gltf.get("accessors", []).size(): continue
			var low = gltf.accessors[accessor].get("min")
			var high = gltf.accessors[accessor].get("max")
			if not low is Array or not high is Array or low.size() != 3 or high.size() != 3: continue
			var start := Vector3(low[0], low[1], low[2])
			boxes.append(pose * AABB(start, Vector3(high[0], high[1], high[2]) - start))
	for child in node.get("children", []): node_bounds(gltf, int(child), pose, boxes, depth + 1)

static func prerequisites(root: String, source: String) -> String:
	if not FileAccess.file_exists(native_tool(root)): return MapperI18n.text("Outil de nettoyage des parcelles introuvable.")
	if source.is_empty() or not FileAccess.file_exists(source.path_join("levels.rpf")): return MapperI18n.text("Archive source introuvable dans le dossier du jeu configuré.")
	if not FileAccess.file_exists(source.path_join("game_scarlett_master.exe")): return MapperI18n.text("Exécutable du jeu source introuvable.")
	# Without the vocabulary most files would have no name, and a plot would be cleared by halves.
	if MapperFacadeExport.names_folder(root).is_empty(): return MapperI18n.text("Noms des fichiers du jeu introuvables : vocabulary.txt manque dans le dossier bin/stream/names du kit.")
	return ""

static func native_tool(root: String) -> String:
	return preload("res://scripts/prop_stream_export.gd").native_tool(root)

static func new_job(root: String) -> String:
	var job := root.path_join("cache/mapper/jobs/plot-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	return job if DirAccess.make_dir_recursive_absolute(job) == OK else ""

# Runs one command of the native tool. Its error is one short French message.
static func call_tool(root: String, source: String, command: String, rows: PackedStringArray, job: String, output: String, bases: PackedStringArray) -> String:
	var missing := prerequisites(root, source)
	if not missing.is_empty(): return missing
	var plan := job.path_join("plan.tsv")
	if MapperDocument.write_atomic(plan, HEADER + "\n" + "\n".join(rows) + "\n") != OK:
		return MapperI18n.text("Impossible de préparer le plan de la parcelle.")
	var args := PackedStringArray([command, source.path_join("levels.rpf"), source.path_join("game_scarlett_master.exe"), plan, output,
		MapperFacadeExport.names_folder(root)])
	if not bases.is_empty():
		# Windows limits a command line to 32,767 characters: a large server has more folders than that.
		var list := job.path_join("bases.txt")
		if MapperDocument.write_atomic(list, "\n".join(bases) + "\n") != OK: return MapperI18n.text("Impossible de préparer le plan de la parcelle.")
		args.append(list)
	var log := []
	var code := OS.execute(native_tool(root), args, log, true)
	var text := readable("\n".join(log)).strip_edges()
	MapperDocument.write_atomic(job.path_join("outil.log"), text)
	if code == -1: return MapperI18n.text("Windows n’a pas pu démarrer l’outil de nettoyage : ") + native_tool(root)
	return "" if code == 0 else failure(text)

# Windows hands a tool's UTF-8 output over as if it were in the ANSI code page: « Contrôle »
# arrives as « ContrÃ´le ». Put the bytes back together when they really are UTF-8.
static func readable(text: String) -> String:
	const HIGH := "€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ"
	var bytes := PackedByteArray()
	var pending := 0
	for i in text.length():
		var code := text.unicode_at(i)
		if code >= 0x80 and (code < 0xa0 or code > 0xff):
			var high := HIGH.find(text[i])
			if high < 0: return text
			code = 0x80 + high
		if (pending > 0) != (code >= 0x80 and code < 0xc0): return text
		if pending > 0: pending -= 1
		elif code >= 0xf5 or code in [0xc0, 0xc1]: return text
		elif code >= 0xc0: pending = 1 if code < 0xe0 else (2 if code < 0xf0 else 3)
		bytes.append(code)
	return bytes.get_string_from_utf8() if pending == 0 else text

static func failure(log: String) -> String:
	# An older tool answers an unknown command with the list of its own.
	if log.contains("install-tequesta <"): return MapperI18n.text("L’outil natif installé est trop ancien pour cette opération. Installe le kit fourni avec cette version du Mapper.")
	var last := ""
	for raw in log.split("\n", false):
		var line := raw.strip_edges()
		if line.begins_with(MapperFacadeExport.RESULT_PREFIX): return line.trim_prefix(MapperFacadeExport.RESULT_PREFIX).hex_decode().get_string_from_utf8()
		if not line.is_empty(): last = line
	return last.left(600) if not last.is_empty() else MapperI18n.text("L’outil de nettoyage s’est arrêté sans message.")

static func inspect(root: String, source: String, rows: PackedStringArray) -> Dictionary:
	var job := new_job(root)
	if job.is_empty(): return {"error": MapperI18n.text("Dossier de compilation inaccessible. ") + root}
	var path := job.path_join("analyse.json")
	var error := call_tool(root, source, "inspect-plot", rows, job, path, PackedStringArray())
	if not error.is_empty(): return {"error": error}
	var report := read_report(path)
	if report.is_empty(): return {"error": MapperI18n.text("Le rapport de l’outil de nettoyage est illisible.")}
	discard(job)
	return {"error": "", "report": report}

static func read_report(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 64 * 1024 * 1024: return {}
	var report = JSON.parse_string(file.get_as_text())
	if not report is Dictionary or report.get("version") != 1: return {}
	for key in ["lowered", "cut", "kept", "files", "warnings"]:
		if not report.get(key) is Array or not report[key].all(func(entry): return entry is Dictionary): return {}
	if not report.get("collisions") is Dictionary or not report.get("occlusion") is Dictionary: return {}
	return report

# Edits the game's files for `plan` and adds them to `stock`, on top of the facades already there.
# On success `undo` puts `stock` back as it was. `files` maps every file of `stock` to its manifest format.
static func apply(root: String, source: String, plan: Dictionary, stock: String, server: Dictionary) -> Dictionary:
	var job := new_job(root)
	if job.is_empty(): return {"error": MapperI18n.text("Dossier de compilation inaccessible. ") + root}
	var output := job.path_join("resultat")
	var bases := PackedStringArray()
	if DirAccess.dir_exists_absolute(stock): bases.append(stock)
	for provider in server.get("providers", []): bases.append(provider.path)
	var error := call_tool(root, source, "clear-plot", plan.rows, job, output, bases)
	if not error.is_empty(): return {"error": error}
	var report := read_report(output.path_join(REPORT))
	var merged := merge(stock, output, job.path_join("avant")) if not report.is_empty() \
		else {"error": MapperI18n.text("Le rapport de l’outil de nettoyage est illisible.")}
	if not str(merged.error).is_empty():
		discard(job)
		return merged
	merged.report = report
	merged.job = job
	merged.notes = describe(report, plan)
	return merged

static func read_bindings(path: String) -> Dictionary:
	var rows := {}
	if not FileAccess.file_exists(path): return rows
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var fields := line.strip_edges().split("\t")
		if fields.size() != 4 or rows.has(fields[0]): return {"": ""}
		rows[fields[0]] = "\t".join(fields)
	return rows

static func stock_file(name: String) -> bool:
	return name.get_extension() in EXTENSIONS and MapperRuntimeExport.safe_token(name.get_basename().trim_prefix("hi@"), 112) \
		and name == name.to_lower() and not name.begins_with("mapper_")

static func merge(stock: String, output: String, backup: String) -> Dictionary:
	var invalid := {"error": MapperI18n.text("Les fichiers produits par l’outil de nettoyage sont incohérents.")}
	var added := read_bindings(output.path_join(PLOT_BINDINGS))
	var names := []
	for name in DirAccess.get_files_at(output):
		if name in [PLOT_BINDINGS, REPORT]: continue
		var file := FileAccess.open(output.path_join(name), FileAccess.READ)
		if not stock_file(name) or not added.has(name) or file == null or file.get_length() > MAX_FILE_BYTES: return invalid
		if file.get_buffer(4).get_string_from_ascii() != "RSC8": return invalid
		names.append(name)
	if names.size() != added.size(): return invalid
	var existed := DirAccess.dir_exists_absolute(stock)
	var bindings := read_bindings(stock.path_join(BINDINGS))
	if bindings.has(""): return invalid
	var undo := {"stock": stock, "backup": backup, "existed": existed, "added": [], "replaced": []}
	for name in names:
		# Both tools read the same archive: a different provenance means mixed game files.
		if bindings.has(name) and bindings[name] != added[name]: return invalid
		undo["replaced" if bindings.has(name) else "added"].append(name)
	bindings.merge(added, true)
	if bindings.size() > MAX_STOCK_FILES:
		return {"error": MapperI18n.text("Cet export modifie %d fichiers du jeu pour %d autorisés. Réduis la parcelle ou sépare le mapping.") % [bindings.size(), MAX_STOCK_FILES]}
	var files := {}
	if names.is_empty(): return {"error": "", "files": files, "undo": undo, "changed": []}
	var ordered := bindings.keys()
	ordered.sort()
	var text := ""
	for name in ordered: text += bindings[name] + "\n"
	if text.length() > MAX_BINDINGS: return invalid
	if DirAccess.make_dir_recursive_absolute(stock) != OK or DirAccess.make_dir_recursive_absolute(backup) != OK:
		return {"error": MapperI18n.text("Impossible de créer le dossier des ressources streamées.")}
	var saved: Array = undo.replaced.duplicate()
	if existed: saved.append(BINDINGS)
	for name in saved:
		if DirAccess.copy_absolute(stock.path_join(name), backup.path_join(name)) != OK:
			return {"error": MapperI18n.text("Copie des ressources de la parcelle impossible.")}
	var failed := false
	for name in names: failed = failed or DirAccess.copy_absolute(output.path_join(name), stock.path_join(name)) != OK
	if failed or MapperDocument.write_atomic(stock.path_join(BINDINGS), text) != OK:
		revert(undo)
		return {"error": MapperI18n.text("Copie des ressources de la parcelle impossible.")}
	for name in ordered: files["stream/stock/" + str(name)] = "RSC8-STOCK-" + str(name).get_extension().to_upper()
	files["stream/stock/" + BINDINGS] = FORMAT
	return {"error": "", "files": files, "undo": undo, "changed": names}

static func revert(undo: Dictionary) -> void:
	var stock: String = undo.stock
	for name in undo.added:
		if FileAccess.file_exists(stock.path_join(name)): DirAccess.remove_absolute(stock.path_join(name))
	for name in undo.replaced: DirAccess.copy_absolute(str(undo.backup).path_join(name), stock.path_join(name))
	if undo.existed:
		if FileAccess.file_exists(str(undo.backup).path_join(BINDINGS)): DirAccess.copy_absolute(str(undo.backup).path_join(BINDINGS), stock.path_join(BINDINGS))
		return
	if FileAccess.file_exists(stock.path_join(BINDINGS)): DirAccess.remove_absolute(stock.path_join(BINDINGS))
	DirAccess.remove_absolute(stock)
	var stream := stock.get_base_dir()
	if DirAccess.get_directories_at(stream).is_empty() and DirAccess.get_files_at(stream).is_empty(): DirAccess.remove_absolute(stream)

static func discard(job: String) -> void:
	for folder in [job.path_join("resultat"), job.path_join("avant"), job]:
		for name in DirAccess.get_files_at(folder) if DirAccess.dir_exists_absolute(folder) else PackedStringArray():
			DirAccess.remove_absolute(folder.path_join(name))
		DirAccess.remove_absolute(folder)

static func number(value: Variant) -> int:
	return int(value) if value is float or value is int else 0

static func describe(report: Dictionary, plan: Dictionary) -> PackedStringArray:
	var notes := PackedStringArray()
	if int(plan.plots) > 0:
		notes.append(MapperI18n.text("Parcelles vidées : %d · %d objet(s) d’origine et %d version(s) lointaine(s) retirés, %d maillage(s) découpé(s), %d volume(s) de collision retiré(s).") % [
			plan.plots, report.lowered.size(), number(report.get("far")), report.cut.size(), number(report.collisions.get("primitives"))])
		notes.append(MapperI18n.text("Le jeu n’a pas toujours de sol sous un bâtiment : pose un sol dans ton mapping, sinon les joueurs tombent à cet endroit."))
	var occluders := number(report.occlusion.get("triangles")) + number(report.occlusion.get("boxes"))
	if occluders > 0: notes.append(MapperI18n.text("Occlusion corrigée : %d élément(s) invisibles du jeu retirés pour que le décor ne disparaisse plus autour du mapping.") % occluders)
	if int(plan.plots) == 0 and not report.lowered.is_empty():
		notes.append(MapperI18n.text("Retirés dans les fichiers du jeu : %d objet(s) d’origine et %d version(s) lointaine(s).") % [report.lowered.size(), number(report.get("far"))])
	# These are the only leftovers a player notices: whole objects standing where the plot is empty.
	var stuck: Array = report.kept.filter(func(entry): return entry.get("reason") in ["depth", "unreadable"])
	if not stuck.is_empty():
		notes.append(MapperI18n.text("Toujours visibles dans le jeu, impossibles à retirer : ") + listed(stuck.map(func(entry): return "%s (%s)" % [entry.get("name", ""), reason_text(str(entry.get("reason", "")))])))
	var edge: Array = report.kept.filter(func(entry): return entry.get("reason") == "edge")
	if not edge.is_empty():
		notes.append(MapperI18n.text("Debout au bord de la parcelle, laissés en place : ") + listed(edge.map(func(entry): return entry.get("name", ""))))
	notes.append_array(warnings(report))
	for gone in plan.get("in_plots", []):
		if lowered(report, gone): continue
		if gone.has("mask"): notes.append(MapperI18n.text("%s · laissé dans les fichiers du jeu par la parcelle, masqué pendant le jeu comme une suppression simple.") % gone.label)
		else: notes.append(MapperI18n.text("%s · supprimé dans le projet mais laissé en place par la parcelle. Agrandis-la ou abaisse son sol.") % gone.label)
	return notes

static func lowered(report: Dictionary, gone: Dictionary) -> bool:
	return report.lowered.any(func(entry): return str(entry.get("model", "")).to_lower() == str(gone.model).to_lower() and near(position(entry), gone.position))

# Gives back its runtime mask to every deleted original the game files leave in a plot.
static func mask_leftovers(data: Dictionary, report: Dictionary) -> void:
	for gone in data.get("displaced", []):
		if not gone.plot or not gone.has("mask") or lowered(report, gone): continue
		if int(data.count) + data.props.size() >= MapperRuntimeExport.MAX_ENTRIES: return
		data.package = str(data.package) + gone.mask + "\n"
		data.stock_dependencies[gone.name] = true
		data.count += 1
		data.masks += 1

static func position(entry: Dictionary) -> Array:
	var result := []
	for key in ["x", "y", "z"]: result.append(float(entry[key]) if MapperWorldEdit.numeric(entry.get(key)) else INF)
	return result

static func warnings(report: Dictionary) -> PackedStringArray:
	var details := {}
	for warning in report.warnings:
		var code := str(warning.get("code", ""))
		if not details.has(code): details[code] = []
		details[code].append(str(warning.get("detail", "")).left(200))
	var lines := PackedStringArray()
	for code in details:
		var all: Array = details[code].filter(func(detail): return detail != "")
		var line := warning_text(code)
		if not all.is_empty(): line += " " + listed(all)
		lines.append(line)
	return lines

static func warning_text(code: String) -> String:
	match code:
		"shared_model": return MapperI18n.text("Maillage au bord de la parcelle, utilisé ailleurs aussi, laissé entier :")
		"unknown_name": return MapperI18n.text("Fichier du jeu au nom inconnu, impossible à remplacer :")
		"partial_far": return MapperI18n.text("Version lointaine commune à plusieurs bâtiments, découpée face par face :")
		"straddling_faces": return MapperI18n.text("Faces à cheval sur le bord de la parcelle, laissées en place :")
		"collision_kept": return MapperI18n.text("Collision laissée en place :")
		"collision_stuck": return MapperI18n.text("Collisions invisibles impossibles à retirer dans la parcelle, avec leur nombre :")
		"ground_lost": return MapperI18n.text("Le sol du jeu a disparu par endroits, pose un sol à toi. Surface :")
		"kept_cut": return MapperI18n.text("Objet à garder, mais déjà découpé par une autre ressource du serveur, avec le nombre de faces :")
		"building_deleted": return MapperI18n.text("Bâtiment supprimé seul, ses collisions restent. Utilise Modifier la ville > « Vider une parcelle » :")
		"not_found": return MapperI18n.text("Objet d’origine introuvable dans les fichiers du jeu :")
		"too_many_files": return MapperI18n.text("Trop de fichiers du jeu à modifier :")
	return code + " :"

# Why the tool left an original where it was.
static func reason_text(reason: String) -> String:
	match reason:
		"asked": return MapperI18n.text("gardé à ta demande")
		"edge": return MapperI18n.text("à cheval sur le bord")
		"shared": return MapperI18n.text("au bord et utilisé ailleurs aussi")
		"far": return MapperI18n.text("version lointaine commune avec des voisins")
		"alone": return MapperI18n.text("version lointaine sans objet proche")
		"interior": return MapperI18n.text("élément d’un intérieur")
		"depth": return MapperI18n.text("trop haut pour être retiré")
		"unreadable": return MapperI18n.text("modèle illisible")
	return reason

# The stream folders of the server that already replace files of the game. A resource made by an
# earlier export of the same project is left out: its changes must not survive in the new one.
# `problem` says why some of them may be missing.
static func server_files(folder: String, project: String) -> Dictionary:
	var providers := []
	var previous := PackedStringArray()
	if folder.is_empty(): return {"providers": providers, "previous": previous, "problem": ""}
	if not DirAccess.dir_exists_absolute(folder): return {"providers": providers, "previous": previous,
		"problem": MapperI18n.text("Dossier des ressources du serveur introuvable : %s. Les fichiers déjà modifiés par tes autres ressources n’ont pas été repris. Corrige-le dans les Paramètres.") % folder}
	var pending := [[folder.replace("\\", "/").simplify_path(), 0]]
	var visited := 0
	while not pending.is_empty() and visited < MAX_SERVER_FOLDERS:
		var next: Array = pending.pop_front()
		var path: String = next[0]
		visited += 1
		if path.get_file().to_lower() == "stream":
			var names := stream_names(path, 0)
			var origin := str(names.get("", ""))
			names.erase("")
			if names.is_empty(): continue
			var resource := path.get_base_dir()
			if origin.is_empty() and FileAccess.file_exists(resource.path_join("manifest.json")):
				var manifest = JSON.parse_string(FileAccess.get_file_as_string(resource.path_join("manifest.json")))
				if manifest is Dictionary: origin = str(manifest.get("projectId", ""))
			if not project.is_empty() and origin == project:
				previous.append(resource.get_file())
			else:
				providers.append({"resource": resource.get_file(), "path": path, "names": names})
			continue
		if next[1] >= MAX_SERVER_DEPTH: continue
		var directory := DirAccess.open(path)
		if directory == null: continue
		var children := directory.get_directories()
		children.sort()
		for child in children:
			if not child.begins_with(".") and child != "node_modules" and not directory.is_link(child): pending.append([path.path_join(child), next[1] + 1])
	providers.sort_custom(func(a, b): return a.path < b.path)
	return {"providers": providers, "previous": previous, "problem": "" if pending.is_empty()
		else MapperI18n.text("Le dossier des ressources du serveur contient plus de %d dossiers : la suite n’a pas été lue. Indique un dossier plus précis dans les Paramètres.") % MAX_SERVER_FOLDERS}

static func write_marker(stock: String, project: String) -> Error:
	return MapperDocument.write_atomic(stock.path_join(MARKER), MARKER_HEADER + project + "\n")

static func read_marker(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 128: return ""
	var text := file.get_as_text().strip_edges()
	var project := text.trim_prefix(MARKER_HEADER)
	return project if text.begins_with(MARKER_HEADER) and MapperDocument.valid_project_id(project) else ""

# The names a stream folder provides. The empty key holds the project they come from, when it is known.
static func stream_names(path: String, depth: int) -> Dictionary:
	var names := {}
	var directory := DirAccess.open(path)
	if directory == null: return names
	for name in directory.get_files():
		if stock_file(name.to_lower()): names[name.to_lower()] = true
		elif name.to_lower() == MARKER:
			var project := read_marker(path.path_join(name))
			if not project.is_empty(): names[""] = project
	# What is in an addon folder is a new model, never a file of the game.
	for child in directory.get_directories():
		if depth < 4 and child.to_lower() != "addon" and not directory.is_link(child): names.merge(stream_names(path.path_join(child), depth + 1))
	return names

# `stock` holds the names this export provides, `reused` those that started from the server's version.
# `shared` receives the lines of the complete list when a note cannot name every file.
static func server_notes(server: Dictionary, stock: Array, reused: Array, shared := []) -> PackedStringArray:
	var notes := PackedStringArray()
	var lines := []
	var long := false
	for resource in server.get("previous", []):
		notes.append(MapperI18n.text("La ressource « %s » vient d’un export précédent de ce projet : remplace son dossier stream/ par le nouveau. Si c’est un autre mapping, né d’un « Enregistrer sous… », garde le sien : ses modifications n’ont pas été reprises ici.") % resource)
	var taken := {}
	for provider in server.get("providers", []):
		var added := []
		var replaced := []
		for name in stock:
			if not provider.names.has(name): continue
			if name in reused and not taken.has(name): added.append(name)
			else: replaced.append(name)
			taken[name] = true
		for name in added + replaced: lines.append("%s\t%s" % [provider.resource, name])
		long = long or maxi(added.size(), replaced.size()) > LISTED
		if not added.is_empty():
			notes.append(MapperI18n.text("La ressource « %s » fournit déjà %s : ses modifications sont reprises dans ce mapping. Dans VI MP, la première ressource démarrée gagne : démarre ce mapping avant elle ou retire ces fichiers de son dossier stream/.") % [provider.resource, listed(added)])
		if not replaced.is_empty():
			notes.append(MapperI18n.text("La ressource « %s » fournit aussi %s, sans que ses modifications aient pu être reprises. Dans VI MP, seule la première ressource démarrée est prise en compte.") % [provider.resource, listed(replaced)])
	if long:
		shared.append_array(lines)
		notes.append(MapperI18n.text("La liste complète des fichiers communs est dans « %s », dans le dossier exporté.") % SHARED_LIST)
	return notes

static func listed(names: Array) -> String:
	var text := ", ".join(PackedStringArray(names.slice(0, LISTED)))
	return text + MapperI18n.text(" et %d autre(s)") % (names.size() - LISTED) if names.size() > LISTED else text
