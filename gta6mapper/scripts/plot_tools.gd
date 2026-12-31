class_name MapperPlotTools
extends RefCounted

# Modifier la ville > Vider une parcelle : frame, edit, list and analyse the plots of the project.
const ACTIVE := Color("#ff8a5c")
const CHOSEN := Color("#ffcd68")
const DISABLED := Color("#8d9299")
const MIN_SIDE := 0.5
const LISTED := 1500
var app
var layer: Node3D
var draft: Node3D
var framing := false
var first = null
var heading := 0.0
var selected := ""
var worker: Thread

func _init(editor) -> void:
	app = editor

func attach() -> void:
	layer = Node3D.new()
	app.world_root.add_child(layer)
	draft = box_node()
	draft.hide()
	app.world_root.add_child(draft)
	refresh()

func box_node() -> Node3D:
	var node := Node3D.new()
	var body := MeshInstance3D.new()
	body.mesh = BoxMesh.new()
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(body)
	var outline := MeshInstance3D.new()
	outline.mesh = app.box_lines(AABB(Vector3.ONE * -0.5, Vector3.ONE))
	outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(outline)
	return node

func show_box(node: Node3D, plot: Dictionary, color: Color) -> void:
	node.transform = MapperPlot.frame(plot) * Transform3D(Basis.from_scale(MapperPlot.half_size(plot) * 2.0), Vector3.ZERO)
	var glass := StandardMaterial3D.new()
	glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	glass.albedo_color = Color(color, 0.16)
	node.get_child(0).material_override = glass
	node.get_child(0).visible = plot.enabled
	node.get_child(1).material_override = app.line_material(color)

func refresh() -> void:
	if layer == null: return
	for child in layer.get_children():
		layer.remove_child(child)
		child.queue_free()
	if app.doc.get_plot(selected).is_empty(): selected = ""
	for plot in app.doc.plots:
		var node := box_node()
		show_box(node, plot, CHOSEN if plot.id == selected else (ACTIVE if plot.enabled else DISABLED))
		layer.add_child(node)

func open() -> void:
	if app.doc.plots.is_empty(): start()
	else: list_dialog()

func start() -> void:
	if app.doc.plots.size() >= MapperPlot.MAX_PLOTS:
		app.status(MapperI18n.text("Un projet contient 64 parcelles au maximum."))
		return
	if app.world_tools.mode != 0: app.world_tools.set_mode(0)
	app.placing = false
	app.measure_mode = false
	app.ghost.hide()
	framing = true
	first = null
	app.canvas.grab_focus()
	app.status(MapperI18n.text("Parcelle : clique un premier coin au niveau du sol, puis le coin opposé · Échap pour annuler"))

func cancel() -> void:
	framing = false
	first = null
	if draft != null: draft.hide()

func click(mouse: Vector2) -> void:
	if first == null:
		first = app.surface_point(mouse)
		heading = view_heading(app.cam.global_basis)
		app.status(MapperI18n.text("Parcelle : clique le coin opposé · Échap pour annuler"))
		return
	var plot := framed(first, ground_point(mouse), heading)
	if minf(plot.half[0], plot.half[1]) * 2.0 < MIN_SIDE:
		app.status(MapperI18n.text("Parcelle trop étroite : clique plus loin du premier coin."))
		return
	cancel()
	plot.zmax = suggested_top(plot)
	edit_dialog(plot, true)

func hover(mouse: Vector2) -> void:
	if first == null: return
	draft.show()
	show_box(draft, framed(first, ground_point(mouse), heading), CHOSEN)

# The opposite corner is read at the height of the first one, even when a roof is under the pointer.
func ground_point(mouse: Vector2) -> Vector3:
	var from: Vector3 = app.cam.project_ray_origin(mouse)
	var hit = Plane(Vector3.UP, first.y).intersects_ray(from, app.cam.project_ray_normal(mouse))
	return hit if hit is Vector3 and hit.distance_to(first) < MapperPlot.MAX_HALF * 2.0 else first

