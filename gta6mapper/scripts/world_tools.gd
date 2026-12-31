class_name MapperWorldTools
extends RefCounted

const EDIT = preload("res://scripts/world_edit.gd")
var app
var panel: VBoxContainer
var actions: VBoxContainer
var title: Label
var props_panel: VBoxContainer
var inspector: Label
var controls := {}
var highlight: Node3D
var cut_preview: MeshInstance3D
var selected: Dictionary = {}
var mode := 0
var original := false
var collisions := false
var cut_hit := {}
var pending_cut := {}
var needs_highlight := false
var elapsed := 0.0

func _init(editor) -> void:
	app = editor

func build(right: VBoxContainer, normal: VBoxContainer) -> void:
	props_panel = normal
	var scroll := ScrollContainer.new()
	scroll.name = "WorldInspector"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	panel = VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(panel)
	scroll.hide()
	panel.add_theme_constant_override("separation", 10)
	var ui: MapperShell = app.shell
	title = ui.section(panel, "")
	title.theme_type_variation = "Title"
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	inspector = ui.wrapped(panel, "")
	actions = VBoxContainer.new()
	panel.add_child(actions)
	controls.transform = action_button(actions, "Transformer…", "move", transform_dialog, "Déplacement, cap et échelle")
	controls.duplicate = action_button(actions, "Dupliquer", "copy", duplicate_selected, "Ctrl+D · ajoute une copie indépendante au projet")
	controls.replace = action_button(actions, "Remplacer…", "swap", func(): app.shell.pick_model("Remplacer", replace_selected), "Choisis le nouveau modèle dans le catalogue")
	controls.hide = action_button(actions, "Masquer ou réafficher", "eye_off", toggle_hidden)
	controls.restore = action_button(actions, "Restaurer l’original", "restore", restore_selected)
	controls.delete = action_button(actions, "Supprimer", "trash", remove_selected, "Suppr · Ctrl+Z pour annuler")
	controls.cut = action_button(panel, "Ouvrir la façade ici…", "cut", cut_dialog, "Découpe locale du maillage dans le mappeur")
	controls.cut.theme_type_variation = "Primary"
	controls.sill = action_button(panel, "Régler le seuil de la dernière ouverture…", "ruler", adjust_sill)
	controls.place = action_button(panel, "Placer une porte ou un encadrement…", "pin", func(): app.shell.pick_model("Placer ici", place_in_opening))
	var collision := CheckButton.new()
	collision.text = MapperI18n.text("Collisions de la sélection")
	collision.toggled.connect(func(value): collisions = value; needs_highlight = true)
	panel.add_child(collision)

func action_button(parent: Node, caption: String, icon: String, callback: Callable, tip := "") -> Button:
	var b: Button = app.button(MapperI18n.text(caption), parent, callback, MapperI18n.text(tip) if not tip.is_empty() else "", icon)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.custom_minimum_size.y = 34
	return b

func attach() -> void:
	highlight = Node3D.new()
	app.world_root.add_child(highlight)
	cut_preview = opening_outline(Color("#ffcd68"))
	cut_preview.hide()
	app.world_root.add_child(cut_preview)
	if app.live_world != null:
		app.live_world.changed.connect(func(): if mode != 0 and not selected.is_empty(): needs_highlight = true)
		app.live_world.geometry_finished.connect(finish_cut)
	refresh()

func action(index: int) -> void:
	match index:
		0: set_mode(0)
		1: set_mode(1)
		2: set_mode(2)
		3: records_dialog()
		4: layer_dialog()
		5: set_compare(not original)
		6: block_dialog()
		7: app.plot_tools.open()
		8: set_mode(3)

