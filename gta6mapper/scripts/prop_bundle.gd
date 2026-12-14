extends RefCounted

const RESOURCE := "props.rpfmod"
const DIFFUSE := "props-albedo.png"
const LAUNCH := "Lancer le mapping.ps1"
const DONOR := "prop_barrier_windsock_01a"
const DONOR_KEY := "7093332492623251408"

static func prepare(root: String, game: String, staging: String, data: Dictionary) -> Dictionary:
	if data.placements.any(func(item): return item.model == DONOR):
		return {"error": "Le modèle manche à air est réservé au lot de props de cet export."}
	var native := tool(root, "facade-native.exe")
	var converter := tool(root, "openrage-cli-facade.exe")
	var godot := root.path_join("tools/godot/Godot_v4.3-stable_win64_console.exe")
	var title := game.path_join("game_scarlett_master.exe")
	var archive := game.path_join("levels.rpf")
	var launcher := root.path_join("scripts/launch-prop-mapping.ps1")
	for path in [native, converter, godot, title, archive, launcher]:
		if not FileAccess.file_exists(path): return {"error": "Élément requis pour les props introuvable\n" + path}
	var props: Array = data.props.duplicate(true)
	if props.size() > 12: return {"error": "Le lot personnalisé dépasse la capacité de collision de cet export."}
	var models := MapperCustomProps.models()
	var anchor: Array = props[0].position
	var centre := Vector3(anchor[0], anchor[1], anchor[2])
	for item in props:
		var at := Vector3(item.position[0], item.position[1], item.position[2])
		if at.distance_to(centre) > 30.0:
			return {"error": "%s est à plus de 30 m du premier prop. Ce montage charge les props comme une seule ressource locale." % item.label}
		item.path = str(models.get(item.model, {}).get("path", ""))
		if item.model == MapperCustomProps.SAMPLE:
			var sample := root.path_join("gta6mapper/data/kenney-box.glb")
			if FileAccess.file_exists(sample): item.path = sample
		if not FileAccess.file_exists(item.path): return {"error": "%s · GLB source introuvable" % item.label}
	var job := root.path_join("cache/mapper/jobs/props-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var failure := ""
	for quality in [[0, -1], [1, -1], [2, 0], [2, 1], [2, 2], [3, 0], [3, 1], [3, 3]]:
		var attempt := job.path_join("%d-%d" % quality)
		var plan := attempt.path_join("mesh.json")
		if MapperDocument.write_atomic(plan, JSON.stringify({"anchor": anchor, "props": props, "lod_shift": quality[0], "small_lod": quality[1]})) != OK:
			return {"error": "Impossible de créer le dossier de fabrication des props."}
		var result := build(godot, native, converter, root, archive, title, plan)
		if result.error.is_empty():
			for source in [RESOURCE, DIFFUSE, LAUNCH]:
				var input: String = attempt.path_join(source) if source != LAUNCH else launcher
				if DirAccess.copy_absolute(input, staging.path_join(source)) != OK:
					return {"error": "Impossible de copier les ressources du lot."}
			var row := MapperRuntimeExport.spawn_text(DONOR_KEY, anchor, 0.0, 0, DONOR)
			data.package += "A mapper_props %s\n" % row
			data.count += 1
			return {"error": "", "notes": PackedStringArray(["%d props · un maillage streamé avec collisions par volumes." % props.size()])}
		failure = result.error
		if not result.retry: break
	return {"error": failure + "\nJournal de préparation\n" + job}

static func tool(root: String, name: String) -> String:
	var local := root.path_join("tools/facade-native/target/debug").path_join(name)
	return local if FileAccess.file_exists(local) else root.path_join("tools/facade-native/target/release").path_join(name)

static func command(log: String, program: String, args: PackedStringArray) -> Dictionary:
	var output := []
	var code := OS.execute(program, args, output, true)
	var message := "\n".join(output).strip_edges()
	MapperDocument.write_atomic(log, message)
	return {"code": code, "message": message}

static func build(godot: String, native: String, converter: String, root: String, archive: String, title: String, plan: String) -> Dictionary:
	var work := plan.get_base_dir()
	var baked := command(work.path_join("mesh.log"), godot, ["--headless", "--path", root.path_join("gta6mapper"), "--script", "res://scripts/bake_prop_bundle.gd", "--", plan])
	if baked.code != 0:
		var body = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json"))) if FileAccess.file_exists(work.path_join("mesh-result.json")) else null
		return {"retry": false, "error": str(body.error) if body is Dictionary else "La conversion Godot des props a échoué."}
	var previous := work.path_join("donor.zdr")
	if command(work.path_join("donor.log"), native, ["extract-kenney-box-donor", archive, title, previous]).code != 0:
		return {"retry": false, "error": "Le modèle donneur est inaccessible dans cette version du jeu."}
	for level in 3:
		var next := work.path_join("native-%d.zdr" % level)
		var converted := command(work.path_join("lod-%d.log" % level), converter, ["model", "replace", previous, "--geometry", "%d/0/0" % level, "--from", work.path_join("lod%d.glb" % level), "--out", next, "--fill-missing"])
		if converted.code != 0: return {"retry": true, "error": "Un niveau de détail ne tient pas dans la ressource native."}
		previous = next
	var sealed := command(work.path_join("native.log"), native, ["export-prop-bundle", archive, title, previous, work.path_join("collisions.txt"), work.path_join(RESOURCE)])
	return {"error": "" if sealed.code == 0 else sealed.message, "retry": sealed.message.contains("GPU") or sealed.message.contains("bloc")}
