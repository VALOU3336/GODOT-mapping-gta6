extends RefCounted

const Bundle = preload("res://scripts/prop_bundle.gd")
const VERSION := "MAPLOADER_WORLD 3"
const PROFILES := "res://data/prop_resource_profiles.tsv"
const DETAIL := [
	[0, 0, 0], [0, 0, 9], [0, 0, 7], [0, 0, 5], [0, 0, 4], [0, 0, 3],
	[0, 9, 7], [0, 7, 5], [0, 5, 4], [0, 3, 2], [7, 3, 2], [5, 3, 2], [3, 2, 2],
]

static func profiles() -> Array[Dictionary]:
	var rows := FileAccess.get_file_as_string(PROFILES).split("\n", false)
	var result: Array[Dictionary] = []
	if rows.is_empty(): return result
	var fields := rows[0].strip_edges().split("\t")
	for i in range(1, rows.size()):
		var values := rows[i].strip_edges().split("\t")
		if values.size() != fields.size(): return []
		var profile := {}
		for j in fields.size(): profile[fields[j]] = values[j]
		result.append(profile)
	return result

static func available_profiles(stock_dependencies: Dictionary) -> Array[Dictionary]:
	return profiles().filter(func(profile):
		if stock_dependencies.has(profile.name) or stock_dependencies.has(profile.key): return false
		for alias in str(profile.aliases).split(",", false):
			if alias != "-" and stock_dependencies.has(alias): return false
		return true)