func set_mode(value: int) -> void:
	if value in [1, 2] and (app.live_world == null or not app.live_world.enabled):
		app.status(MapperI18n.text("Activez le détail automatique pour sélectionner les éléments d’origine."))
		app.shell.sync_mode()
		return
	mode = value
	app.plot_tools.cancel()
	props_panel.visible = mode == 0
	panel.get_parent().visible = mode in [1, 2]
	app.terrain_tools.set_active(mode == 3)
	if mode == 3:
		reset_selection()
		if original: set_compare(false)
	if mode != 0:
		app.placing = false
		app.measure_mode = false
		app.ghost.hide()
		app.gizmo.active = false
		app.outline.hide()
	else:
		if original: set_compare(false)
		app.refresh_selection()
		app.view_label.text = "Perspective"
	if mode == 1: app.view_label.text = MapperI18n.text("Sélection du monde")
	if mode == 2: app.view_label.text = MapperI18n.text("Édition géométrique")
	if mode == 3: app.view_label.text = MapperI18n.text("Terrain")
	app.canvas.grab_focus()
	refresh()

func click(mouse: Vector2, toggle: bool) -> void:
	var hit: Dictionary = app.live_world.pick_instance(app.cam.project_ray_origin(mouse), app.cam.project_ray_normal(mouse))
	if not toggle: selected.clear()
	cut_hit.clear()
	if hit.is_empty():
		app.status(MapperI18n.text("Aucun élément détaillé à cet endroit."))
	else:
		var id: String = hit.world_id
		if toggle and selected.has(id):
			selected.erase(id)
		else:
			selected[id] = app.live_world.world_records[id].base
			if mode == 2:
				cut_hit = hit
				app.status(MapperI18n.text("Façade visée. Cliquez sur « Ouvrir la façade ici… » pour délimiter l’ouverture."))
	refresh()

func sync() -> void:
	app.terrain_tools.sync()
	if app.plot_tools != null: app.plot_tools.refresh()
	if app.live_world == null: return
	app.live_world.set_edits(app.doc.world_edits, app.doc.world_layers, original, app.doc.enabled_plots())
	for edit in app.doc.world_edits.values():
		if edit.replacement == "": continue
		var scene: PackedScene = app.assets.scenes.get(edit.replacement)
		if scene != null: app.live_world.set_replacement(edit.replacement, scene)
		else: app.assets.request(edit.replacement)
	refresh()

func reset_selection() -> void:
	selected.clear()
	cut_hit.clear()
	pending_cut.clear()
	refresh()

func set_compare(value: bool) -> void:
	original = value
	app.objects_root.visible = not value
	cut_hit.clear()
	sync()
	app.status(MapperI18n.text("Carte originale affichée") if original else MapperI18n.text("Modifications du projet affichées"))

func refresh() -> void:
	if inspector == null: return
	var count := selected.size()
	var edit: Dictionary = current(selected.keys()[0]) if count == 1 else {}
	if count == 1:
		var pose := EDIT.effective_transform(edit)
		var coordinates: Array = app.v2g(pose.origin)
		title.text = str(edit.label)
		title.tooltip_text = title.text
		inspector.text = MapperI18n.text("%s\nX %.2f   Y %.2f   Z %.2f\nCap ajouté %.1f° · échelle %s\n%s") % [
			edit.layer, coordinates[0], coordinates[1], coordinates[2], edit.yaw,
			" × ".join(PackedStringArray(edit.scale.map(func(v): return "%.2f" % float(v)))), description(edit)]
	else:
		title.text = MapperI18n.text("%d éléments sélectionnés") % count
		inspector.text = ""
	var paused := original or count == 0
	actions.visible = count > 0
	for key in ["transform", "duplicate", "replace", "delete", "hide", "restore"]:
		controls[key].disabled = paused
	controls.cut.visible = mode == 2
	controls.cut.disabled = paused or cut_hit.is_empty() or count != 1 or not pending_cut.is_empty()
	var has_cut: bool = not edit.get("cuts", []).is_empty()
	controls.sill.visible = mode == 2 and has_cut
	controls.sill.disabled = paused or not has_cut or not pending_cut.is_empty() or not EDIT.active(edit, app.doc.world_layers) or edit.replacement != "" or edit.hidden or edit.removed
	controls.place.visible = mode == 2
	controls.place.disabled = paused or count != 1 or edit.get("cuts", []).is_empty()
	needs_highlight = true
	app.shell.sync()