# The sides follow the screen, so that the rectangle opens under the pointer.
static func view_heading(view: Basis) -> float:
	var angle := rad_to_deg(atan2(-view.x.z, view.x.x))
	return fposmod(roundf(wrapf(angle, -45.0, 45.0)), 360.0)

func framed(a: Vector3, b: Vector3, angle: float) -> Dictionary:
	var local := Basis(Vector3.UP, deg_to_rad(angle)).inverse() * (b - a)
	var centre := (a + b) * 0.5
	return MapperPlot.make(app.doc.free_plot_id(), free_name(), [snappedf(centre.x, 0.01), snappedf(-centre.z, 0.01)],
		[clampf(snappedf(absf(local.x) * 0.5, 0.005), MapperPlot.MIN_HALF, MapperPlot.MAX_HALF),
			clampf(snappedf(absf(local.z) * 0.5, 0.005), MapperPlot.MIN_HALF, MapperPlot.MAX_HALF)],
		snappedf(a.y, 0.01), snappedf(a.y, 0.01) + 12.0, angle)

func free_name() -> String:
	var number: int = app.doc.plots.size() + 1
	while app.doc.plots.any(func(plot): return plot.name == MapperI18n.text("Parcelle %d") % number): number += 1
	return MapperI18n.text("Parcelle %d") % number

# One metre above the highest original standing in the rectangle.
func suggested_top(plot: Dictionary) -> float:
	var highest := float(plot.zmin) + 11.0
	if app.live_world != null:
		var tall := plot.duplicate()
		tall.zmax = float(plot.zmin) + 200.0
		var found := -INF
		for entry in app.live_world.world_records.values():
			if entry.get("bounded", false) and MapperPlot.contains(tall, entry.bounds.get_center()): found = maxf(found, entry.bounds.end.y)
		if found > float(plot.zmin) + 2.0: highest = found
	return snappedf(minf(highest + 1.0, float(plot.zmin) + 200.0), 0.01)

func commit(plot: Dictionary) -> void:
	app.doc.checkpoint()
	for i in app.doc.plots.size():
		if app.doc.plots[i].id == plot.id:
			app.doc.plots[i] = plot
			selected = plot.id
			app.world_tools.sync()
			return
	app.doc.plots.append(plot)
	selected = plot.id
	app.world_tools.sync()

func field(parent: Node, caption: String, value: float, low: float, high: float, step := 0.01) -> SpinBox:
	var line: HBoxContainer = app.row(parent)
	var text: Label = app.label(caption, line)
	text.custom_minimum_size.x = 190
	return app.spin(line, value, low, high, step)

