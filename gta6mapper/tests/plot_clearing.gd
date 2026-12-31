extends SceneTree

# Plots, automatic occlusion and their export, with a stand-in for the native tool.
const FolderExport = preload("res://scripts/folder_export.gd")
const COMPILER := "C:/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe"
const WALL := "0d7960c3"

var failed := 0
var fake := ""
var kit := ""
var game := ""

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failed += 1

func mode(value: String) -> void:
	MapperDocument.write_atomic(kit.path_join("mode.txt"), value)

func original(doc: MapperDocument, model: String, label: String, at: Array) -> String:
	var pose := Transform3D(Basis.IDENTITY, Vector3(at[0], at[2], -at[1]))
	var id := MapperWorldEdit.identity(model, pose)
	doc.world_edits[id] = MapperWorldEdit.make_record(model, label, pose)
	return id

func sample_plot(id := "p1") -> Dictionary:
	return MapperPlot.make(id, "Parcelle 1", [100.0, 200.0], [10.0, 5.0], 2.0, 14.0, 30.0)

func fields(row: String) -> PackedStringArray:
	return row.split("\t")

func numbers(row: String, from: int, expected: Array) -> bool:
	var values := fields(row)
	if values.size() != from + expected.size(): return false
	for i in expected.size():
		if absf(float(values[from + i]) - float(expected[i])) > 0.0002: return false
	return true

func only(rows: PackedStringArray, kind: String) -> Array:
	return Array(rows).filter(func(row): return row.begins_with(kind + "\t"))

func manifest(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path.path_join("manifest.json")))

func content(path: String) -> String:
	return FileAccess.get_file_as_string(path)

func test_document(catalogue: Dictionary) -> void:
	var doc := MapperDocument.new()
	doc.checkpoint()
	var plot := sample_plot()
	plot.keep = [{"model": WALL, "name": "ss_13_wall", "pos": [101.0, 200.0, 5.0]}]
	doc.plots.append(plot)
	doc.undo()
	check(doc.plots.is_empty(), "Undo removes a plot")
	doc.redo()
	check(doc.plots.size() == 1 and doc.plots[0] == plot, "Redo restores a plot and its kept objects")
	var loaded := MapperDocument.new()
	check(loaded.load_text(doc.project_json(), catalogue) and loaded.plots == doc.plots, "A project keeps its plots")
	check(loaded.load_text('{"version":3,"objects":[]}', catalogue) and loaded.plots.is_empty(), "A project without plots still opens")
	var changes := {
		"id": "p 1", "name": "", "center": [1.0], "half": [0.01, 5.0], "zmin": 14.0, "heading": "30", "enabled": 1, "keep": [{"model": "wall"}],
	}
	var refused := 0
	for key in changes:
		var wrong := sample_plot()
		wrong[key] = changes[key]
		if not loaded.load_text(JSON.stringify({"objects": [], "plots": [wrong]}), catalogue): refused += 1
	check(refused == changes.size() and not loaded.error.is_empty(), "Every invalid plot field is refused")
	var keeping := func(model: String) -> bool:
		var wanted := sample_plot()
		wanted.keep = [{"model": model, "name": "a", "pos": [1.0, 2.0, 3.0]}]
		return loaded.load_text(JSON.stringify({"objects": [], "plots": [wanted]}), catalogue)
	check(not keeping.call("-1234567") and not keeping.call("+1234567") and not keeping.call("0x123456") and not keeping.call("0d7960c"), "A kept model is eight hexadecimal digits")
	check(keeping.call(WALL.to_upper()) and loaded.plots[0].keep[0].model == WALL, "A kept model written in capitals is the same model")
	check(not loaded.load_text(JSON.stringify({"objects": [], "plots": [sample_plot(), sample_plot()]}), catalogue), "Two plots cannot share an identifier")
	check(not MapperPlot.valid_list(range(65).map(func(i): return sample_plot("p%d" % i))), "More than 64 plots are refused")
	check(loaded.load_text(doc.project_json(), catalogue) and loaded.project_id == doc.project_id and MapperDocument.valid_project_id(doc.project_id)
		and MapperDocument.new().project_id != doc.project_id, "A project keeps its own identifier")
	loaded.load_text('{"version":3,"objects":[]}', catalogue)
	var first := loaded.project_id
	loaded.load_text('{"version":3,"objects":[],"project_id":"../autre"}', catalogue)
	var second := loaded.project_id
	loaded.load_text('{"version":3,"objects":[]}', catalogue)
	check(first == loaded.project_id and MapperDocument.valid_project_id(first) and MapperDocument.valid_project_id(second) and second != first,
		"An older project gets the same identifier each time it is opened")