func tick(dt: float) -> void:
	elapsed += dt
	if not needs_highlight or elapsed < 0.1 or highlight == null: return
	elapsed = 0.0
	needs_highlight = false
	for child in highlight.get_children():
		highlight.remove_child(child)
		child.queue_free()
	if mode == 0 or app.live_world == null: return
	for id in selected:
		var entry: Dictionary = app.live_world.world_records.get(id, {})
		if entry.is_empty() or not entry.shown or not entry.get("bounded", false): continue
		if mode == 2:
			var edit: Dictionary = app.live_world.edits.get(id, {})
			if not original and edit.get("replacement", "") == "":
				for cut in edit.get("cuts", []):
					var outline := opening_outline(Color("#6edbff"))
					var box: Transform3D = entry.pose * EDIT.unpack_transform(cut.transform)
					set_opening_outline(outline, box, EDIT.vector(cut.half_size))
					highlight.add_child(outline)
		else:
			var line := MeshInstance3D.new()
			line.mesh = app.box_lines(entry.bounds)
			line.material_override = app.line_material(Color("#6edbff"))
			line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			highlight.add_child(line)
		if collisions:
			app.live_world.make_model_solid(str(entry.base.model))
			for shape: CollisionShape3D in entry.shapes:
				if not is_instance_valid(shape): continue
				var debug := MeshInstance3D.new()
				debug.mesh = shape.shape.get_debug_mesh()
				debug.transform = shape.global_transform
				debug.material_override = app.line_material(Color(0.42, 0.9, 0.4, 0.42))
				debug.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				highlight.add_child(debug)
	if not cut_hit.is_empty():
		var marker: Vector3 = cut_hit.position
		highlight.add_child(app.make_lines(PackedVector3Array([marker, marker + cut_hit.normal * 0.45]), Color("#ffcd68")))

func opening_outline(color: Color) -> MeshInstance3D:
	var outline := MeshInstance3D.new()
	outline.mesh = app.box_lines(AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE))
	outline.material_override = app.line_material(color)
	outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return outline

func set_opening_outline(outline: MeshInstance3D, box: Transform3D, half_size: Vector3) -> void:
	outline.transform = box * Transform3D(Basis.from_scale(half_size * 2.0), Vector3.ZERO)

func current(id: String) -> Dictionary:
	return app.doc.world_edits.get(id, selected.get(id, {})).duplicate(true)

func description(edit: Dictionary) -> String:
	if edit.removed: return MapperI18n.text("Supprimé")
	if edit.hidden: return MapperI18n.text("Masqué")
	if edit.replacement != "": return MapperI18n.text("Remplacé par ") + edit.replacement
	if not edit.cuts.is_empty(): return MapperI18n.text("%d découpe(s)") % edit.cuts.size()
	return MapperI18n.text("Transformé") if edit != EDIT.make_record(edit.model, edit.label, EDIT.unpack_transform(edit.origin)) else "Original"

func patch(action: Callable, message: String) -> void:
	if original or selected.is_empty(): return
	app.doc.checkpoint()
	for id in selected:
		var edit := current(id)
		action.call(edit)
		app.doc.world_edits[id] = edit
	sync()
	app.status(message)

func remove_selected() -> void:
	patch(func(edit): edit.removed = true, MapperI18n.text("%d élément(s) supprimé(s) · Ctrl+Z pour annuler") % selected.size())

func duplicate_selected() -> void:
	if original or selected.is_empty(): return
	var copies := []
	for id in selected:
		var edit: Dictionary = app.doc.world_edits.get(id, {})
		if edit.is_empty() or not EDIT.active(edit, app.doc.world_layers):
			edit = selected[id]
		if edit.hidden or edit.removed or not edit.cuts.is_empty(): continue
		var name := str(edit.replacement)
		if name.is_empty(): name = MapperRuntimeExport.stock_name(str(edit.label))
		var model: Dictionary = app.cat.by_name.get(name, {})
		if model.get("type") != "object": continue
		copies.append({"model": model, "pose": EDIT.effective_transform(edit)})
	if copies.is_empty():
		app.status(MapperI18n.text("Sélectionnez un prop visible et indépendant dont le modèle est dans le catalogue."))
		return
	app.doc.checkpoint()
	var ids := []
	var preview_only := 0
	var offset := Vector3.RIGHT * maxf(app.snap_size.value, 1.0)
	for copy in copies:
		var pose: Transform3D = copy.pose
		var x := pose.basis.x
		var heading := atan2(-x.z, x.x)
		var yaw := Basis(Vector3.UP, heading)
		var item: Dictionary = app.doc.add(copy.model, app.v2g(pose.origin + offset))
		item.rot = fposmod(rad_to_deg(heading), 360.0)
		if not pose.basis.is_equal_approx(yaw):
			item.visual_basis = EDIT.pack_transform(Transform3D(yaw.inverse() * pose.basis, Vector3.ZERO)).slice(0, 9)
			preview_only += 1
		ids.append(item.id)
	var skipped := selected.size() - copies.size()
	app.doc.selection = ids
	reset_selection()
	set_mode(0)
	app.refresh_objects()
	var message := MapperI18n.text("%d copie(s) ajoutée(s) au projet · Ctrl+Z pour annuler") % ids.size()
	if skipped > 0: message += MapperI18n.text(" · %d élément(s) non duplicable(s)") % skipped
	if preview_only > 0: message += MapperI18n.text(" · %d copie(s) avec échelle ou inclinaison, réservée(s) à l’éditeur") % preview_only
	app.status(message)

