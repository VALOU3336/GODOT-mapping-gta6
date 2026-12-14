extends RefCounted

const Bundle = preload("res://scripts/prop_bundle.gd")
const VERSION := "MAPLOADER_WORLD 2"
const DONORS := [
	{"archive": "0b7ffff504c41aa9", "hash": "62709451e88b87d0", "key": "7093332492623251408", "name": "prop_barrier_windsock_01a"},
	{"archive": "c7a32de6a59d60d1", "hash": "9b061bf63eb7f145", "key": "11170646670167241029", "name": "prop_am_gauge_pressure_01a"},
	{"archive": "60175adfb0b320f6", "hash": "5af55abeabde2b50", "key": "6554244607681375056", "name": "prop_am_desk_office_14a"},
]
const DETAIL := [[0, 0, 3], [0, 9, 7], [0, 7, 5], [0, 3, 2], [7, 3, 2], [5, 3, 2], [3, 2, 2]]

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
		return {"error": "Le chargeur accepte 8 192 opérations par export."}
	if groups.size() > DONORS.size():
		return legacy(root, game, staging, data, options_requested, "Cette version peut préparer trois modèles ou tailles distinctes dans un export configurable.")

	var godot := root.path_join("tools/godot/Godot_v4.3-stable_win64_console.exe")
	var native := root.path_join("tools/facade-native/target/release/facade-native.exe")
	var converter := Bundle.tool(root, "openrage-cli-facade.exe")
	var archive := game.path_join("levels.rpf")
	var title := game.path_join("game_scarlett_master.exe")
	for path in [godot, native, converter, archive, title]:
		if not FileAccess.file_exists(path):
			return legacy(root, game, staging, data, options_requested, "Outil du nouvel export introuvable : " + path)
	var job := root.path_join("cache/mapper/jobs/models-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var atlas := ""
	var merged := ""
	var rows := PackedStringArray()
	var available := DONORS.filter(func(d): return not str(data.package).contains(" " + d.name + "\n"))
	var index := 0

	for key in groups:
		var item: Dictionary = groups[key][0].duplicate()
		item.path = str(custom.get(item.model, {}).get("path", ""))
		if item.model == MapperCustomProps.SAMPLE:
			var sample := root.path_join("gta6mapper/data/kenney-box.glb")
			if FileAccess.file_exists(sample): item.path = sample
		if not FileAccess.file_exists(item.path): return {"error": "%s · GLB source introuvable" % item.label}
		item.position = [0.0, 0.0, 0.0]
		item.heading = 0.0
		var folder := job.path_join(str(index))
		var result := model(root, folder, archive, title, godot, native, converter, item, available)
		if not result.error.is_empty():
			return legacy(root, game, staging, data, options_requested, result.error + "\nJournal de préparation\n" + job)
		available.erase(result.donor)
		if atlas.is_empty():
			atlas = result.atlas
		elif FileAccess.get_sha256(atlas) != FileAccess.get_sha256(result.atlas):
			return {"error": "Les modèles de cet export doivent partager la même texture diffuse."}
		if merged.is_empty():
			merged = result.overlay
		else:
			var combined := folder.path_join("combined.rpfmod")
			var check := Bundle.command(folder.path_join("merge.log"), native, ["merge-resource-overlays", archive, title, merged, result.overlay, combined])
			if check.code != 0: return {"error": check.message}
			merged = combined
		for placement: Dictionary in groups[key]:
			var spawn := MapperRuntimeExport.spawn_text(result.donor.key, placement.position, placement.heading, 0, result.donor.name)
			rows.append("P p%s %s %d %d 145" % [str(placement.id).sha256_text().left(24), spawn, int(placement.collision), int(placement.damageable)])
		index += 1

	if DirAccess.copy_absolute(merged, staging.path_join(Bundle.RESOURCE)) != OK or DirAccess.copy_absolute(atlas, staging.path_join(Bundle.DIFFUSE)) != OK:
		return {"error": "Impossible de copier les ressources des props."}
	data.package = VERSION + str(data.package).substr(MapperRuntimeExport.HEADER.length()) + "\n".join(rows) + "\n"
	data.mapping_format = VERSION
	data.count += rows.size()
	return {"error": "", "notes": PackedStringArray(["%d placements personnalisés utilisent %d ressources." % [rows.size(), index]])}

static func legacy(root: String, game: String, staging: String, data: Dictionary, options_requested: bool, reason: String) -> Dictionary:
	if options_requested: return {"error": reason}
	var result := Bundle.prepare(root, game, staging, data)
	if not result.error.is_empty():
		return {"error": reason + "\n" + str(result.error)}
	result.notes.append("Export groupé utilisé. " + reason)
	return result

static func model(root: String, folder: String, archive: String, title: String, godot: String, native: String, converter: String, item: Dictionary, donors: Array) -> Dictionary:
	if donors.is_empty(): return {"error": "Aucune ressource compatible ne reste disponible pour %s." % item.label}
	for grid in DETAIL:
		var work := folder.path_join("%d-%d-%d" % grid)
		var plan := work.path_join("mesh.json")
		var settings := {"anchor": [0.0, 0.0, 0.0], "props": [item], "grid_levels": grid, "collision_slots": 3}
		if MapperDocument.write_atomic(plan, JSON.stringify(settings)) != OK:
			return {"error": "Impossible de préparer %s." % item.label}
		var baked := Bundle.command(work.path_join("mesh.log"), godot, ["--headless", "--path", root.path_join("gta6mapper"), "--script", "res://scripts/bake_prop_bundle.gd", "--", plan])
		if baked.code != 0: return {"error": "%s · conversion du GLB refusée. %s" % [item.label, baked.message]}
		for donor: Dictionary in donors:
			var setup := work.path_join(donor.name)
			if DirAccess.make_dir_recursive_absolute(setup) != OK: return {"error": "Dossier de conversion inaccessible."}
			var current := setup.path_join("donor.zdr")
			if Bundle.command(setup.path_join("donor.log"), native, ["extract-prop-donor", archive, title, donor.archive, donor.hash, current]).code != 0:
				continue
			for i in 3:
				var next := setup.path_join("lod%d.zdr" % i)
				var result := Bundle.command(setup.path_join("lod%d.log" % i), converter, ["model", "replace", current, "--geometry", "%d/0/0" % i, "--from", work.path_join("lod%d.glb" % i), "--out", next, "--fill-missing"])
				if result.code != 0:
					current = ""
					break
				current = next
			if current.is_empty(): continue
			var overlay := setup.path_join(Bundle.RESOURCE)
			var packed := Bundle.command(setup.path_join("native.log"), native, ["pack-prop-donor", archive, title, donor.archive, donor.hash, current, work.path_join("collisions.txt"), overlay])
			if packed.code == 0:
				return {"error": "", "overlay": overlay, "atlas": work.path_join(Bundle.DIFFUSE), "donor": donor}
	return {"error": "%s dépasse les ressources compatibles." % item.label}