func test_geometry() -> void:
	var plot := sample_plot()
	var u := Vector2(cos(deg_to_rad(30)), sin(deg_to_rad(30)))
	# Game coordinates: 9.9 m along the box's own x axis, then the same distance across it.
	check(MapperPlot.contains(plot, Vector3(100 + u.x * 9.9, 5, -(200 + u.y * 9.9))), "The heading turns the plot counter-clockwise in the game")
	check(not MapperPlot.contains(plot, Vector3(100 - u.y * 9.9, 5, -(200 + u.x * 9.9))), "The short side stays short")
	check(not MapperPlot.contains(plot, Vector3(100, 2.0, -200)) and MapperPlot.contains(plot, Vector3(100, 2.1, -200)), "The ground is not in the plot")
	# A tree of 24 m whose trunk is in the plot, then beside it, and a fence placed by its end.
	var tree := AABB(Vector3(-10, 0, -12), Vector3(24, 16, 24))
	var at := func(along: float, up := 1.8) -> Transform3D: return Transform3D(Basis.IDENTITY, Vector3(100 + u.x * along, up, -(200 + u.y * along)))
	check(MapperPlot.stands(plot, tree, at.call(0.0)) and not MapperPlot.stands(plot, tree, at.call(11.0)) and not MapperPlot.stands(plot, tree, at.call(0.0, 15.0)), "A tree stands where its trunk is")
	check(MapperPlot.hides([plot], WALL, tree, at.call(0.0), true) and not MapperPlot.hides([plot], WALL, tree, at.call(0.0)), "Only what is no piece of a building goes by its foot")
	check(not MapperPlot.stands(plot, AABB(Vector3(0, 0, -0.1), Vector3(8, 2, 0.2)), at.call(9.0)), "A long object stands where its middle is")
	var tools := MapperPlotTools.new(null)
	check(is_equal_approx(MapperPlotTools.view_heading(Basis(Vector3.UP, deg_to_rad(100))), 10.0), "The rectangle follows the view")
	tools.app = {"doc": MapperDocument.new()}
	var framed := tools.framed(Vector3(100, 2, -200), Vector3(100, 2, -200) + Basis(Vector3.UP, deg_to_rad(20)) * Vector3(8, 0, -6), 20.0)
	check(is_equal_approx(framed.half[0], 4.0) and is_equal_approx(framed.half[1], 3.0) and framed.zmin == 2.0, "Two opposite corners give the sides and the ground")