static func prepare(root: String, game: String, staging: String, data: Dictionary) -> Dictionary:
	var groups := {}
	var custom := MapperCustomProps.models()
	var options_requested := false
	for item: Dictionary in data.props:
		var key := [str(item.model), float(item.scale)]
		if not groups.has(key): groups[key] = []
		groups[key].append(item)
		options_requested = options_requested or not item.collision or item.damageable
	if data.count + data.props.size() > MapperRuntimeExport.MAX_ENTRIES:
		return {"error": MapperI18n.text("Le chargeur accepte 8 192 opérations par export.")}
	var available := available_profiles(data.stock_dependencies)
	if available.is_empty(): return {"error": MapperI18n.text("Aucun profil de ressource compatible n’est disponible pour cet export.")}
	if groups.size() > available.size():
		return legacy(root, game, staging, data, options_requested,
			MapperI18n.text("Cet export demande %d variantes de modèle ou de taille pour %d ressources disponibles.") % [groups.size(), available.size()])

	var godot := Bundle.baker(root)
	var native := Bundle.tool(root, "facade-native.exe", true)
	var converter := Bundle.tool(root, "openrage-cli-facade.exe")
	var archive := game.path_join("levels.rpf")
	var title := game.path_join("game_scarlett_master.exe")
	for path in [godot, native, converter, archive, title]:
		if not FileAccess.file_exists(path):
			return legacy(root, game, staging, data, options_requested, MapperI18n.text("Outil du nouvel export introuvable : ") + path)
	var job := root.path_join("cache/mapper/jobs/models-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var declared := Bundle.command(job.path_join("profiles.log"), native, ["prop-resource-profiles"])
	if declared.code != 0 or str(declared.message).replace("\r\n", "\n") != FileAccess.get_file_as_string(PROFILES).strip_edges().replace("\r\n", "\n"):
		return {"error": MapperI18n.text("Le moteur de fabrication n’utilise pas les mêmes profils que ce Mapper. Installe le kit multi-textures associé.")}
	var overlays := PackedStringArray()
	var rows := PackedStringArray()
	var notes := PackedStringArray()
	var textures := []
	var jobs: Array[Dictionary] = []
	for key in groups:
		var item: Dictionary = groups[key][0].duplicate()
		item.path = str(custom.get(item.model, {}).get("path", ""))
		if item.model == MapperCustomProps.SAMPLE:
			var sample := root.path_join("gta6mapper/data/kenney-box.glb")
			if FileAccess.file_exists(sample): item.path = sample
		if not FileAccess.file_exists(item.path): return {"error": MapperI18n.text("%s · GLB source introuvable") % item.label}
		item.position = [0.0, 0.0, 0.0]
		item.heading = 0.0
		var digest := FileAccess.get_sha256(item.path)
		var preferred := available.filter(func(d): return d.preferred == digest or (
			item.model == MapperCustomProps.SAMPLE and d.name == "prop_barrier_windsock_01a"))
		jobs.append({"item": item, "placements": groups[key], "preferred": preferred})
	jobs.sort_custom(func(a, b): return not a.preferred.is_empty() and b.preferred.is_empty())

	for index in jobs.size():
		var entry := jobs[index]
		var folder := job.path_join(str(index))
		var preferred: Array = entry.preferred.filter(func(d): return d in available)
		var result := model(root, folder, archive, title, godot, native, converter, entry.item, available, preferred)
		if not result.error.is_empty():
			return {"error": result.error + MapperI18n.text("\nJournal de préparation\n") + job}
		available.erase(result.donor)
		if result.emission_omitted:
			notes.append(MapperI18n.text("%s · la couleur du matériau émissif est conservée. Le profil de jeu ne reproduit pas sa lumière.") % entry.item.label)
		var image := "diffuse-%s.png" % result.donor.texture
		textures.append({"file": image, "source": result.atlas, "key": result.donor.texture, "store": result.donor.store, "model": result.donor.key})
		overlays.append(result.overlay)
		for placement: Dictionary in entry.placements:
			var spawn := MapperRuntimeExport.spawn_text(result.donor.key, placement.position, placement.heading, 0, result.donor.name)
			rows.append("P p%s %s %d %d 145" % [str(placement.id).sha256_text().left(24), spawn, int(placement.collision), int(placement.damageable)])
	if overlays.is_empty(): return {"error": MapperI18n.text("Aucune ressource de prop préparée.")}
	var merged := overlays[0]
	if overlays.size() > 1:
		merged = job.path_join("combined.rpfmod")
		var args := PackedStringArray(["combine-resource-overlays", archive, title, merged])
		args.append_array(overlays)
		var combined := Bundle.command(job.path_join("merge.log"), native, args)
		if combined.code != 0: return {"error": combined.message + MapperI18n.text("\nJournal de préparation\n") + job}
	if DirAccess.copy_absolute(merged, staging.path_join(Bundle.RESOURCE)) != OK:
		return {"error": MapperI18n.text("Impossible de copier les ressources des props.")}
	for texture in textures:
		if DirAccess.copy_absolute(texture.source, staging.path_join(texture.file)) != OK:
			return {"error": MapperI18n.text("Impossible de copier la texture ") + str(texture.file)}
		texture.erase("source")
	data.package = VERSION + str(data.package).substr(MapperRuntimeExport.HEADER.length()) + "\n".join(rows) + "\n"
	data.mapping_format = VERSION
	data.count += rows.size()
	notes.insert(0, MapperI18n.text("%d placements personnalisés utilisent %d modèles avec leurs textures.") % [rows.size(), textures.size()])
	return {"error": "", "textures": textures, "notes": notes}

static func legacy(root: String, game: String, staging: String, data: Dictionary, options_requested: bool, reason: String) -> Dictionary:
	if options_requested: return {"error": reason}
	var result := Bundle.prepare(root, game, staging, data)
	if not result.error.is_empty():
		return {"error": reason + "\n" + str(result.error)}
	result.notes.append(MapperI18n.text("Export groupé utilisé. ") + reason)
	return result

static func model(root: String, folder: String, archive: String, title: String, godot: String, native: String, converter: String, item: Dictionary, donors: Array, preferred: Array) -> Dictionary:
	if donors.is_empty(): return {"error": MapperI18n.text("Aucune ressource compatible ne reste disponible pour %s.") % item.label}
	var prepared := {}
	for candidates in [preferred, donors.filter(func(d): return d not in preferred)]:
		if candidates.is_empty(): continue
		for grid in DETAIL:
			for donor: Dictionary in candidates:
				var color := "" if donor.color == "-" else str(donor.color)
				var profile := "%d-%d-%d-%s-%s-%s" % [grid[0], grid[1], grid[2], donor.boxes, donor.color, donor.lod_mode]
				var work := folder.path_join(profile)
				if not prepared.has(profile):
					var plan := work.path_join("mesh.json")
					var settings := {"anchor": [0.0, 0.0, 0.0], "props": [item], "grid_levels": grid,
						"collision_slots": int(donor.boxes), "collision_boxes_per_prop": int(donor.boxes),
						"preserve_small_meshes": grid == DETAIL[0],
						"deterministic_lods": donor.lod_mode == "deterministic",
						"local_texture": true, "vertex_color": color}
					if MapperDocument.write_atomic(plan, JSON.stringify(settings)) != OK:
						return {"error": MapperI18n.text("Impossible de préparer %s.") % item.label}
					var baked := Bundle.command(work.path_join("mesh.log"), godot, Bundle.bake_args(root, plan))
					if baked.code != 0: return {"error": MapperI18n.text("%s · conversion du GLB refusée. %s") % [item.label, baked.message]}
					var report = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json")))
					prepared[profile] = report.get("emission_omitted", false) if report is Dictionary else false
				var overlay := pack_model(work, archive, title, native, converter, donor)
				if not overlay.is_empty():
					return {"error": "", "overlay": overlay, "atlas": work.path_join(Bundle.DIFFUSE), "donor": donor,
						"emission_omitted": prepared[profile]}
	return {"error": MapperI18n.text("%s dépasse les ressources compatibles.") % item.label}

static func extract_donor(output: String, archive: String, title: String, native: String, donor: Dictionary) -> Dictionary:
	if DirAccess.make_dir_recursive_absolute(output.get_base_dir()) != OK:
		return {"error": MapperI18n.text("Impossible de créer le dossier du matériau natif.")}
	var result := Bundle.command(output.get_basename() + ".log", native, ["extract-prop-donor", archive, title, donor.archive, donor.hash, output])
	return {"error": "" if result.code == 0 else str(result.message) if not str(result.message).is_empty() else MapperI18n.text("Extraction du matériau natif impossible.")}

static func convert_lods(work: String, archive: String, title: String, native: String, converter: String, donor: Dictionary, extracted_donor := "") -> String:
	var setup := work.path_join(donor.name)
	if DirAccess.make_dir_recursive_absolute(setup) != OK: return ""
	var current := extracted_donor
	if current.is_empty():
		current = setup.path_join("donor.zdr")
		if not str(extract_donor(current, archive, title, native, donor).error).is_empty(): return ""
	for i in 3:
		var next := setup.path_join("lod%d.zdr" % i)
		var result := Bundle.command(setup.path_join("lod%d.log" % i), converter, ["model", "replace", current,
			"--geometry", "%d/0/0" % i, "--from", work.path_join("lod%d.glb" % i), "--out", next, "--fill-missing"])
		if result.code != 0: return ""
		current = next
	return current

static func pack_model(work: String, archive: String, title: String, native: String, converter: String, donor: Dictionary) -> String:
	var current := convert_lods(work, archive, title, native, converter, donor)
	if current.is_empty(): return ""
	var setup := current.get_base_dir()
	var overlay := setup.path_join(Bundle.RESOURCE)
	var packed := Bundle.command(setup.path_join("native.log"), native, ["pack-prop-textured", archive, title, donor.archive,
		donor.hash, current, work.path_join("collisions.txt"), overlay])
	return overlay if packed.code == 0 else ""
