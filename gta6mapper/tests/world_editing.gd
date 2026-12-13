extends SceneTree

var failed := 0

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, test: String) -> void:
	print(("PASS " if condition else "FAIL ") + test)
	if not condition: failed += 1

func matrix(at: Vector3) -> Array:
	return [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, at.x, -at.z, at.y, 1]

func def_box(size: Vector3, offset: Vector3) -> Dictionary:
	var box := BoxMesh.new()
	box.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#ad9585")
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, material)
	var shape := mesh.create_trimesh_shape()
	shape.backface_collision = true
	return {"parts": [{"mesh": mesh, "shape": shape, "xf": Transform3D(Basis.IDENTITY, offset)}], "bytes": 200}

func source(model: String, label: String, at: Vector3) -> Dictionary:
	return {"path": "", "label": label, "signature": hash([model, at]), "transforms": [matrix(at)]}

func settle(live, model: String) -> void:
	for i in 3: await physics_frame
	if live.wanted.has(model) and not live.groups.has(model): live.mount_model(model)
	for i in 3: await physics_frame

func finish_geometry(app, live) -> void:
	for i in 360:
		await process_frame
		live.poll_geometry()
		if app.world_tools.pending_cut.is_empty(): return

func run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.world.active = false
	var live := MapperLiveWorld.new()
	live.enabled = false
	live.camera = app.cam
	live.context = app.world
	app.world_root.add_child(live)
	live.set_process(false)
	live.visible = true
	live.enabled = true
	app.live_world = live
	live.geometry_finished.connect(app.world_tools.finish_cut)
	var a := Vector3(11000, 104, 11000)
	var b := a + Vector3(4, 0, 0)
	var tree_model := "f1a0a001"
	var wall_model := "f1a0a002"
	live.definitions[tree_model] = def_box(Vector3(0.7, 3.0, 0.7), Vector3(0, 1.5, 0))
	live.definitions[wall_model] = def_box(Vector3(6, 3, 0.25), Vector3(0, 1.5, 0))
	live.wanted[tree_model] = source(tree_model, "Arbre de test", a)
	live.wanted[wall_model] = source(wall_model, "Façade de test", b)
	await settle(live, tree_model)
	await settle(live, wall_model)
	app.cam.jump(b + Vector3(-2, 2, 9), b + Vector3(-1, 1.3, 0))
	var from_tree := a + Vector3(0, 1.2, 5)
	var tree_hit := live.pick_instance(from_tree, Vector3.FORWARD)
	check(not tree_hit.is_empty(), "Original tree is selectable by its collision")
	if tree_hit.is_empty():
		await app.shutdown()
		quit(1)
		return
	var tree_id: String = tree_hit.world_id
	app.world_tools.set_mode(1)
	app.world_tools.selected[tree_id] = live.world_records[tree_id].base
	app.world_tools.remove_selected()
	await settle(live, tree_model)
	check(not live.world_records[tree_id].shown and live.pick_instance(from_tree, Vector3.FORWARD).is_empty(), "Remove tree removes rendering and collision")
	app.undo()
	await settle(live, tree_model)
	check(live.pick_instance(from_tree, Vector3.FORWARD).get("world_id") == tree_id, "Undo restores tree collision and identity")
	app.redo()
	await settle(live, tree_model)
	check(live.pick_instance(from_tree, Vector3.FORWARD).is_empty(), "Redo removes tree")
	app.world_tools.set_compare(true)
	await settle(live, tree_model)
	check(live.pick_instance(from_tree, Vector3.FORWARD).get("world_id") == tree_id, "Compare shows original without changing patch")
	app.world_tools.set_compare(false)
	await settle(live, tree_model)

	var from_wall := b + Vector3(0, 1.0, 5)
	var wall_hit := live.pick_instance(from_wall, Vector3.FORWARD)
	check(not wall_hit.is_empty(), "Wall can be picked before the cut")
	var wall_id: String = wall_hit.world_id
	app.world_tools.set_mode(2)
	app.world_tools.selected = {wall_id: live.world_records[wall_id].base}
	app.world_tools.cut_hit = wall_hit.duplicate()
	app.world_tools.cut_dialog()
	var dialog: AcceptDialog = app.ui.get_child(-1)
	var fields := []
	for child in dialog.get_child(0).get_children():
		if child is SpinBox: fields.append(child)
	check(fields.size() == 4 and app.world_tools.cut_preview.visible, "The opening dialog displays the opening volume")
	fields[0].value = 1.2
	fields[1].value = 2.2
	fields[3].value = b.y - 0.1
	var outline: MeshInstance3D = app.world_tools.cut_preview
	check(is_equal_approx(outline.transform.basis.x.length(), 1.2) and is_equal_approx(outline.transform.origin.y, b.y + 1.0), "The opening volume follows size and sill changes")
	dialog.hide()
	check(not outline.visible and not app.doc.world_edits.has(wall_id), "Closing the opening dialog only hides its preview")
	dialog.free()
	app.world_tools.cut_dialog()
	dialog = app.ui.get_child(-1)
	fields.clear()
	for child in dialog.get_child(0).get_children():
		if child is SpinBox: fields.append(child)
	fields[0].value = 1.2
	fields[1].value = 2.2
	fields[3].value = b.y - 0.1
	dialog.get_ok_button().pressed.emit()
	await finish_geometry(app, live)
	await settle(live, wall_model)
	check(app.doc.world_edits.has(wall_id), "Cut is committed after geometry worker succeeds")
	check(live.pick_instance(from_wall, Vector3.FORWARD).is_empty(), "Ray passes through new opening")
	var capsule := CapsuleShape3D.new()
	capsule.height = 1.7
	capsule.radius = 0.26
	var walk := PhysicsShapeQueryParameters3D.new()
	walk.shape = capsule
	walk.collision_mask = 2
	walk.transform = Transform3D(Basis.IDENTITY, from_wall)
	walk.motion = Vector3.FORWARD * 10
	var physics: PhysicsDirectSpaceState3D = app.cam.get_world_3d().direct_space_state
	check(physics.cast_motion(walk)[0] >= 0.99, "A standing capsule can pass through the opening")
	walk.transform.origin.x += 1.5
	check(physics.cast_motion(walk)[0] < 0.7, "The same capsule cannot pass through the adjacent wall")
	check(live.pick_instance(from_wall + Vector3(1.25, 0, 0), Vector3.FORWARD).get("world_id") == wall_id, "Adjacent wall retains geometry and collision")
	check(live.pick_instance(from_wall + Vector3(0, 1.45, 0), Vector3.FORWARD).get("world_id") == wall_id, "Wall above opening retains collision")
	var old_cut: Dictionary = app.doc.world_edits[wall_id].cuts.back().duplicate(true)
	app.world_tools.adjust_sill()
	dialog = app.ui.get_child(-1)
	var sill: SpinBox = dialog.get_child(0).get_child(1)
	sill.value += 0.45
	dialog.get_ok_button().pressed.emit()
	await finish_geometry(app, live)
	await settle(live, wall_model)
	var raised_cuts: Array = app.doc.world_edits[wall_id].cuts
	var height_change := MapperWorldEdit.unpack_transform(raised_cuts[0].transform).origin.y - MapperWorldEdit.unpack_transform(old_cut.transform).origin.y
	check(raised_cuts.size() == 1 and absf(height_change - 0.45) < 0.002, "Raising the sill updates the existing cut without adding a second hole")
	app.undo()
	await settle(live, wall_model)
	check(absf(MapperWorldEdit.unpack_transform(app.doc.world_edits[wall_id].cuts[0].transform).origin.y - MapperWorldEdit.unpack_transform(old_cut.transform).origin.y) < 0.002, "Undo restores the original sill height")
	live.drop_group(wall_model)
	await settle(live, wall_model)
	check(live.pick_instance(from_wall, Vector3.FORWARD).is_empty(), "Opening persists after group eviction and reload")
	app.doc.world_layers.Monde = false
	app.world_tools.sync()
	await settle(live, wall_model)
	check(live.pick_instance(from_wall, Vector3.FORWARD).get("world_id") == wall_id, "Disabling layer restores original wall for comparison")
	app.doc.world_layers.Monde = true
	app.world_tools.sync()
	await settle(live, wall_model)

	var door_model := ""
	for candidate in app.cat.by_name:
		if candidate.begins_with("prop_") and candidate.contains("door") and app.cat.by_name[candidate].type == "object":
			door_model = candidate
			break
	check(door_model != "", "Door model available in the catalog")
	if door_model != "":
		# A box stands in for the door geometry; test the placement transform and project workflow.
		app.chosen = door_model
		app.assets.bounds[door_model] = AABB(Vector3(-0.5, 0, -0.05), Vector3(1.0, 2.0, 0.1))
		app.world_tools.place_in_opening()
		var added: Dictionary = app.doc.objects.back() if not app.doc.objects.is_empty() else {}
		check(added.get("model", "") == door_model and absf(added.pos[0] - b.x) < 0.01 and absf(added.pos[2] - (b.y - 0.1)) < 0.02, "Door placement uses the opening centre and sill")
	var floor_centre := b + Vector3(0, -0.5, -2.0)
	var floor_item: Dictionary = app.doc.add_block(Vector3(3.0, 0.18, 3.0), app.v2g(floor_centre), "Sol de test")
	app.refresh_objects()
	await physics_frame
	await physics_frame
	var floor_from := floor_centre + Vector3(0, 3.0, 0)
	var floor_query := PhysicsRayQueryParameters3D.create(floor_from, floor_from + Vector3.DOWN * 5, 2)
	var floor_hit := physics.intersect_ray(floor_query)
	check(not floor_hit.is_empty() and floor_hit.collider.get_meta("id") == floor_item.id, "Interior floor can support placement and has collision")
	var file := MapperPaths.root() + "/diagnostics/test-world-project-3.json"
	check(MapperDocument.write_atomic(file, app.doc.project_json()) == OK, "World project saves")
	var expected: Dictionary = JSON.parse_string(app.doc.project_json()).world_edits
	app.new_project()
	await settle(live, wall_model)
	check(live.pick_instance(from_wall, Vector3.FORWARD).get("world_id") == wall_id, "New project restores original map")
	live.geometry_cache.clear()
	app.open_file(file)
	for i in 120:
		await process_frame
		if not live.groups.has(wall_model): live.mount_model(wall_model)
		live.poll_geometry()
		if live.geometry_thread == null and live.geometry_jobs.is_empty(): break
	await settle(live, wall_model)
	check(app.doc.world_edits == expected and not app.doc.objects.is_empty(), "Reopen restores world edits, added door and interior blocks")
	check(live.pick_instance(from_wall, Vector3.FORWARD).is_empty(), "Reopened project restores opening collision")
	check(app.doc.get_object(floor_item.id).has("block_size") and app.doc.placements_text().contains(door_model) and not app.doc.placements_text().contains(wall_model) and not app.doc.placements_text().contains("Sol de test"), "MapLoader export keeps its existing add-only format")
	app.world_tools.selected = {wall_id: live.world_records[wall_id].base}
	app.world_tools.patch(func(edit): edit.offset = [1.0, 0.0, 0.0]; edit.yaw = 10.0; edit.scale = [1.5, 1.0, 1.0], "Transformer")
	await settle(live, wall_model)
	var transformed: Transform3D = live.world_records[wall_id].pose
	check(absf(transformed.origin.x - (b.x + 1.0)) < 0.01 and absf(transformed.basis.x.length() - 1.5) < 0.001, "Translation, rotation and scale affect the streamed instance")
	app.world_tools.restore_ids([wall_id])
	await settle(live, wall_model)
	check(live.pick_instance(from_wall, Vector3.FORWARD).get("world_id") == wall_id, "Individual restore closes the original wall")
	app.world_tools.restore_ids([tree_id])
	await settle(live, tree_model)
	app.world_tools.selected = {tree_id: live.world_records[tree_id].base, wall_id: live.world_records[wall_id].base}
	app.world_tools.toggle_hidden()
	await settle(live, tree_model)
	await settle(live, wall_model)
	check(not live.world_records[tree_id].shown and not live.world_records[wall_id].shown, "Multi-selection visibility applies to both original elements")
	app.world_tools.restore_selected()
	await settle(live, wall_model)
	var replacement_model := "prop_barrier_windsock_01a"
	var standin := Node3D.new()
	var shape_preview := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.0, 0.4, 1.0)
	shape_preview.mesh = box
	shape_preview.position.y = 0.2
	standin.add_child(shape_preview)
	shape_preview.owner = standin
	var packed := PackedScene.new()
	packed.pack(standin)
	standin.free()
	app.assets.scenes[replacement_model] = packed
	app.chosen = replacement_model
	app.world_tools.selected = {wall_id: live.world_records[wall_id].base}
	app.world_tools.replace_selected()
	await settle(live, wall_model)
	check(app.doc.world_edits[wall_id].replacement == replacement_model and
		live.pick_instance(from_wall, Vector3.FORWARD).is_empty() and
		live.pick_instance(from_wall - Vector3.UP * 0.8, Vector3.FORWARD).get("world_id") == wall_id,
		"Replacement renders the new mesh and uses its collision")
	print("WORLD EDIT TESTS failures=", failed)
	await app.shutdown()
	quit(0 if failed == 0 else 1)