func toggle_hidden() -> void:
	patch(func(edit): edit.hidden = not edit.hidden, MapperI18n.text("Visibilité des éléments modifiée"))

func restore_selected() -> void:
	if original: return
	restore_ids(selected.keys())

func restore_ids(ids: Array) -> void:
	var existing := ids.filter(func(id): return app.doc.world_edits.has(id))
	if existing.is_empty(): return
	app.doc.checkpoint()
	for id in existing: app.doc.world_edits.erase(id)
	cut_hit.clear()
	sync()
	app.status(MapperI18n.text("%d élément(s) restauré(s)") % existing.size())

func replace_selected() -> void:
	if app.chosen.is_empty() or app.cat.by_name[app.chosen].type != "object":
		app.status(MapperI18n.text("Sélectionnez un prop dans le catalogue pour le remplacement."))
		return
	var model: String = app.chosen
	patch(func(edit): edit.replacement = model; edit.hidden = false; edit.removed = false, MapperI18n.text("Remplacement demandé : ") + model)

func focus() -> void:
	if selected.is_empty(): return
	var id: String = selected.keys()[0]
	var edit := current(id)
	var entry: Dictionary = app.live_world.world_records.get(id, {})
	var position := EDIT.effective_transform(edit).origin
	var distance := 15.0
	if not entry.is_empty() and entry.get("bounded", false):
		position = entry.bounds.get_center()
		distance = maxf(6.0, entry.bounds.size.length() * 1.6)
	app.cam.focus_point(position, distance)
	app.world.refresh()
	app.canvas.grab_focus()

func transform_dialog() -> void:
	if original or selected.is_empty(): return
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Transformer la sélection du monde"))
	var content := VBoxContainer.new()
	dialog.add_child(content)
	app.label(MapperI18n.text("Déplacement relatif (mètres, axes du jeu)"), content)
	var moves := []
	for axis in ["X", "Y", "Z"]:
		var line: HBoxContainer = app.row(content)
		app.label(axis, line)
		moves.append(app.spin(line, 0, -10000, 10000, 0.05))
	app.label(MapperI18n.text("Rotation ajoutée (degrés)"), content)
	var yaw: SpinBox = app.spin(content, 0, -360, 360, 1)
	app.label(MapperI18n.text("Facteurs d’échelle (axes locaux)"), content)
	var size := []
	for axis in [MapperI18n.text("Largeur"), MapperI18n.text("Hauteur"), MapperI18n.text("Profondeur")]:
		var line: HBoxContainer = app.row(content)
		app.label(axis, line)
		size.append(app.spin(line, 1, 0.01, 100, 0.01))
	dialog.confirmed.connect(func():
		var delta: Vector3 = app.g2v([moves[0].value, moves[1].value, moves[2].value])
		patch(func(edit):
			edit.offset = EDIT.pack_vector((EDIT.vector(edit.offset) + delta).clamp(Vector3.ONE * -100000.0, Vector3.ONE * 100000.0))
			edit.yaw = fposmod(edit.yaw + yaw.value, 360.0)
			var factor := Vector3(size[0].value, size[1].value, size[2].value)
			edit.scale = EDIT.pack_vector((EDIT.vector(edit.scale) * factor).clamp(Vector3.ONE * 0.01, Vector3.ONE * 100.0)),
			MapperI18n.text("Transformation appliquée au monde"))
	)
	dialog.popup_centered()

