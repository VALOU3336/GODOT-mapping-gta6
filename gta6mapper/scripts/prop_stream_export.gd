extends RefCounted

const Bundle = preload("res://scripts/prop_bundle.gd")
const PropModels = preload("res://scripts/prop_model_bundle.gd")
const Reuse = preload("res://scripts/prop_stream_reuse.gd")
const PROFILE := "vodka-vise-xbox-1.0.2.1"
const MAX_STREAM_FILES := 128
const MAX_PACKAGE_BYTES := 512 * 1024 * 1024
const REGISTRY_COUNT := 3
const COLLISION_VOLUMES := 16
const FULL_UV := "prop_am_gate_res_06a_frame"
const MATERIALS := [
	"prop_am_aircon_s_01a",
	"prop_barrier_windsock_01a",
	"prop_am_gauge_pressure_01a",
	"prop_am_desk_office_14a",
	# Full two-dimensional UVs on all three streaming levels.
	FULL_UV,
]

static func native_tool(root: String) -> String:
	var kit := root.path_join("Kit-Props-Custom-VODKA/bin/stream/facade-native.exe")
	return kit if FileAccess.file_exists(kit) else Bundle.tool(root, "facade-native.exe", true)

static func prepare(root: String, game: String, staging: String, data: Dictionary, stock_files := 0) -> Dictionary:
	if data.count + data.props.size() > MapperRuntimeExport.MAX_ENTRIES:
		return {"error": MapperI18n.text("Le chargeur accepte 8 192 opérations par export.")}
	var godot := Bundle.baker(root)
	var converter := Bundle.tool(root, "openrage-cli-facade.exe")
	var native := native_tool(root)
	var archive := game.path_join("levels.rpf")
	var title := game.path_join("game_scarlett_master.exe")
	for file in [godot, converter, native, archive, title]:
		if not FileAccess.file_exists(file):
			return {"error": MapperI18n.text("Élément nécessaire à l’export des props introuvable.\n") + file}

	var job := root.path_join("cache/mapper/jobs/stream-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var sources_dir := job.path_join("sources")
	if DirAccess.make_dir_recursive_absolute(sources_dir) != OK:
		return {"error": MapperI18n.text("Impossible de préparer le dossier des GLB source.")}
	var profiles := PropModels.profiles()
	var materials := {}
	for profile: Dictionary in profiles:
		if profile.name in MATERIALS: materials[profile.name] = profile
	var models := MapperCustomProps.models()
	var sources := {}
	var variants := {}
	for placement: Dictionary in data.props:
		var model := str(placement.model)
		if not sources.has(model):
			var file := str(models.get(model, {}).get("path", ""))
			if model == MapperCustomProps.SAMPLE:
				var sample := root.path_join("gta6mapper/data/kenney-box.glb")
				if FileAccess.file_exists(sample): file = sample
			var digest := FileAccess.get_sha256(file) if FileAccess.file_exists(file) else ""
			if digest.is_empty(): return {"error": MapperI18n.text("%s · GLB source illisible.") % placement.label}
			var snapshot := sources_dir.path_join(digest + ".glb")
			if not FileAccess.file_exists(snapshot):
				if DirAccess.copy_absolute(file, snapshot) != OK or FileAccess.get_sha256(snapshot) != digest:
					return {"error": MapperI18n.text("%s · Impossible de figer le GLB source pour cet export.") % placement.label}
			var donor_name := MATERIALS[1] if model == MapperCustomProps.SAMPLE else FULL_UV
			var donor: Dictionary = materials.get(donor_name, {})
			for profile: Dictionary in profiles:
				if profile.preferred == digest and materials.has(profile.name):
					donor = profile
					break
			if donor.is_empty(): return {"error": MapperI18n.text("Profil de matériau du Mapper introuvable.")}
			sources[model] = {"digest": digest, "file": snapshot, "donor": donor}
		var source: Dictionary = sources[model]
		var model_name := "mapper_" + var_to_bytes([source.digest, float(placement.scale), source.donor.hash]).hex_encode().sha256_text().left(28)
		if not variants.has(model_name):
			var item := placement.duplicate()
			item.path = source.file
			item.position = [0.0, 0.0, 0.0]
			item.heading = 0.0
			variants[model_name] = {"item": item, "placements": [], "donor": source.donor}
		variants[model_name].placements.append(placement)
	var variant_count := variants.size()
	var registry_count := mini(REGISTRY_COUNT, variant_count)
	if variant_count + registry_count + stock_files > MAX_STREAM_FILES:
		return {"error": MapperI18n.text("Cet export demande %d variantes de modèle ou de taille, %d registres et %d ressources de façade. Le profil accepte %d fichiers streamés au total.") % [variant_count, registry_count, stock_files, MAX_STREAM_FILES]}

	var stream := staging.path_join("stream")
	if DirAccess.make_dir_recursive_absolute(stream.path_join("addon")) != OK:
		return {"error": MapperI18n.text("Impossible de créer le dossier des ressources streamées.")}
	var rows := PackedStringArray()
	var notes := PackedStringArray()
	var resources := {}
	var donors := {}
	var assets := {}
	var reused := 0
	var settings := {
		"anchor": [0.0, 0.0, 0.0], "grid_levels": [0, 0, 0], "preserve_small_meshes": true,
		"deterministic_lods": true, "local_texture": true, "pack_textures": true,
		"collision_slots": COLLISION_VOLUMES, "collision_boxes_per_prop": COLLISION_VOLUMES, "refine_collisions": true,
	}
	var recipe_key := Reuse.recipe(native, converter, archive, title, settings, profiles)
	var previous_export := Reuse.previous(root, staging.get_base_dir(), recipe_key)
	var names := variants.keys()
	names.sort()
	for model_name: String in names:
		var variant: Dictionary = variants[model_name]
		var item: Dictionary = variant.item
		var donor: Dictionary = variant.donor
		var file := "addon/%s.zdr" % model_name
		var target := stream.path_join(file)
		var asset := Reuse.copy(previous_export, model_name, target)
		if asset.is_empty():
			var work := job.path_join(model_name)
			var plan := work.path_join("mesh.json")
			var input := settings.duplicate()
			input.props = [item]
			if MapperDocument.write_atomic(plan, JSON.stringify(input)) != OK:
				return {"error": MapperI18n.text("Impossible de préparer %s.") % item.label}
			var baked := Bundle.command(work.path_join("mesh.log"), godot, Bundle.bake_args(root, plan))
			if baked.code != 0: return fail(item.label, baked.message, work)
			var candidates := MATERIALS.duplicate()
			candidates.erase(donor.name)
			candidates.push_front(donor.name)
			var packed := {}
			var errors := PackedStringArray()
			for material_name: String in candidates:
				if not materials.has(material_name): continue
				var seed := job.path_join("materiaux").path_join(material_name + ".zdr")
				if not donors.has(material_name):
					donors[material_name] = PropModels.extract_donor(seed, archive, title, native, materials[material_name]).error
				if not str(donors[material_name]).is_empty():
					errors.append("%s · %s" % [material_name, donors[material_name]])
					continue
				var converted := PropModels.convert_lods(work, archive, title, native, converter, materials[material_name], seed)
				if converted.is_empty():
					errors.append(MapperI18n.text("%s · conversion des niveaux de détail refusée") % material_name)
					continue
				packed = Bundle.command(converted.get_base_dir().path_join("ressource.log"), native, ["pack-stream-prop",
					converted, work.path_join("collisions.txt"), work.path_join(Bundle.DIFFUSE), target,
					work.path_join("lod0.glb"), work.path_join("lod1.glb"), work.path_join("lod2.glb")])
				if packed.code == 0: break
				errors.append("%s · %s" % [material_name, packed.message])
				if FileAccess.file_exists(target):
					return fail(item.label, packed.message, work)
			if packed.get("code", -1) != 0:
				return fail(item.label, MapperI18n.text("Aucun matériau natif compatible.\n") + "\n".join(errors), work)
			var key := ""
			for line: String in str(packed.message).split("\n", false):
				if line.begins_with("model-key "): key = line.trim_prefix("model-key ").strip_edges()
			if not MapperRuntimeExport.key_valid(key): return fail(item.label, MapperI18n.text("Identifiant natif de modèle invalide."), work)
			var report = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json")))
			asset = {"key": key, "emission_omitted": report is Dictionary and report.get("emission_omitted", false)}
		else:
			reused += 1
		assets[model_name] = asset
		resources["stream/" + file] = "RSC8-ZDR"
		for placement: Dictionary in variant.placements:
			var spawn := MapperRuntimeExport.spawn_text(asset.key, placement.position, placement.heading, 0, model_name)
			rows.append("P p%s %s %d %d 145" % [str(placement.id).sha256_text().left(24), spawn, int(placement.collision), int(placement.damageable)])
		if asset.get("emission_omitted", false):
			notes.append(MapperI18n.text("%s · la couleur du matériau émissif est conservée. Le profil de jeu ne reproduit pas sa lumière.") % item.label)

	var packed := Bundle.command(job.path_join("registres.log"), native, ["pack-stream-registries", archive, title, stream])
	if packed.code != 0: return {"error": packed.message + MapperI18n.text("\nJournal de préparation\n") + job}
	for name in DirAccess.get_files_at(stream):
		if name.ends_with(".ztyp"): resources["stream/" + name] = "RSC8-ZTYP"
	data.package = PropModels.VERSION + str(data.package).substr(MapperRuntimeExport.HEADER.length()) + "\n".join(rows) + "\n"
	data.mapping_format = PropModels.VERSION
	data.count += rows.size()
	notes.insert(0, MapperI18n.text("%d placements personnalisés utilisent %d maillages avec leurs textures embarquées.") % [rows.size(), variants.size()])
	if reused > 0: notes.append(MapperI18n.text("%d ressources reprises du dernier export après vérification de leur empreinte.") % reused)
	return {"error": "", "resources": resources, "notes": notes, "reuse": {"recipe": recipe_key, "assets": assets}}

static func verify(root: String, game: String, staging: String) -> Dictionary:
	var output := []
	var code := OS.execute(native_tool(root), ["verify-stream-package", game.path_join("levels.rpf"),
		game.path_join("game_scarlett_master.exe"), staging.path_join("stream"), staging.path_join(MapperRuntimeExport.FILE)], output, true)
	return {"code": code, "message": MapperPlotExport.readable("\n".join(output)).strip_edges()}

static func verify_stock(root: String, game: String, stock: String) -> Dictionary:
	var output := []
	var code := OS.execute(native_tool(root), ["verify-stream-facades", game.path_join("levels.rpf"), game.path_join("game_scarlett_master.exe"), stock], output, true)
	return {"code": code, "message": MapperPlotExport.readable("\n".join(output)).strip_edges()}

static func fail(label: String, message: String, work: String) -> Dictionary:
	return {"error": MapperI18n.text("%s · %s\nJournal de préparation\n%s") % [label, message, work]}