func test_plan(catalogue: Dictionary) -> void:
	var doc := MapperDocument.new()
	var plot := sample_plot()
	plot.keep = [{"model": WALL, "name": "a", "pos": [101.0, 200.0, 5.0]}, {"model": WALL, "name": "b", "pos": [102.0, 200.0, 5.0]}]
	doc.plots = [plot]
	var inside := original(doc, WALL, "ss_13_wall.#dr", [101.0, 200.0, 5.0])
	doc.world_edits[inside].removed = true
	var outside := original(doc, WALL, "ss_13_wall.#dr", [150.0, 260.0, 5.0])
	doc.world_edits[outside].hidden = true
	var moved := original(doc, "d14bcc1d", "veg_pot_areca_palm_sml_01.#ft", [160.0, 260.0, 5.0])
	doc.world_edits[moved].offset = [1.0, 0.0, 0.0]
	var untouched := original(doc, WALL, "ss_13_wall.#dr", [170.0, 260.0, 5.0])
	var stuck := original(doc, WALL, "ss_13_wall.#dr", [180.0, 260.0, 5.0])
	doc.world_edits[stuck].offset = [1.0, 0.0, 0.0]
	var windsock := "prop_barrier_windsock_01a"
	doc.add(catalogue[windsock], [10.0, 20.0, 3.0]).rot = 90.0
	doc.add(catalogue["prop_am_25cent_01a"], [11.0, 20.0, 3.0])
	doc.add(catalogue["cheetah2"], [12.0, 20.0, 3.0])
	doc.add(catalogue["prop_am_bench_04a"], [13.0, 20.0, 3.0])
	doc.add(catalogue[windsock], [14.0, 20.0, 3.0]).enabled = false
	var bounds := {windsock: AABB(Vector3(1, 0.5, -1), Vector3(4, 3, 2)), "prop_am_25cent_01a": AABB(Vector3.ZERO, Vector3.ONE * 0.4), "cheetah2": AABB(Vector3.ZERO, Vector3.ONE * 4)}
	var data := MapperRuntimeExport.build(doc, catalogue, {}, {}, true)
	check(not data.package.contains(" 101.000000 200.000000") and data.package.count("\nH ") == 1 and data.package.count("\nR ") == 1, "No runtime mask is written for an original in a plot")
	var plan := MapperPlotExport.build_plan(doc, data, bounds)
	var z := only(plan.rows, "Z")
	check(z.size() == 1 and fields(z[0])[1] == "p1" and numbers(z[0], 2, [100, 200, 2, 14, 30, 10, 5]), "The plot row has the exact volume")
	var k := only(plan.rows, "K")
	check(k.size() == 1 and fields(k[0])[1] == WALL and numbers(k[0], 2, [102, 200, 5]), "A kept object is listed unless the project deletes it")
	var d := only(plan.rows, "D")
	check(d.size() == 3 and plan.deletions == 2 and d.any(func(row): return fields(row)[2] == WALL and numbers(row, 3, [150, 260, 5]))
		and d.any(func(row): return fields(row)[2] == "d14bcc1d" and numbers(row, 3, [160, 260, 5])), "Deleted and moved originals are listed at their first place")
	check(d.any(func(row): return numbers(row, 3, [101, 200, 5])), "A deletion in a plot is listed too")
	var rows_before: int = data.count
	MapperPlotExport.mask_leftovers(data, {"lowered": [{"model": WALL.to_upper(), "x": 101.0, "y": 200.0, "z": 5.0}]})
	check(data.count == rows_before and not data.package.contains(" 101.000000 200.000000"), "What the game files removed needs no mask")
	MapperPlotExport.mask_leftovers(data, {"lowered": []})
	var last: String = data.package.strip_edges().get_slice("\n", data.package.strip_edges().count("\n"))
	check(data.count == rows_before + 1 and last.begins_with("H w") and last.contains(" ss_13_wall 101.000000 200.000000 5.000000 ") and last.split(" ").size() == 7,
		"A deletion the game files leave in a plot keeps its runtime mask")
	# The model's centre is 3 m along its x axis: a heading of 90 degrees puts it 3 m along the game's Y.
	var v := only(plan.rows, "V")
	check(v.size() == 1 and numbers(v[0], 2, [10, 23, 3.5, 6.5, 90, 2, 1]), "An added prop gives its oriented volume in game axes")
	check(plan.volumes == 1 and plan.unknown == 2, "Small objects and vehicles are ignored, unknown sizes are counted")
	var ids := {}
	for row in plan.rows:
		if not row.begins_with("K"): ids[fields(row)[1]] = MapperRuntimeExport.safe_token(fields(row)[1], 64)
	check(ids.size() == 5 and ids.values().all(func(ok): return ok), "Identifiers are unique and valid")
	doc.plots[0].enabled = false
	data = MapperRuntimeExport.build(doc, catalogue, {}, {}, true)
	plan = MapperPlotExport.build_plan(doc, data, bounds)
	check(plan.plots == 0 and only(plan.rows, "D").size() == 3 and data.package.count("\nH ") == 2, "A disabled plot leaves the deletions as they were")
	check(data.warnings.size() > 0 and data.warnings[0].contains("Vider une parcelle"), "A deleted building points to the plot")
	var scaled := MapperPlotExport.object_volume({"id": "x", "position": [0, 0, 0], "heading": 30.0, "scale": 2.0}, AABB(Vector3(-1, -1, -2), Vector3(2, 3, 4)))
	check(numbers(scaled, 2, [0, 0, -2, 4, 30, 2, 4]), "A resized prop has a resized volume")