func edit_dialog(source: Dictionary, is_new := false) -> AcceptDialog:
	var plot := source.duplicate(true)
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Nouvelle parcelle à vider") if is_new else MapperI18n.text("Modifier la parcelle"))
	var content := VBoxContainer.new()
	dialog.add_child(content)
	var name := LineEdit.new()
	name.name = "PlotName"
	name.max_length = 80
	name.text = plot.name
	content.add_child(name)
	var x := field(content, MapperI18n.text("Centre X (m)"), plot.center[0], -20000, 20000)
	var y := field(content, MapperI18n.text("Centre Y (m)"), plot.center[1], -20000, 20000)
	var width := field(content, MapperI18n.text("Largeur X (m)"), float(plot.half[0]) * 2.0, 0.1, 500)
	var depth := field(content, MapperI18n.text("Profondeur Y (m)"), float(plot.half[1]) * 2.0, 0.1, 500)
	var turn := field(content, MapperI18n.text("Cap · degrés"), plot.heading, 0, 360)
	var ground := field(content, MapperI18n.text("Hauteur du sol (Z jeu)"), plot.zmin, -1000, 10000)
	var height := field(content, MapperI18n.text("Hauteur à vider (m)"), float(plot.zmax) - float(plot.zmin), 0.1, 1000)
	var hint: Label = app.label(MapperI18n.text("Tout ce qui dépasse du sol dans la boîte sera retiré du jeu : bâtiment, versions lointaines, collisions et occlusion. Règle le sol juste au niveau du trottoir."), content, true)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 420
	var read := func():
		plot.center = [x.value, y.value]
		plot.half = [width.value * 0.5, depth.value * 0.5]
		plot.heading = fposmod(turn.value, 360.0)
		plot.zmin = ground.value
		plot.zmax = ground.value + height.value
		show_box(draft, plot, CHOSEN)
	for input: SpinBox in [x, y, width, depth, turn, ground, height]: input.value_changed.connect(func(_value: float): read.call())
	show_box(draft, plot, CHOSEN)
	draft.show()
	dialog.tree_exiting.connect(func(): if is_instance_valid(draft): draft.hide())
	dialog.get_ok_button().text = MapperI18n.text("Ajouter la parcelle") if is_new else MapperI18n.text("Appliquer")
	dialog.add_cancel_button(MapperI18n.text("Annuler"))
	dialog.canceled.connect(dialog.queue_free)
	dialog.confirmed.connect(func():
		for input: SpinBox in [x, y, width, depth, turn, ground, height]: input.apply()
		var label := name.text.strip_edges()
		if not label.is_empty(): plot.name = label
		if plot == source and not is_new: return
		read.call()
		if not MapperPlot.valid(plot):
			app.status(MapperI18n.text("Dimensions de parcelle invalides."))
			return
		commit(plot)
		app.status(MapperI18n.text("Parcelle enregistrée · « Vider une parcelle » pour l’analyser · Ctrl+Z pour annuler"))
	)
	dialog.popup_centered(Vector2i(480, 400))
	return dialog

func caption(plot: Dictionary) -> String:
	var text := "%s · %.1f × %.1f × %.1f m" % [plot.name, float(plot.half[0]) * 2.0, float(plot.half[1]) * 2.0, float(plot.zmax) - float(plot.zmin)]
	if not plot.keep.is_empty(): text += MapperI18n.text(" · %d objet(s) gardé(s)") % plot.keep.size()
	if not plot.enabled: text += MapperI18n.text(" · désactivée")
	return text

func list_dialog() -> AcceptDialog:
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Parcelles à vider"))
	dialog.get_ok_button().text = MapperI18n.text("Fermer")
	var content := VBoxContainer.new()
	dialog.add_child(content)
	var list := ItemList.new()
	list.name = "Plots"
	list.custom_minimum_size = Vector2(600, 200)
	content.add_child(list)
	var fill := func():
		list.clear()
		for plot in app.doc.plots:
			var index := list.add_item(caption(plot))
			list.set_item_metadata(index, plot.id)
			if plot.id == selected: list.select(index)
	if selected.is_empty() and not app.doc.plots.is_empty(): selected = app.doc.plots[0].id
	refresh()
	fill.call()
	list.item_selected.connect(func(index: int):
		selected = str(list.get_item_metadata(index))
		refresh())
	var with_plot := func(action: Callable, close: bool):
		if app.doc.get_plot(selected).is_empty(): return
		if close:
			dialog.hide()
			dialog.queue_free()
		action.call(selected)
		if not close: fill.call()
	var line: HBoxContainer = app.row(content)
	app.button(MapperI18n.text("Tracer une parcelle"), line, func():
		dialog.hide()
		dialog.queue_free()
		start())
	app.button(MapperI18n.text("Analyser"), line, func(): with_plot.call(analyse, true), MapperI18n.text("Lit les fichiers du jeu et montre ce qui sera retiré, découpé et gardé"))
	app.button(MapperI18n.text("Modifier…"), line, func(): with_plot.call(func(id): edit_dialog(app.doc.get_plot(id)), true))
	app.button(MapperI18n.text("Cadrer"), line, func(): with_plot.call(focus, true))
	line = app.row(content)
	app.button(MapperI18n.text("Dupliquer"), line, func(): with_plot.call(duplicate, false))
	app.button(MapperI18n.text("Activer ou désactiver"), line, func(): with_plot.call(toggle, false))
	app.button(MapperI18n.text("Supprimer"), line, func(): with_plot.call(remove, false))
	dialog.popup_centered(Vector2i(640, 320))
	return dialog