func cut_dialog() -> void:
	if original or selected.size() != 1 or cut_hit.is_empty() or not pending_cut.is_empty(): return
	var id: String = selected.keys()[0]
	var draft := current(id)
	if draft.replacement != "" or draft.cuts.size() >= 12:
		app.status(MapperI18n.text("Découpe indisponible sur ce remplacement ou limite de 12 découpes atteinte."))
		return
	var point: Vector3 = cut_hit.position
	var normal: Vector3 = cut_hit.normal
	var toward := Vector3(normal.x, 0, normal.z).normalized()
	if absf(normal.y) > 0.65 or toward.is_zero_approx():
		app.status(MapperI18n.text("Cliquez une surface verticale pour créer une ouverture."))
		return
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Découper une ouverture"))
	dialog.ok_button_text = MapperI18n.text("Découper")
	var content := VBoxContainer.new()
	dialog.add_child(content)
	app.label(MapperI18n.text("Largeur (m)"), content)
	var width: SpinBox = app.spin(content, 1.1, 0.1, 30, 0.05)
	app.label(MapperI18n.text("Hauteur (m)"), content)
	var height: SpinBox = app.spin(content, 2.15, 0.1, 30, 0.05)
	app.label(MapperI18n.text("Profondeur traversée (m)"), content)
	var depth: SpinBox = app.spin(content, 1.0, 0.1, 20, 0.05)
	app.label(MapperI18n.text("Altitude du bas de l’ouverture (Z jeu)"), content)
	var bottom: SpinBox = app.spin(content, point.y - 1.0, -1000, 10000, 0.025)
	app.label(MapperI18n.text("Le cadre jaune délimite la partie retirée dans le mappeur."), content, true)
	var box_from_fields := func() -> Transform3D:
		var centre := Vector3(point.x, bottom.value + height.value * 0.5, point.z) - toward * depth.value * 0.25
		return Transform3D(Basis(Vector3.UP.cross(toward), Vector3.UP, toward), centre)
	var half_from_fields := func() -> Vector3:
		return Vector3(width.value, height.value, depth.value) * 0.5
	var preview := func():
		set_opening_outline(cut_preview, box_from_fields.call(), half_from_fields.call())
	for field: SpinBox in [width, height, depth, bottom]:
		field.value_changed.connect(func(_value: float): preview.call())
	preview.call()
	dialog.confirmed.connect(func():
		var local_box: Transform3D = EDIT.effective_transform(draft).affine_inverse() * box_from_fields.call()
		draft.cuts.append({"transform": EDIT.pack_transform(local_box), "half_size": EDIT.pack_vector(half_from_fields.call())})
		start_cut(id, draft)
	)
	show_cut_dialog(dialog, 315)

func adjust_sill() -> void:
	if original or selected.size() != 1 or not pending_cut.is_empty(): return
	var id: String = selected.keys()[0]
	if not app.live_world.edits.has(id): return
	var draft := current(id)
	if draft.cuts.is_empty() or draft.replacement != "" or draft.removed or draft.hidden: return
	var cut: Dictionary = draft.cuts.back()
	var pose := EDIT.effective_transform(draft)
	var box := pose * EDIT.unpack_transform(cut.transform)
	var half := EDIT.vector(cut.half_size)
	var sill := (box * Vector3(0, -half.y, 0)).y
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Régler le seuil de l’ouverture"))
	dialog.ok_button_text = MapperI18n.text("Appliquer")
	var content := VBoxContainer.new()
	dialog.add_child(content)
	app.label(MapperI18n.text("Altitude du bas de l’ouverture (Z jeu)"), content)
	var bottom: SpinBox = app.spin(content, sill, -1000, 10000, 0.025)
	var preview := func(value: float):
		set_opening_outline(cut_preview, box.translated(Vector3.UP * (value - sill)), half)
	bottom.value_changed.connect(preview)
	preview.call(bottom.value)
	dialog.confirmed.connect(func():
		if absf(bottom.value - sill) < 0.001: return
		cut.transform = EDIT.pack_transform(pose.affine_inverse() * box.translated(Vector3.UP * (bottom.value - sill)))
		start_cut(id, draft)
	)
	show_cut_dialog(dialog, 200)

