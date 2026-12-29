extends SceneTree

const PropModels = preload("res://scripts/prop_model_bundle.gd")
const PropBundle = preload("res://scripts/prop_bundle.gd")

var failed := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failed += 1

func original(doc: MapperDocument, model: String, label: String, point: Vector3) -> String:
	var transform := Transform3D(Basis.IDENTITY, Vector3(point.x, point.z, -point.y))
	var id := MapperWorldEdit.identity(model, transform)
	doc.world_edits[id] = MapperWorldEdit.make_record(model, label, transform)
	return id

func palm_edit_id(edit: Dictionary) -> String:
	return MapperWorldEdit.identity(edit.model, MapperWorldEdit.unpack_transform(edit.origin))

func run() -> void:
	var doc := MapperDocument.new()
	var catalogue := MapperCatalogue.new()
	check(catalogue.load_from("res://data/catalogue_full.json") > 14000, "same catalogue as editor")
	doc.add(catalogue.by_name["prop_barrier_windsock_01a"], [-1169.0, 214.0, 1.0])
	doc.add_block(Vector3(2, 0.2, 2), [-1169.0, 215.0, 0.5], "Sol")
	var palm := original(doc, "d14bcc1d", "veg_pot_areca_palm_sml_01.#ft", Vector3(-1172.756226, 214.513779, 0.937062))
	doc.world_edits[palm].removed = true
	var bench := original(doc, "879a362b", "Prop_Am_Bench_04a.#ft", Vector3(-1170.613770, 189.663422, 0.846532))
	doc.world_edits[bench].replacement = "prop_barrier_windsock_01a"
	doc.world_edits[bench].offset = [1.0, 2.0, -3.0]
	doc.world_edits[bench].yaw = 90.0
	var wall := original(doc, "0d7960c3", "ss_13_wall.#dr", Vector3(-1145.08, 293.55, 1.24))
	doc.world_edits[wall].cuts = [{"transform": MapperWorldEdit.pack_transform(Transform3D.IDENTITY), "half_size": [1.0, 1.0, 1.0]}]
	var muted := original(doc, "0d7960c3", "ss_13_wall.#dr", Vector3(-1144.0, 295.0, 1.24))
	doc.world_edits[muted].hidden = true
	doc.world_edits[muted].layer = "Pause"
	doc.world_layers.Pause = false
	var export := MapperRuntimeExport.build(doc, catalogue.by_name)
	check(export.count == 3 and export.masks == 1 and export.swaps == 1, "exports addition, palm mask and bench replacement")
	check(export.skipped.size() == 2, "facade cut and custom block explicitly excluded")
	check(export.package.contains("veg_pot_areca_palm_sml_01 -1172.756226 214.513779 0.937062 0.900000"), "exact game coordinates and proven mask radius")
	var replacement_fields := PackedStringArray()
	for row in str(export.package).split("\n"):
		if row.begins_with("R "): replacement_fields = row.split(" ")
	check(replacement_fields.size() == 14 and absf(float(replacement_fields[8]) + 1169.613770) < 0.0001 
		and absf(float(replacement_fields[9]) - 192.663422) < 0.0001 and absf(float(replacement_fields[10]) - 2.846532) < 0.0001
		and absf(float(replacement_fields[11]) - 90.0) < 0.0001, "rotation and axes converted for replacement")
	check(not export.package.contains("ss_13_wall") and not export.package.contains("Sol"), "unsupported and inactive operations never enter runtime package")
	check(export.legacy.begins_with("7093332492623251408 ") and export.placements.size() == 1, "additions still exported in legacy shape")
	check(export.stock_dependencies.has("prop_barrier_windsock_01a") and export.stock_dependencies.has("7093332492623251408")
		and export.stock_dependencies.has("prop_am_bench_04a") and export.stock_dependencies.has("veg_pot_areca_palm_sml_01")
		and not export.stock_dependencies.has("ss_13_wall"), "track stock additions, mask sources and both replacement models")
	var shared := MapperDocument.new()
	var hinge := original(shared, "c5c6e8ac", "Prop_AM_Gate_Res_06a_Hinge.#ft", Vector3(1, 2, 3))
	shared.world_edits[hinge].hidden = true
	var windsock := original(shared, "26232514", "prop_barrier_windsock_01a.#ft", Vector3(5, 6, 7))
	shared.world_edits[windsock].removed = true
	var shared_data := MapperRuntimeExport.build(shared, catalogue.by_name)
	var shared_profiles := PropModels.available_profiles(shared_data.stock_dependencies)
	check(shared_data.count == 2 and shared_profiles.size() == PropModels.profiles().size() - 2
		and not shared_profiles.any(func(profile): return profile.name in ["prop_am_gate_res_06a_frame", "prop_barrier_windsock_01a"]),
		"mask sources reserve their donor and shared texture aliases")
	check(str(PropBundle.prepare("", "", "", shared_data).error).contains("déjà utilisé"),
		"the grouped fallback also reserves a donor used by a world mask")
	check(not PropModels.available_profiles({"7093332492623251408": true}).any(func(profile): return profile.name == "prop_barrier_windsock_01a"),
		"the numeric stock key reserves the same resource")
	var neighbour := original(MapperDocument.new(), "d14bcc1d", "veg_pot_areca_palm_sml_01.#ft", Vector3(-1172.66, 214.513779, 0.937062))
	var nearby := {neighbour: {"id": neighbour, "base": MapperWorldEdit.make_record("d14bcc1d", "veg_pot_areca_palm_sml_01.#ft",
		Transform3D(Basis.IDENTITY, Vector3(-1172.66, 0.937062, -214.513779)))}}
	var ambiguous := MapperRuntimeExport.build(doc, catalogue.by_name, nearby)
	check(ambiguous.masks == 0 and ambiguous.skipped.size() == 3, "warn before masking two indistinguishable live instances")
	var twins := MapperDocument.new()
	var twin_records := {}
	for x in [10.0, 10.1]:
		var id := original(twins, "d14bcc1d", "veg_pot_areca_palm_sml_01.#ft", Vector3(x, 20, 1))
		twins.world_edits[id].removed = true
		twin_records[id] = {"id": id, "base": twins.world_edits[id]}
	var twin_export := MapperRuntimeExport.build(twins, catalogue.by_name, twin_records)
	check(twin_export.masks == 2 and twin_export.skipped.is_empty() and twin_export.warnings.is_empty(),
		"two deleted twins 10 cm apart are both exported")
	check(twin_export.package.count(" 0.900000") == 2, "a deleted twin does not shrink the radius")
	twins.world_edits[twin_records.keys()[1]].layer = "Pause"
	twins.world_layers.Pause = false
	var one_twin := MapperRuntimeExport.build(twins, catalogue.by_name, twin_records)
	check(one_twin.masks == 0 and one_twin.skipped.size() == 1, "a twin kept in the world is still protected")
	check(export.warnings.size() == 1 and MapperRuntimeExport.build(MapperDocument.new(), catalogue.by_name).warnings.is_empty(),
		"deletions exported without their loaded surroundings are reported")
	var building := MapperDocument.new()
	var building_records := {}
	for i in 33:
		var id := original(building, "0d7960c3", "ss_13_wall.#dr", Vector3(i * 2.0, 300, 1))
		building.world_edits[id].removed = true
		building_records[id] = {"id": id, "base": building.world_edits[id]}
	var building_export := MapperRuntimeExport.build(building, catalogue.by_name, building_records)
	check(building_export.masks == 33 and building_export.warnings.size() == 2, "warns about building parts and more deletions than the MapLoader hides at once")
	building.world_edits[building_records.keys()[0]].removed = false
	check(MapperRuntimeExport.build(building, catalogue.by_name, building_records).warnings.size() == 1, "32 deletions fit")
	var spread := []
	for i in 200: spread.append(Vector3(i * 10.0, 0, 0))
	check(not MapperRuntimeExport.over_budget(spread), "deletions spread along a road stay under the limit")
	var two_groups := []
	for i in 40: two_groups.append_array([Vector3(i * 0.5, 0, 0), Vector3(300 + i * 0.5, 0, 0)])
	check(MapperRuntimeExport.crowded(two_groups, 64, 160.0) and not MapperRuntimeExport.crowded(two_groups, 80, 160.0),
		"a player between two groups counts both")
	var world := MapperLiveWorld.new()
	var palm_edit: Dictionary = twins.world_edits[twin_records.keys()[0]]
	world.remember_surroundings(twin_records, {palm_edit_id(palm_edit): palm_edit})
	var elsewhere := MapperRuntimeExport.build(twins, catalogue.by_name, world.export_records())
	check(world.world_records.is_empty() and elsewhere.package == one_twin.package and elsewhere.skipped == one_twin.skipped
		and elsewhere.warnings.is_empty(), "the export is the same once the camera has left the area")
	var moved_id: String = twin_records.keys()[0]
	var relocated := {moved_id: {"id": moved_id, "base": palm_edit, "relocated": true}}
	check(MapperRuntimeExport.build(twins, catalogue.by_name, relocated).warnings.size() == 1,
		"an object seen only where it was moved is reported as unchecked")
	world.free()
	var path := MapperPaths.root() + "/diagnostics/maploader-31-fixture"
	var saved := MapperRuntimeExport.save_package(path, export, "Test export")
	check(saved.error == OK and saved.mirrors == OK and FileAccess.get_file_as_string(path + "/mapping.rmp") == export.package, "normal export writer creates one runtime package")
	var cleared := MapperRuntimeExport.build(MapperDocument.new(), catalogue.by_name)
	check(cleared.package == "MAPLOADER_WORLD 1\n" and cleared.count == 0, "valid empty export to restore the map")
	var mixed := MapperDocument.new()
	catalogue.add_custom_models({"custom_fixture": {"label": "Prop importé"}})
	var prop := mixed.add(catalogue.by_name["custom_fixture"], [10.0, 20.0, 3.0])
	prop.size_factor = 1.5
	mixed.add(catalogue.by_name["cheetah2"], [12.0, 20.0, 3.0])
	var plan := MapperRuntimeExport.build(mixed, catalogue.by_name, {}, {}, true)
	check(plan.count == 1 and plan.package.contains("cheetah2") and plan.props.size() == 1 and plan.skipped.is_empty(),
		"Mixed export keeps the stock car and requests a native custom resource")
	check(plan.props[0].position == [10.0, 20.0, 3.0] and plan.props[0].scale == 1.5, "Custom export preserves the authored placement and size")
	print("RUNTIME EXPORT TESTS failures=", failed)
	quit(0 if failed == 0 else 1)