func toggle(id: String) -> void:
	var plot: Dictionary = app.doc.get_plot(id).duplicate(true)
	plot.enabled = not plot.enabled
	commit(plot)
	app.status(MapperI18n.text("Parcelle activée") if plot.enabled else MapperI18n.text("Parcelle désactivée · le décor d’origine revient"))

func duplicate(id: String) -> void:
	if app.doc.plots.size() >= MapperPlot.MAX_PLOTS:
		app.status(MapperI18n.text("Un projet contient 64 parcelles au maximum."))
		return
	var plot: Dictionary = app.doc.get_plot(id).duplicate(true)
	var angle := deg_to_rad(float(plot.heading))
	plot.id = app.doc.free_plot_id()
	plot.name = free_name()
	plot.keep = []
	plot.center = [float(plot.center[0]) + cos(angle) * float(plot.half[0]) * 2.0, float(plot.center[1]) + sin(angle) * float(plot.half[0]) * 2.0]
	commit(plot)

func remove(id: String) -> void:
	app.doc.checkpoint()
	app.doc.plots = app.doc.plots.filter(func(plot): return plot.id != id)
	app.world_tools.sync()
	app.status(MapperI18n.text("Parcelle supprimée · Ctrl+Z pour annuler"))

func focus(id: String) -> void:
	var plot: Dictionary = app.doc.get_plot(id)
	if plot.is_empty(): return
	selected = id
	refresh()
	app.cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	app.cam.focus_point(MapperPlot.frame(plot).origin, maxf(MapperPlot.half_size(plot).length() * 2.6, 12.0))
	app.world.refresh()
	app.canvas.grab_focus()

func analyse(id: String) -> void:
	if worker != null or app.facade_worker != null:
		app.status(MapperI18n.text("Attends la fin de l’export ou de l’analyse en cours."))
		return
	var plot: Dictionary = app.doc.get_plot(id).duplicate(true)
	worker = Thread.new()
	var started := worker.start(MapperPlotExport.inspect.bind(MapperPaths.root(), MapperPaths.game(), MapperPlotExport.plot_rows([plot])))
	if started != OK:
		worker = null
		app.show_export_result(MapperI18n.text("Analyse impossible"), error_string(started))
		return
	app.status(MapperI18n.text("Analyse de « %s » dans les fichiers du jeu… Tu peux continuer à travailler.") % plot.name)
	while worker.is_alive(): await app.get_tree().process_frame
	var result: Dictionary = worker.wait_to_finish()
	worker = null
	if app.shutting_down: return
	if not str(result.error).is_empty():
		app.show_export_result(MapperI18n.text("Analyse impossible"), result.error)
	elif app.doc.get_plot(id) != plot:
		app.status(MapperI18n.text("La parcelle a changé pendant l’analyse. Relance l’analyse."))
	else:
		app.status(MapperI18n.text("Analyse terminée"))
		report_dialog(id, result.report)