func show_cut_dialog(dialog: AcceptDialog, height: int) -> void:
	dialog.visibility_changed.connect(func(): cut_preview.visible = dialog.visible)
	dialog.tree_exiting.connect(cut_preview.hide)
	var window_size: Vector2i = app.get_window().size
	if window_size.x >= 480 and window_size.y >= height + 80:
		dialog.popup(Rect2i(window_size.x - 480, 80, 460, height))
	else:
		dialog.popup_centered()

func start_cut(id: String, draft: Dictionary) -> void:
	var definition: Dictionary = app.live_world.definitions.get(draft.model, {})
	if definition.is_empty() or not pending_cut.is_empty():
		app.status(MapperI18n.text("Attendez le chargement du modèle sélectionné."))
		return
	var key: String = app.live_world.request_geometry(id, draft, definition.parts)
	pending_cut = {"id": id, "key": key, "draft": draft, "previous": current(id)}
	app.status(MapperI18n.text("Calcul de l’ouverture et des collisions…"))
	refresh()
	if app.live_world.geometry_cache.has(key):
		finish_cut(key, app.live_world.geometry_cache[key])

func finish_cut(key: String, result: Dictionary) -> void:
	if pending_cut.get("key", "") != key: return
	var task := pending_cut
	pending_cut = {}
	if current(task.id) != task.previous:
		refresh()
		app.status(MapperI18n.text("Découpe annulée après un changement de sélection ou de projet."))
		return
	if result.has("error") or not result.get("changed", false):
		refresh()
		app.status(result.get("error", MapperI18n.text("Le volume ne traverse aucune face. Ajustez le point ou la profondeur.")))
		return
	app.doc.checkpoint()
	app.doc.world_edits[task.id] = task.draft
	sync()
	app.status(MapperI18n.text("Ouverture créée. La collision a été recalculée."))

func place_in_opening() -> void:
	if selected.size() != 1 or original: return
	var edit := current(selected.keys()[0])
	if edit.cuts.is_empty() or app.chosen.is_empty():
		app.status(MapperI18n.text("Sélectionnez une porte ou un encadrement dans le catalogue."))
		return
	if not app.assets.bounds.has(app.chosen):
		app.assets.request(app.chosen)
		app.status(MapperI18n.text("Le modèle se prépare. Relancez le placement dès que son aperçu apparaît."))
		return
	var cut: Dictionary = edit.cuts.back()
	var box := EDIT.effective_transform(edit) * EDIT.unpack_transform(cut.transform)
	var bottom := box * Vector3(0, -float(cut.half_size[1]), 0)
	bottom.y -= app.assets.bounds[app.chosen].position.y
	app.doc.checkpoint()
	var item: Dictionary = app.doc.add(app.cat.by_name[app.chosen], app.v2g(bottom))
	item.rot = rad_to_deg(atan2(-box.basis.x.z, box.basis.x.x))
	item.layer = edit.layer
	app.doc.selection = [item.id]
	app.refresh_objects()
	app.status(MapperI18n.text("Modèle placé dans l’ouverture. Ajustez la porte en mode Objets ajoutés."))