func test_glb() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(2, 4, 6)
	var node := MeshInstance3D.new()
	node.mesh = box
	node.position = Vector3(5, 2, 0)
	node.rotation.y = PI / 2
	var parent := Node3D.new()
	parent.add_child(node)
	node.owner = parent
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	gltf.append_from_scene(parent, state)
	var path := fake.path_join("boite.glb")
	gltf.write_to_filesystem(state, path)
	parent.free()
	check(MapperPlotExport.custom_bounds(path).is_equal_approx(AABB(Vector3(2, 0, -1), Vector3(6, 4, 2))), "A GLB gives its bounds with its node transforms")
	check(MapperPlotExport.custom_bounds(fake.path_join("absent.glb")).size == Vector3.ZERO, "An unreadable GLB has no bounds")

func test_messages() -> void:
	var garbled := PackedByteArray("L’outil a échoué · œuvre".to_utf8_buffer())
	var ansi := ""
	for byte in garbled: ansi += {0x80: "€", 0x99: "™", 0x93: "“"}.get(byte, char(byte))
	check(MapperPlotExport.readable(ansi) == "L’outil a échoué · œuvre" and MapperPlotExport.readable("déjà lisible") == "déjà lisible" and MapperPlotExport.readable("plain") == "plain",
		"The tool's accents are readable")
	check(MapperPlotExport.failure("usage\ninstall-tequesta <dossier>").contains("trop ancien") and MapperPlotExport.failure("lecture\nRaison\n") == "Raison", "The reason of a refusal is short and clear")
	var report := {"lowered": [{"model": WALL, "x": 1, "y": 2, "z": 3}], "far": 2, "cut": [], "collisions": {}, "occlusion": {}, "files": [], "warnings": [],
		"kept": [{"model": WALL, "name": "ss_13_roof", "reason": "depth"}, {"model": WALL, "name": "ss_13_fence", "reason": "edge"}]}
	var notes := "\n".join(MapperPlotExport.describe(report, {"plots": 0}))
	check(notes.contains("1 objet(s) d’origine et 2 version(s) lointaine(s)") and notes.contains("ss_13_roof (trop haut pour être retiré)") and notes.contains("laissés en place : ss_13_fence"),
		"The notes name what was removed without a plot, what stays in the air and what stands at the edge")
	check(not notes.contains("pose un sol") and "\n".join(MapperPlotExport.describe(report, {"plots": 1})).contains("pose un sol"), "Only an emptied plot asks for a floor")
	check(MapperPlotTools.summary(report).contains("ss_13_fence (à cheval sur le bord)"), "The analysis explains why an original stays")

func export_with(data: Dictionary, name: String, rows := PackedStringArray(), source := "") -> Dictionary:
	DirAccess.make_dir_recursive_absolute(fake.path_join("sorties"))
	return FolderExport.run(fake, game if source.is_empty() else source, fake.path_join("sorties"), name, rows, data)