static func summary(report: Dictionary) -> String:
	var lines := PackedStringArray([MapperI18n.text("Retirés : %d objet(s) d’origine, %d version(s) lointaine(s), %d volume(s) de collision et %d élément(s) d’occlusion.") % [
		report.lowered.size(), MapperPlotExport.number(report.get("far")), MapperPlotExport.number(report.collisions.get("primitives")),
		MapperPlotExport.number(report.occlusion.get("triangles")) + MapperPlotExport.number(report.occlusion.get("boxes"))]])
	if not report.cut.is_empty():
		var cuts: Array = report.cut.map(func(entry): return "%s (%d)" % [entry_name(entry, "file"), MapperPlotExport.number(entry.get("faces"))])
		lines.append(MapperI18n.text("Maillages découpés, avec le nombre de faces retirées : ") + MapperPlotExport.listed(cuts))
	if not report.kept.is_empty():
		var kept: Array = report.kept.map(func(entry): return "%s (%s)" % [entry_name(entry, "model"), MapperPlotExport.reason_text(str(entry.get("reason", "")))])
		lines.append(MapperI18n.text("Laissés en place : ") + MapperPlotExport.listed(kept))
	lines.append(MapperI18n.text("Fichiers du jeu remplacés dans le mapping : %d") % report.files.size())
	lines.append_array(MapperPlotExport.warnings(report))
	return "\n".join(lines)

static func entry_name(entry: Dictionary, fallback: String) -> String:
	var name := str(entry.get("name", ""))
	return name if not name.is_empty() else str(entry.get(fallback, "?"))

# What can be ticked: the originals the plot removes, then those already kept.
static func choices(report: Dictionary, plot: Dictionary) -> Array:
	var result := []
	for entry in plot.keep: result.append({"kept": true, "item": entry})
	for entry in report.lowered:
		var item := {"model": str(entry.get("model", "")).to_lower(), "name": entry_name(entry, "model").left(128), "pos": MapperPlotExport.position(entry)}
		if not MapperPlot.valid_kept(item): continue
		if plot.keep.any(func(kept): return kept.model == item.model and MapperPlotExport.near(kept.pos, item.pos)): continue
		result.append({"kept": false, "item": item})
	return result

func report_dialog(id: String, report: Dictionary) -> AcceptDialog:
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Analyse de la parcelle"))
	var content := VBoxContainer.new()
	dialog.add_child(content)
	var text: Label = app.label(summary(report), content)
	text.name = "Summary"
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.custom_minimum_size.x = 640
	var options := choices(report, app.doc.get_plot(id))
	app.label(MapperI18n.text("Coche un objet pour le garder dans le jeu."), content, true)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(640, 240)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(scroll)
	var column := VBoxContainer.new()
	column.name = "Choices"
	scroll.add_child(column)
	var boxes := []
	for option in options.slice(0, LISTED):
		var box := CheckBox.new()
		box.text = "%s · X %.1f  Y %.1f  Z %.1f" % [option.item.name, option.item.pos[0], option.item.pos[1], option.item.pos[2]]
		box.button_pressed = option.kept
		column.add_child(box)
		boxes.append(box)
	if options.size() > LISTED: app.label(MapperI18n.text("%d autres objets ne sont pas affichés. Réduis la parcelle pour les choisir un par un.") % (options.size() - LISTED), column, true)
	dialog.get_ok_button().text = MapperI18n.text("Enregistrer les choix")
	dialog.add_cancel_button(MapperI18n.text("Fermer"))
	dialog.canceled.connect(dialog.queue_free)
	dialog.confirmed.connect(func():
		var plot: Dictionary = app.doc.get_plot(id).duplicate(true)
		if plot.is_empty(): return
		var keep := []
		for i in options.size():
			if (boxes[i].button_pressed if i < boxes.size() else options[i].kept): keep.append(options[i].item)
		if keep == plot.keep: return
		var others := 0
		for other in app.doc.plots: others += other.keep.size() if other.id != id else 0
		if keep.size() + others > MapperPlot.MAX_KEPT:
			app.status(MapperI18n.text("Trop d’objets gardés : réduis plutôt la parcelle."))
			return
		plot.keep = keep
		commit(plot)
		app.status(MapperI18n.text("%d objet(s) gardé(s) dans la parcelle") % keep.size())
	)
	dialog.popup_centered(Vector2i(690, 520))
	return dialog