func records_dialog() -> void:
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Modifications du monde"))
	var content := VBoxContainer.new()
	dialog.add_child(content)
	var list := ItemList.new()
	list.custom_minimum_size = Vector2(560, 250)
	content.add_child(list)
	for id in app.doc.world_edits:
		var edit: Dictionary = app.doc.world_edits[id]
		list.add_item("%s · %s · %s" % [edit.layer, edit.label, description(edit)])
		list.set_item_metadata(list.item_count - 1, id)
	if list.item_count == 0: app.label(MapperI18n.text("Aucune modification de la carte d’origine."), content, true)
	var buttons: HBoxContainer = app.row(content)
	app.button(MapperI18n.text("Cadrer"), buttons, func():
		var id := selected_record(list)
		if id == "" or app.live_world == null: return
		selected = {id: app.doc.world_edits[id]}
		set_mode(1)
		focus()
		dialog.queue_free()
	)
	app.button(MapperI18n.text("Restaurer la ligne"), buttons, func():
		var id := selected_record(list)
		if id == "": return
		restore_ids([id])
		list.remove_item(list.get_selected_items()[0])
	)
	app.button(MapperI18n.text("Tout restaurer…"), buttons, func():
		dialog.queue_free()
		if app.doc.world_edits.is_empty(): return
		var confirm: AcceptDialog = app.make_dialog(MapperI18n.text("Restaurer toute la carte"))
		confirm.dialog_text = MapperI18n.text("Retirer toutes les modifications du monde dans ce projet ? Vous pourrez annuler avec Ctrl+Z.")
		confirm.confirmed.connect(func(): restore_ids(app.doc.world_edits.keys()))
		confirm.popup_centered()
	)
	dialog.popup_centered()

func selected_record(list: ItemList) -> String:
	var indices := list.get_selected_items()
	return str(list.get_item_metadata(indices[0])) if not indices.is_empty() else ""

func layer_dialog() -> void:
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Calques du monde"))
	var content := VBoxContainer.new()
	dialog.add_child(content)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(460, 190)
	content.add_child(scroll)
	var options := VBoxContainer.new()
	scroll.add_child(options)
	var layers: Dictionary = app.doc.world_layers.duplicate()
	for item in app.doc.objects:
		if not layers.has(item.layer): layers[item.layer] = true
	for edit in app.doc.world_edits.values():
		if not layers.has(edit.layer): layers[edit.layer] = true
	if layers.is_empty(): layers[EDIT.WORLD_LAYER] = true
	var checks := {}
	for name in layers:
		var item := CheckBox.new()
		item.text = str(name)
		item.button_pressed = layers[name]
		options.add_child(item)
		checks[name] = item
	var field := LineEdit.new()
	field.placeholder_text = MapperI18n.text("Affecter la sélection à un calque")
	field.max_length = 80
	field.editable = not selected.is_empty() and not original
	content.add_child(field)
	dialog.confirmed.connect(func():
		var name := field.text.strip_edges()
		app.doc.checkpoint()
		for layer in checks: app.doc.world_layers[layer] = checks[layer].button_pressed
		if name != "" and not original:
			if not app.doc.world_layers.has(name): app.doc.world_layers[name] = true
			for id in selected:
				var edit := current(id)
				edit.layer = name
				app.doc.world_edits[id] = edit
		sync()
		app.refresh_objects()
	)
	dialog.popup_centered()

func block_dialog() -> void:
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Ajouter un bloc intérieur"))
	var content := VBoxContainer.new()
	dialog.add_child(content)
	var kind := OptionButton.new()
	for name in [MapperI18n.text("Sol"), MapperI18n.text("Cloison"), MapperI18n.text("Plafond"), MapperI18n.text("Bloc")]: kind.add_item(name)
	content.add_child(kind)
	var values := []
	for label in [MapperI18n.text("Largeur X (m)"), MapperI18n.text("Hauteur Z (m)"), MapperI18n.text("Profondeur Y (m)")]:
		var line: HBoxContainer = app.row(content)
		app.label(label, line)
		values.append(app.spin(line, 1, 0.02, 100, 0.05))
	var presets := [Vector3(4, 0.16, 4), Vector3(3, 2.6, 0.15), Vector3(4, 0.16, 4), Vector3.ONE]
	var fill := func(index: int):
		for axis in 3: values[axis].value = presets[index][axis]
	fill.call(0)
	kind.item_selected.connect(fill)
	app.label(MapperI18n.text("Le bloc est enregistré dans le projet. Le MapLoader ne prend en charge que les modèles du jeu."), content, true)
	dialog.get_ok_button().text = MapperI18n.text("Placer dans la vue")
	dialog.add_cancel_button(MapperI18n.text("Annuler"))
	dialog.canceled.connect(dialog.queue_free)
	dialog.confirmed.connect(func(): app.prepare_block(Vector3(values[0].value, values[1].value, values[2].value), kind.get_item_text(kind.selected)))
	dialog.popup_centered()
