extends RefCounted

const RESOURCE := "props.rpfmod"
const DIFFUSE := "props-albedo.png"
const LAUNCH := "Lancer le mapping.ps1"
const DONOR := "prop_barrier_windsock_01a"
const DONOR_KEY := "7093332492623251408"
const COLLISION_SLOTS := 12

static func prepare(root: String, game: String, staging: String, data: Dictionary) -> Dictionary:
	if data.stock_dependencies.has(DONOR) or data.stock_dependencies.has(DONOR_KEY):
		return {"error": MapperI18n.text("Le modèle manche à air est déjà utilisé par un placement ou une modification du décor de cet export.")}
	var native := tool(root, "facade-native.exe")
	var converter := tool(root, "openrage-cli-facade.exe")
	var godot := baker(root)
	var title := game.path_join("game_scarlett_master.exe")
	var archive := game.path_join("levels.rpf")
	for path in [native, converter, godot, title, archive]:
		if not FileAccess.file_exists(path): return {"error": MapperI18n.text("Élément requis pour les props introuvable\n") + path}
	var props: Array = data.props.duplicate(true)
	if props.size() > COLLISION_SLOTS:
		return {"error": MapperI18n.text("Ce lot contient %d props. La ressource peut conserver une collision par prop pour %d placements au maximum.") % [props.size(), COLLISION_SLOTS]}
	var models := MapperCustomProps.models()
	var anchor: Array = props[0].position
	var centre := Vector3(anchor[0], anchor[1], anchor[2])
	for item in props:
		var at := Vector3(item.position[0], item.position[1], item.position[2])
		if at.distance_to(centre) > 30.0:
			return {"error": MapperI18n.text("%s est à plus de 30 m du premier prop. Ce montage charge les props comme une seule ressource locale.") % item.label}
		item.path = str(models.get(item.model, {}).get("path", ""))
		if item.model == MapperCustomProps.SAMPLE:
			var sample := root.path_join("gta6mapper/data/kenney-box.glb")
			if FileAccess.file_exists(sample): item.path = sample
		if not FileAccess.file_exists(item.path): return {"error": MapperI18n.text("%s · GLB source introuvable") % item.label}
	var job := root.path_join("cache/mapper/jobs/props-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var failure := ""
	var quality_levels := [[0, -1, 0, false], [1, -1, 0, false], [2, 0, 0, false], [2, 1, 0, false], [2, 2, 0, false],
		[3, 0, 0, false], [3, 1, 0, false], [3, 3, 0, false], [3, 0, 7, false], [3, 0, 5, false], [3, 0, 4, false],
		[3, 0, 3, false], [3, 0, 3, true], [3, 0, 2, false], [3, 0, 2, true]]
	var failed_meshes := {}
	for quality in quality_levels:
		var attempt := job.path_join("%d-%d-%d-%d" % [quality[0], quality[1], quality[2], int(quality[3])])
		var plan := attempt.path_join("mesh.json")
		var settings := {"anchor": anchor, "props": props, "lod_shift": quality[0], "small_lod": quality[1],
			"grid": quality[2], "distant_palette": quality[3], "collision_slots": COLLISION_SLOTS}
		if MapperDocument.write_atomic(plan, JSON.stringify(settings)) != OK:
			return {"error": MapperI18n.text("Impossible de créer le dossier de fabrication des props.")}
		var result := build(godot, native, converter, root, archive, title, plan, failed_meshes)
		if result.error.is_empty():
			for source in [RESOURCE, DIFFUSE]:
				if DirAccess.copy_absolute(attempt.path_join(source), staging.path_join(source)) != OK:
					return {"error": MapperI18n.text("Impossible de copier les ressources du lot.")}
			var row := MapperRuntimeExport.spawn_text(DONOR_KEY, anchor, 0.0, 0, DONOR)
			data.package += "A mapper_props %s\n" % row
			data.count += 1
			var notes := PackedStringArray([MapperI18n.text("%d props · un maillage streamé avec collisions par volumes.") % props.size()])
			var stats: Dictionary = result.mesh
			if stats.get("collision_count", 0) < stats.get("requested_collisions", 0):
				notes.append(MapperI18n.text("Collisions ajustées de %d à %d volumes, avec une collision pour chaque placement.") % [stats.requested_collisions, stats.collision_count])
			if stats.get("grid_used", false):
				notes.append(MapperI18n.text("Certains maillages ont été simplifiés pour tenir dans la ressource du jeu."))
			return {"error": "", "notes": notes}
		failure = result.error
		if not result.retry: break
	return {"error": failure + MapperI18n.text("\nJournal de préparation\n") + job}

static func tool(root: String, name: String, release_first := false) -> String:
	var debug := root.path_join("tools/facade-native/target/debug").path_join(name)
	var release := root.path_join("tools/facade-native/target/release").path_join(name)
	var candidates := [release, debug] if release_first else [debug, release]
	candidates.append(root.path_join("Kit-Props-Custom-VODKA/bin").path_join(name))
	for path: String in candidates:
		if FileAccess.file_exists(path): return path
	return candidates[0]

static func baker(root: String) -> String:
	return root.path_join("tools/godot/Godot_v4.3-stable_win64_console.exe") if OS.has_feature("editor") else OS.get_executable_path()

static func bake_args(root: String, plan: String) -> PackedStringArray:
	var args := PackedStringArray(["--headless"])
	if OS.has_feature("editor"): args.append_array(["--path", root.path_join("gta6mapper")])
	args.append_array(["--script", "res://scripts/bake_prop_bundle.gd", "--", plan])
	return args

static func command(log: String, program: String, args: PackedStringArray) -> Dictionary:
	var output := []
	var code := OS.execute(program, args, output, true)
	var message := "\n".join(output).strip_edges()
	MapperDocument.write_atomic(log, message)
	return {"code": code, "message": message}

static func build(godot: String, native: String, converter: String, root: String, archive: String, title: String, plan: String, failed_meshes: Dictionary) -> Dictionary:
	var work := plan.get_base_dir()
	var baked := command(work.path_join("mesh.log"), godot, bake_args(root, plan))
	var report := work.path_join("mesh-result.json")
	var body = JSON.parse_string(FileAccess.get_file_as_string(report)) if FileAccess.file_exists(report) else null
	if baked.code != 0:
		return {"retry": false, "error": str(body.error) if body is Dictionary else MapperI18n.text("La conversion Godot des props a échoué.")}
	var mesh_hashes := PackedStringArray()
	for level in 3: mesh_hashes.append(FileAccess.get_sha256(work.path_join("lod%d.glb" % level)))
	var signature := "/".join(mesh_hashes)
	if failed_meshes.has(signature): return failed_meshes[signature]
	var previous := work.path_join("donor.zdr")
	if command(work.path_join("donor.log"), native, ["extract-kenney-box-donor", archive, title, previous]).code != 0:
		return {"retry": false, "error": MapperI18n.text("Le modèle donneur est inaccessible dans cette version du jeu.")}
	for level in 3:
		var next := work.path_join("native-%d.zdr" % level)
		var converted := command(work.path_join("lod-%d.log" % level), converter, ["model", "replace", previous, "--geometry", "%d/0/0" % level, "--from", work.path_join("lod%d.glb" % level), "--out", next, "--fill-missing"])
		if converted.code != 0:
			var failure := {"retry": true, "error": MapperI18n.text("Un niveau de détail ne tient pas dans la ressource native.")}
			failed_meshes[signature] = failure
			return failure
		previous = next
	var sealed := command(work.path_join("native.log"), native, ["export-prop-bundle", archive, title, previous, work.path_join("collisions.txt"), work.path_join(RESOURCE)])
	var result := {"error": "" if sealed.code == 0 else sealed.message, "retry": sealed.message.contains("GPU") or sealed.message.contains("bloc"), "mesh": body if body is Dictionary else {}}
	if sealed.code != 0: failed_meshes[signature] = result
	return result