func test_export(catalogue: Dictionary) -> void:
	var doc := MapperDocument.new()
	doc.add(catalogue["prop_barrier_windsock_01a"], [10.0, 20.0, 3.0])
	var bounds := {"prop_barrier_windsock_01a": AABB(Vector3(-1, 0, -1), Vector3(2, 3, 2))}
	var data := MapperRuntimeExport.build(doc, catalogue, {}, {}, true)
	data.plan = MapperPlotExport.build_plan(doc, data, bounds)
	mode("")
	var light := export_with(data, "Leger")
	check(light.error == "" and content(light.path.path_join("stream/stock/city_occl.zmap")) == "RSC8archive + plot", "A plain mapping gains the repaired occlusion")
	var listed: Dictionary = manifest(light.path)
	check(listed.schema == 1 and listed.files.size() == 1 and listed.optionalFiles.size() == 2 and listed.optionalFiles.any(func(file): return file.name == "stream/stock/city_occl.zmap" and file.format == "RSC8-STOCK-ZMAP"),
		"The added files are optional and the loader package is unchanged")
	check(content(light.path.path_join("mapping.rmp")) == data.package and content(kit.path_join("plan.tsv")).begins_with("MAPPER_PLOT\t1\nV\t"), "The plan holds the volume only")
	for problem in ["refuse", "verify"]:
		mode(problem)
		var kept := export_with(data, "Repli " + problem)
		check(kept.error == "" and not DirAccess.dir_exists_absolute(kept.path.path_join("stream")) and not manifest(kept.path).has("optionalFiles")
			and "\n".join(kept.notes).contains("sans correction d’occlusion"), "An occlusion failure (%s) exports as before with a note" % problem)
	mode("")
	var without_game := export_with(data, "Sans jeu", PackedStringArray(), fake.path_join("absent"))
	check(without_game.error == "" and "\n".join(without_game.notes).contains("sans correction d’occlusion"), "A missing game folder does not stop the export")
	mode("empty")
	var nothing := export_with(data, "Rien")
	check(nothing.error == "" and not DirAccess.dir_exists_absolute(nothing.path.path_join("stream")) and not "\n".join(nothing.notes).contains("sans correction"), "Nothing to change is a success")

	doc.plots = [sample_plot()]
	data = MapperRuntimeExport.build(doc, catalogue, {}, {}, true)
	data.plan = MapperPlotExport.build_plan(doc, data, bounds)
	for problem in ["refuse", "verify"]:
		mode(problem)
		var count := DirAccess.get_directories_at(fake.path_join("sorties")).size()
		var refused := export_with(data, "Refus")
		check(refused.error.contains("Nom de fichier inconnu" if problem == "refuse" else "Contrôle refusé") and DirAccess.get_directories_at(fake.path_join("sorties")).size() == count,
			"A plot that cannot be cleared (%s) refuses the export with the reason" % problem)
	mode("")
	var cleared := export_with(data, "Parcelle")
	listed = manifest(cleared.path) if cleared.error == "" else {}
	check(cleared.error == "" and listed.schema == 2 and listed.streamProfile == "vodka-vise-xbox-1.0.2.1" and not listed.has("optionalFiles") and listed.files.size() == 6,
		"A cleared plot makes a streaming package")
	check(listed.files.any(func(file): return file.name == "stream/stock/block_far.zdd" and file.format == "RSC8-STOCK-ZDD")
		and listed.files.any(func(file): return file.name == "stream/stock/facades.txt" and file.format == "STOCK-BINDINGS2"), "The manifest names the new formats")
	check("\n".join(cleared.notes).contains("block_far") and content(cleared.path.path_join("mapping.rmp")).begins_with("MAPLOADER_WORLD 3\n"), "The report is explained")

	var rows := PackedStringArray(["ouverture"])
	var both := export_with(data, "Facade et parcelle", rows)
	var stock: String = both.get("path", "") + "/stream/stock"
	check(both.error == "" and content(stock + "/wall_a.zdr") == "RSC8facade wall_a.zdr + plot" and content(stock + "/wall_a.zbn") == "RSC8facade wall_a.zbn",
		"The plot starts from the facade files")
	var bound := Array(content(stock + "/facades.txt").split("\n", false)).map(func(row): return row.get_slice("\t", 0))
	check(bound == ["block_far.zdd", "block_hd.zmap", "city_occl.zmap", "wall_a.zbn", "wall_a.zdr"] and Array(DirAccess.get_files_at(stock)).size() == 6, "One provenance row per file after the merge")

	OS.set_environment("GTA6_MAPPER_STREAM_FACADES", "1")
	doc.plots.clear()
	data = MapperRuntimeExport.build(doc, catalogue, {}, {}, true)
	data.plan = MapperPlotExport.build_plan(doc, data, bounds)
	mode("verify")
	var facade_only := export_with(data, "Facade seule", rows)
	stock = facade_only.get("path", "") + "/stream/stock"
	check(facade_only.error == "" and Array(DirAccess.get_files_at(stock)) == ["facades.txt", "wall_a.zbn", "wall_a.zdr"] and content(stock + "/facades.txt").count("\n") == 2,
		"Withdrawing the occlusion restores the facades exactly")
	OS.set_environment("GTA6_MAPPER_STREAM_FACADES", "")
	mode("")

