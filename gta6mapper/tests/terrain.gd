extends SceneTree

const Folder = preload("res://scripts/folder_export.gd")
var failures := 0

func check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok: failures += 1

func _initialize():
	run.call_deferred()

func run():
	var edge := MapperTerrainMesh.edge_weights(Color(0.35,0.55,0.10,0), Vector2(32.0,-7.75))
	check(is_equal_approx(edge.r+edge.g+edge.b+edge.a,1.0) and edge.a == 0.0, "transition keeps paint normalized")
	check(edge != MapperTerrainMesh.edge_weights(Color(0.35,0.55,0.10,0),Vector2(32.0,-7.50)), "irregular transition")
	check(MapperTerrainMesh.edge_weights(Color(0,0,1,0),Vector2(0,1)) == Color(0,0,1,0), "solid rock unchanged")
	var doc := MapperDocument.new()
	var base := func(_at): return 3.0
	var t := doc.terrain
	doc.checkpoint()
	var result := MapperTerrain.stamp(t, Vector2(-2, 2), 1.99, 0.4, MapperTerrain.Tool.RAISE, 3.0, 0, base)
	check(result == "" and t.tiles.size() == 1 and t.points.size() == 25 and MapperTerrain.valid(t), "negative tile")
	MapperTerrain.stamp(t, Vector2(-2, 2), 1.8, 0.8, MapperTerrain.Tool.PAINT, 3.0, 1, base)
	check(is_equal_approx(t.points["-2,2"][3], 0.8), "paint blend")
	var mesh := MapperTerrainMesh.arrays(MapperTerrain.tile(t, "-4,0"))
	check(mesh[Mesh.ARRAY_INDEX].size() == 1536 and absf(mesh[Mesh.ARRAY_VERTEX][144].y - 0.425) < 0.02, "subdivided floor")
	var floor_indices: PackedInt32Array = mesh[Mesh.ARRAY_INDEX].duplicate()
	var levels := MapperTerrainMesh.vegetate(mesh, MapperTerrain.tile(t, "-4,0"))
	check(levels[2] == floor_indices and levels[0].size() > levels[1].size() and levels[1].size() > levels[2].size(), "grass LOD preserves floor")
	MapperTerrainMesh.export_uv(mesh)
	check(mesh[Mesh.ARRAY_TEX_UV][0].x > 0.05 and mesh[Mesh.ARRAY_TEX_UV][289].y < 0.04, "atlas gutter")
	var json := doc.project_json()
	check(doc.undo() and doc.terrain.tiles.is_empty() and doc.redo() and doc.terrain.tiles.size() == 1, "undo redo")
	check(doc.load_text(json, {}) and MapperTerrain.valid(doc.terrain), "load")
	var bad = JSON.parse_string(json)
	bad.terrain.layers[0] = "../data"
	check(not doc.load_text(JSON.stringify(bad), {}) and doc.terrain.tiles.size() == 1, "reject invalid material")
	var saved := doc.project_json()
	var fail := MapperTerrain.stamp(doc.terrain, Vector2(0, 2), 2, 0.25, 0, 3, 0, func(_v): return null)
	check(fail != "" and doc.project_json() == saved, "atomic stamp")
	MapperTerrain.stamp(doc.terrain, Vector2(0, 2), 2, 0.25, 0, 3, 0, base)
	check(doc.terrain.points.size() == 45 and MapperTerrain.valid(doc.terrain), "shared seam")
	var a := MapperTerrainMesh.arrays(MapperTerrain.tile(doc.terrain, "-4,0"))
	var b := MapperTerrainMesh.arrays(MapperTerrain.tile(doc.terrain, "0,0"))
	for i in 17:
		check(a[Mesh.ARRAY_NORMAL][17*i+16] == b[Mesh.ARRAY_NORMAL][17*i] and a[Mesh.ARRAY_VERTEX][17*i+16].y == b[Mesh.ARRAY_VERTEX][17*i].y, "shared surface")
	for channel in [1,2,3]:
		var flat := doc.terrain.duplicate(true)
		for p in flat.points.values():
			p[1] = 0.0
			for j in 4: p[2+j] = float(channel == j)
		var tile := MapperTerrain.tile(flat, "-4,0")
		var floor_a := MapperTerrainMesh.arrays(tile)
		var floor_b := MapperTerrainMesh.arrays(MapperTerrain.tile(flat, "0,0"))
		var joined := true
		for i in 17:
			joined = joined and floor_a[Mesh.ARRAY_VERTEX][17*i+16].y == floor_b[Mesh.ARRAY_VERTEX][17*i].y
		var bounds := AABB(floor_a[Mesh.ARRAY_VERTEX][0], Vector3.ZERO)
		for v in floor_a[Mesh.ARRAY_VERTEX]: bounds = bounds.expand(v)
		var lods := MapperTerrainMesh.vegetate(floor_a, tile)
		var ids := MapperTerrainMesh.collision_materials(floor_a)
		check(ids == "TERRAIN_GRID_16_V2 " + ("1" if channel == 1 else "0").repeat(512), "material per triangle " + str(channel))
		check(joined and bounds.size.y > 0.01 and lods[0] == lods[2], "continuous relief without grass " + str(channel))
	for op in [MapperTerrain.Tool.FLATTEN, MapperTerrain.Tool.LOWER, MapperTerrain.Tool.SMOOTH]:
		MapperTerrain.stamp(doc.terrain, Vector2(0, 2), 1.8, 0.25, op, 4, 0, base)
		check(MapperTerrain.valid(doc.terrain), "op " + str(op))
	MapperTerrain.stamp(doc.terrain, Vector2(0, 2), 8, 1, MapperTerrain.Tool.ERASE, 3, 0, base)
	check(doc.terrain.tiles.is_empty() and doc.terrain.points.is_empty(), "erase")
	MapperTerrain.stamp(doc.terrain, Vector2(2, 2), 1.5, 0.25, 0, 3, 0, base)
	MapperTerrain.stamp(doc.terrain, Vector2(2, 2), 1.5, 1, MapperTerrain.Tool.ERASE, 3, 0, base)
	check(doc.terrain.tiles.is_empty(), "small eraser removes last stroke")
	check(doc.load_text('{"objects":[]}', {}) and doc.terrain.tiles.is_empty(), "legacy")
	doc.load_text(json, {})
	var digest := OS.get_environment("MAPPER_TEST_TERRAIN_ATLAS")
	if digest != "":
		var id := digest + "/0"
		var img := MapperTerrainMesh.original(id)
		check(img != null and img.get_width() > 0, "local atlas image by digest")
		doc.terrain.layers[0] = id
		MapperTerrain.stamp(doc.terrain, Vector2(0, 2), 1.8, 0.3, MapperTerrain.Tool.RAISE, 3, 0, base)
		# One coastal tile and one mixed tile, including the shared edge.
		for k in doc.terrain.points:
			if MapperTerrain.coord(k).x >= 0:
				var p: Array = doc.terrain.points[k]
				doc.terrain.points[k] = [p[0],p[1],0,1,0,0]
	var data := MapperRuntimeExport.build(doc, {}, {}, {}, true)
	check(data.props.size() == (1 if digest == "" else 2) and data.props[0].position == [-4,0,3.0] and data.props[0].collision, "stream placement")
	if "--native" in OS.get_cmdline_user_args() and failures == 0:
		var folder := MapperPaths.root().path_join("terrain-exports")
		DirAccess.make_dir_recursive_absolute(folder)
		var bundle := Folder.run(MapperPaths.root(), MapperPaths.game(), folder, "Relief", [], data)
		print(bundle)
		check(bundle.error == "", "native stream package")
		if bundle.error == "" and digest != "":
			var manifest = JSON.parse_string(FileAccess.get_file_as_string(bundle.path.path_join("manifest.json")))
			check(manifest.terrain.tiles.any(func(t): return t.shader == "n01_e05_004_hd:0"), "native beach dependency")
			check(manifest.terrain.tiles.any(func(t): return not t.vegetation.is_empty()), "wind grass dependency")
			check(manifest.terrain.tiles.any(func(t): return not t.nativeVegetation.is_empty()), "native vegetation dependency")
			check(manifest.terrain.tiles.all(func(t): return t.nativeVegetation.all(func(g): return g.fragment == g.model + ".#ft" and not g.collision)), "native vegetation without collision")
			for k in doc.terrain.points:
				var p: Array = doc.terrain.points[k]
				doc.terrain.points[k] = [p[0],p[1],0,0,1,0]
			var rock_data := MapperRuntimeExport.build(doc, {}, {}, {}, true)
			var rock_bundle := Folder.run(MapperPaths.root(), MapperPaths.game(), folder, "Granite", [], rock_data)
			check(rock_bundle.error == "", "native rock package")
			if rock_bundle.error == "":
				var result_manifest = JSON.parse_string(FileAccess.get_file_as_string(rock_bundle.path.path_join("manifest.json")))
				check(result_manifest.terrain.tiles.all(func(t): return t.shader == "sb_40_ground_rocks:0" and t.vegetation.is_empty()), "rock shader without grass")
			for k in doc.terrain.points:
				var p: Array = doc.terrain.points[k]
				doc.terrain.points[k] = [p[0],p[1],1,0,0,0]
			doc.terrain.layers[0] = "grass"
			var meadow := Folder.run(MapperPaths.root(), MapperPaths.game(), folder, "Prairie", [], MapperRuntimeExport.build(doc, {}, {}, {}, true))
			check(meadow.error == "", "native meadow package " + str(meadow.error))
			if meadow.error == "":
				var prairie = JSON.parse_string(FileAccess.get_file_as_string(meadow.path.path_join("manifest.json")))
				check(prairie.terrain.tiles.all(func(t): return t.shader == "n01_w07_026_hd:0"), "native meadow dependency")
	quit(1 if failures else 0)