func test_server(catalogue: Dictionary) -> void:
	var server := fake.path_join("serveur")
	var doc := MapperDocument.new()
	doc.plots = [sample_plot()]
	for entry in [["[rp]/quartier/stream/city_occl.zmap", "RSC8quartier"], ["[rp]/quartier/stream/addon/nouveau.zdr", "RSC8new"], ["[rp]/ancien/stream/block_hd.zmap", "RSC8ancien"],
			["[rp]/ancien/manifest.json", JSON.stringify({"projectId": doc.project_id})], ["autre/stream/mapper_a.zdr", "RSC8x"]]:
		MapperDocument.write_atomic(server.path_join(entry[0]), entry[1])
	var data := MapperRuntimeExport.build(doc, catalogue, {}, {}, true)
	data.plan = MapperPlotExport.build_plan(doc, data, {})
	data.server = server
	data.project_id = doc.project_id
	var result := export_with(data, "Commun")
	var stock: String = result.get("path", "") + "/stream/stock"
	check(result.error == "" and content(stock + "/city_occl.zmap") == "RSC8quartier + plot" and content(stock + "/block_hd.zmap") == "RSC8archive + plot", "The export adds to the files of the server, not to its own previous version")
	var notes := "\n".join(result.notes)
	check(notes.contains("« quartier » fournit déjà city_occl.zmap") and notes.contains("« ancien » vient d’un export précédent") and not FileAccess.file_exists(result.path.path_join("fichiers-communs.txt")),
		"The notes name the resources concerned")
	check(MapperPlotExport.server_files(server, "").providers.size() == 2 and MapperPlotExport.server_files("", "").providers.is_empty(), "The server folder is optional")
	check(manifest(result.path).files.any(func(file): return file.name == "stream/stock/projet.txt" and file.format == "MAPPER-PROJET1"), "The project marker is part of the package")
	# The guide asks for mapping.rmp and stream/ only: the project is still known, under any file name.
	for file in ["mapping.rmp", "stream/stock/city_occl.zmap", "stream/stock/block_hd.zmap", "stream/stock/facades.txt", "stream/stock/projet.txt"]:
		var target := server.path_join("[rp]/copie/" + file)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		DirAccess.copy_absolute(result.path.path_join(file), target)
	var again := export_with(data, "Un autre nom")
	stock = again.get("path", "") + "/stream/stock"
	check(again.error == "" and content(stock + "/block_hd.zmap") == "RSC8archive + plot" and "\n".join(again.notes).contains("« copie » vient d’un export précédent"),
		"A resource made of mapping.rmp and stream/ alone is known as an earlier export")
	data.project_id = MapperDocument.new_project_id()
	var other := export_with(data, "Commun")
	check(other.error == "" and content(other.path + "/stream/stock/block_hd.zmap") == "RSC8ancien + plot", "Another project of the same name is another mapping")
	data.project_id = doc.project_id
	mode("leaves")
	doc.world_edits[original(doc, "d14bcc1d", "veg_pot_areca_palm_sml_01.#ft", [102.0, 200.0, 5.0])].removed = true
	var leaving := MapperRuntimeExport.build(doc, catalogue, {}, {}, true)
	leaving.plan = MapperPlotExport.build_plan(doc, leaving, {})
	var left := export_with(leaving, "Reste")
	check(left.error == "" and leaving.package.count("\nH ") == 0 and content(left.path.path_join("mapping.rmp")).count("\nH ") == 1 and "\n".join(left.notes).contains("masqué pendant le jeu"),
		"An object the plot leaves is masked by the exported mapping")
	mode("")
	data.server = server.path_join("absent")
	var missing := export_with(data, "Serveur absent")
	check(missing.error == "" and "\n".join(missing.notes).contains("introuvable : " + data.server), "A wrong server folder is reported")
	# More folders than a Windows command line holds, and more shared files than a note names.
	var large := fake.path_join("grand-serveur")
	for i in 400: MapperDocument.write_atomic(large.path_join("ressources-de-vehicules-avec-un-nom-long-%03d/stream/vehicule_%03d.zdr" % [i, i]), "RSC8v")
	MapperDocument.write_atomic(large.path_join("zone/stream/city_occl.zmap"), "RSC8zone")
	data.server = large
	var many := export_with(data, "Grand serveur")
	check(many.error == "" and content(many.path + "/stream/stock/city_occl.zmap") == "RSC8zone + plot", "Four hundred resources do not stop the tool")
	FolderExport.discard_staging(large)
	var shared := []
	var names := range(6).map(func(i): return "f%d.zmap" % i)
	var provides := {}
	for name in names: provides[name] = true
	notes = "\n".join(MapperPlotExport.server_notes({"providers": [{"resource": "zone", "names": provides}]}, names, names, shared))
	check(shared.size() == 6 and shared[5] == "zone\tf5.zmap" and notes.contains("fichiers-communs.txt"), "A long list of shared files is complete in the export folder")

func test_editor(catalogue: Dictionary) -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.world.active = false
	app.assets.stopping = true
	var live := MapperLiveWorld.new()
	live.enabled = false
	app.world_root.add_child(live)
	live.set_process(false)
	live.visible = true
	live.enabled = true
	live.camera = app.cam
	app.live_world = live
	var box := BoxMesh.new()
	box.size = Vector3(4, 4, 4)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	live.definitions[WALL] = {"parts": [{"mesh": mesh, "shape": mesh.create_trimesh_shape(), "xf": Transform3D(Basis.IDENTITY, Vector3(0, 2, 0))}], "bytes": 1}
	var transforms := []
	for at in [[100, 200, 3], [102, 200, 3], [100, 230, 3]]: transforms.append([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, at[0], at[1], at[2], 1])
	live.wanted[WALL] = {"path": "", "label": "ss_13_wall.#dr", "signature": 1, "transforms": transforms}
	live.mount_model(WALL)
	var shown := func():
		if not live.groups.has(WALL): live.mount_model(WALL)
		return live.world_records.values().filter(func(entry): return entry.shown).size()
	check(shown.call() == 3, "The originals are displayed")
	app.plot_tools.start()
	check(app.plot_tools.framing, "The menu starts framing")
	var dialog: AcceptDialog = app.plot_tools.edit_dialog(app.plot_tools.framed(Vector3(90, 2, -205), Vector3(110, 2, -195), 0.0), true)
	check(app.plot_tools.draft.visible, "The box is drawn while it is edited")
	dialog.get_ok_button().pressed.emit()
	await process_frame
	check(app.doc.plots.size() == 1 and MapperPlot.valid(app.doc.plots[0]) and is_equal_approx(app.doc.plots[0].half[0], 10.0) and shown.call() == 1, "Adding a plot hides the originals that are mostly inside")
	check(app.plot_tools.layer.get_child_count() == 1 and app.plot_tools.suggested_top(app.doc.plots[0]) > 4.0, "The plot is drawn in the view")
	var id: String = app.doc.plots[0].id
	app.plot_tools.toggle(id)
	check(shown.call() == 3, "Disabling the plot brings them back")
	app.undo()
	check(app.doc.plots[0].enabled and shown.call() == 1, "Undo enables it again")
	app.world_tools.set_compare(true)
	check(shown.call() == 3, "Comparing shows the original map")
	app.world_tools.set_compare(false)
	check(shown.call() == 1, "Leaving the comparison clears the plot")
	var report := {"version": 1, "lowered": [{"model": WALL.to_upper(), "name": "ss_13_wall", "x": 100.0, "y": 200.0, "z": 3.0, "plot": id}, {"model": "bad", "name": "", "x": 0, "y": 0, "z": 0}],
		"far": 1, "cut": [], "kept": [], "collisions": {"primitives": 2}, "occlusion": {"triangles": 1, "boxes": 0}, "files": [], "warnings": []}
	dialog = app.plot_tools.report_dialog(id, report)
	var choices: Node = dialog.find_child("Choices", true, false)
	check(choices.get_child_count() == 1 and dialog.find_child("Summary", true, false).text.contains("Retirés : 2 objet(s)"), "The analysis lists what can be kept")
	choices.get_child(0).button_pressed = true
	dialog.get_ok_button().pressed.emit()
	await process_frame
	check(app.doc.plots[0].keep == [{"model": WALL, "name": "ss_13_wall", "pos": [100.0, 200.0, 3.0]}] and shown.call() == 2, "A ticked object is kept and displayed again")
	app.export_game(fake)
	var asked: Node = app.ui.get_child(-1)
	check(asked is AcceptDialog and (asked.dialog_text.contains("1 parcelle(s) à vider") or asked.dialog_text.contains("Une parcelle est à vider")), "The export announces the plot, even with nothing else in the project")
	asked.free()
	app.plot_tools.duplicate(id)
	check(app.doc.plots.size() == 2 and app.doc.plots[1].center == [120.0, 200.0] and app.doc.plots[1].keep.is_empty(), "A copy is placed beside the plot")
	dialog = app.plot_tools.list_dialog()
	check(dialog.find_child("Plots", true, false).item_count == 2, "The list shows every plot")
	dialog.free()
	app.plot_tools.remove(app.doc.plots[1].id)
	check(app.doc.plots.size() == 1, "A plot can be deleted")
	app.new_project()
	check(app.doc.plots.is_empty() and app.plot_tools.layer.get_child_count() == 0 and shown.call() == 3, "A new project has no plot")
	await app.shutdown()

func run() -> void:
	var catalogue := MapperCatalogue.new()
	catalogue.load_from("res://data/catalogue_full.json")
	fake = MapperPaths.root().path_join("diagnostics/parcelles-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	kit = fake.path_join("Kit-Props-Custom-VODKA/bin/stream")
	game = fake.path_join("jeu")
	for file in [game.path_join("levels.rpf"), game.path_join("game_scarlett_master.exe"), kit.path_join("names/vocabulary.txt")]: MapperDocument.write_atomic(file, "essai")
	DirAccess.make_dir_recursive_absolute(fake.path_join("scripts"))
	DirAccess.copy_absolute(MapperPaths.root().path_join("scripts/launch-prop-mapping.ps1"), fake.path_join("scripts/launch-prop-mapping.ps1"))
	test_document(catalogue.by_name)
	test_geometry()
	test_plan(catalogue.by_name)
	test_glb()
	test_messages()
	var log := []
	var built := OS.execute(COMPILER, ["/nologo", "/out:" + kit.path_join("facade-native.exe").replace("/", "\\"), ProjectSettings.globalize_path("res://tests/fake_plot_tool.cs").replace("/", "\\")], log, true)
	check(built == 0, "The stand-in tool compiles" + ("" if built == 0 else "\n" + "\n".join(log)))
	if built == 0:
		test_export(catalogue.by_name)
		test_server(catalogue.by_name)
		var inspected := MapperPlotExport.inspect(fake, game, MapperPlotExport.plot_rows([sample_plot()]))
		check(inspected.error == "" and inspected.report.lowered.size() == 1, "The analysis reads the report")
		mode("refuse")
		check(MapperPlotExport.inspect(fake, game, MapperPlotExport.plot_rows([sample_plot()])).error.contains("Nom de fichier inconnu"), "A failed analysis gives the reason")
		DirAccess.remove_absolute(kit.path_join("names/vocabulary.txt"))
		check(OS.has_environment("OPENRAGE_GTA6_NAMES") or MapperPlotExport.inspect(fake, game, MapperPlotExport.plot_rows([sample_plot()])).error.contains("vocabulary.txt"), "A kit without file names is refused")
	await test_editor(catalogue.by_name)
	FolderExport.discard_staging(fake)
	check(not DirAccess.dir_exists_absolute(fake), "The test folder is removed")
	print("PLOT TESTS failures=", failed)
	quit(0 if failed == 0 else 1)
