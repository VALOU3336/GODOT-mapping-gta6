extends Node

const Data = preload("res://scripts/sixng_data.gd")
const Studio = preload("res://scripts/preview_studio.gd")
const Assets = preload("res://scripts/asset_store.gd")
const Prepare = preload("res://scripts/sixng_prepare.gd")
const LIST_LIMIT := 750

var editor
var dialog: AcceptDialog
var root_3d: Node3D
var folder: LineEdit
var center_x: SpinBox
var center_y: SpinBox
var radius: SpinBox
var bbox_label: Label
var summary: Label
var result_count: Label
var details: TextEdit
var filter: LineEdit
var kind: OptionButton
var items: ItemList
var load_button: Button
var focus_button: Button
var copy_button: Button
var catalog_button: Button
var mesh_button: Button
var preview_button: Button
var reset_button: Button
var layer_toggles: Dictionary = {}
var layers: Dictionary = {}
var meshes: Dictionary = {}
var data: Dictionary = {}
var selected: Dictionary = {}
var worker: Thread
var job := ""
var pending_record: Dictionary = {}
var preview: AcceptDialog
var preview_title: Label
var preview_models: OptionButton
var preview_holder: Node3D
var preview_camera: Camera3D
var preview_vp: SubViewport
var runner := Prepare.new()
var automatic_plan: Dictionary = {}
var automatic_height := 4.0
var next_poll := 0
var zone_size: OptionButton
var collision_option: CheckBox
var navmesh_option: CheckBox
var prepare_button: Button
var last_button: Button
var cancel_button: Button
var game_button: Button
var progress_bar: ProgressBar
var result_panel: VBoxContainer

func _init(mapper) -> void:
	editor = mapper

func _ready() -> void:
	root_3d = Node3D.new()
	root_3d.name = "ReperesSixNG"
	editor.world_root.add_child(root_3d)
	for key in Data.LABELS:
		var layer := Node3D.new()
		root_3d.add_child(layer)
		layers[key] = layer
	set_process(false)

func open() -> void:
	if dialog == null:
		build_dialog()
		use_camera()
	editor.cam.stop()
	dialog.popup_centered(Vector2i(900, 325) if data.is_empty() else Vector2i(1050, 670))

func build_dialog() -> void:
	dialog = AcceptDialog.new()
	dialog.title = MapperI18n.text("SixNG · Préparer une zone")
	dialog.min_size = Vector2i(850, 300)
	dialog.get_ok_button().text = MapperI18n.text("Retour à la carte")
	editor.ui.add_child(dialog)
	var content := VBoxContainer.new()
	dialog.add_child(content)
	build_preparation(content)
	var advanced := VBoxContainer.new()
	var options_button: Button = editor.button(MapperI18n.text("Import manuel et coordonnées"), content, func(): advanced.visible = not advanced.visible)
	options_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	content.add_child(advanced)
	advanced.hide()

	var settings: HBoxContainer = editor.row(advanced)
	editor.button(MapperI18n.text("Changer le dossier du jeu…"), settings, choose_game)
	var source: HBoxContainer = editor.row(advanced)
	editor.label(MapperI18n.text("Dossier d’export"), source)
	folder = LineEdit.new()
	folder.placeholder_text = MapperI18n.text("Dossier contenant placements, paths, lights, collision ou navmesh")
	folder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	folder.text_submitted.connect(func(_path): load_region())
	source.add_child(folder)
	editor.button(MapperI18n.text("Parcourir…"), source, func(): choose_file(true))
	load_button = editor.button(MapperI18n.text("Charger le dossier"), source, load_region)

	var area: HBoxContainer = editor.row(advanced)
	editor.label("Centre jeu X / Y", area)
	center_x = editor.spin(area, 0, -100000, 100000, 0.1)
	center_y = editor.spin(area, 0, -100000, 100000, 0.1)
	editor.label(MapperI18n.text("Demi-largeur"), area)
	radius = editor.spin(area, 150, 25, 1500, 5)
	radius.suffix = " m"
	editor.button(MapperI18n.text("Centre de la vue"), area, use_camera)
	for spin_box in [center_x, center_y, radius]:
		spin_box.value_changed.connect(func(_value): update_bbox())
	var bbox: HBoxContainer = editor.row(advanced)
	bbox_label = editor.label("", bbox, true)
	bbox_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor.button(MapperI18n.text("Copier --bbox"), bbox, copy_bbox, MapperI18n.text("Filtre à coller dans une commande d’export SixNG"))

	summary = editor.label(MapperI18n.text("La première préparation peut prendre plusieurs minutes. Les visites suivantes réutilisent les données déjà lues."), content, true)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result_panel = VBoxContainer.new()
	result_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(result_panel)
	result_panel.hide()
	var layer_row: HBoxContainer = editor.row(result_panel)
	for key in Data.LABELS:
		var toggle := CheckBox.new()
		toggle.text = MapperI18n.text(Data.LABELS[key])
		toggle.add_theme_color_override("font_color", Data.COLORS[key])
		toggle.button_pressed = true
		toggle.disabled = true
		toggle.toggled.connect(func(visible): layers[key].visible = visible)
		layer_row.add_child(toggle)
		layer_toggles[key] = toggle

	var bar: HBoxContainer = editor.row(result_panel)
	kind = OptionButton.new()
	kind.add_item(MapperI18n.text("Tous les types"))
	kind.set_item_metadata(0, "")
	for key in Data.LABELS:
		kind.add_item(MapperI18n.text(Data.LABELS[key]))
		kind.set_item_metadata(kind.item_count - 1, key)
	kind.item_selected.connect(func(_index): refresh_items())
	bar.add_child(kind)
	filter = LineEdit.new()
	filter.placeholder_text = MapperI18n.text("Nom, identifiant, fichier de carte ou hash")
	filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filter.text_changed.connect(func(_text): refresh_items())
	bar.add_child(filter)
	result_count = editor.label("", bar, true)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	result_panel.add_child(split)
	items = ItemList.new()
	items.custom_minimum_size = Vector2(365, 240)
	items.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	items.item_selected.connect(select_item)
	items.item_activated.connect(func(index): select_item(index); focus_record())
	split.add_child(items)
	details = TextEdit.new()
	details.editable = false
	details.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	details.custom_minimum_size = Vector2(280, 240)
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(details)

	var actions: HBoxContainer = editor.row(result_panel)
	focus_button = editor.button(MapperI18n.text("Cadrer sur la carte"), actions, focus_record)
	copy_button = editor.button(MapperI18n.text("Copier XYZ"), actions, copy_position)
	catalog_button = editor.button(MapperI18n.text("Dans le catalogue"), actions, find_catalogue)
	mesh_button = editor.button(MapperI18n.text("Afficher la tuile 3D"), actions, show_mesh)
	var files: HBoxContainer = editor.row(content)
	preview_button = editor.button(MapperI18n.text("Aperçu GLB / LOD…"), files, func(): choose_file(false), MapperI18n.text("Ouvre un GLB SixNG dans un visualiseur séparé"))
	reset_button = editor.button(MapperI18n.text("Retirer les références"), files, clear_region)
	reset_button.disabled = true
	update_bbox()
	refresh_items()
	refresh_preparation_buttons()

func build_preparation(parent: VBoxContainer) -> void:
	editor.label(MapperI18n.text("Cadre le quartier sur la carte, puis clique sur Préparer cette zone."), parent)
	var controls: HBoxContainer = editor.row(parent)
	editor.label(MapperI18n.text("Taille de la zone"), controls)
	zone_size = OptionButton.new()
	for size in [150, 300, 600]:
		var index := zone_size.item_count
		zone_size.add_item("%d × %d m" % [size, size])
		zone_size.set_item_metadata(index, size)
	zone_size.select(1)
	controls.add_child(zone_size)
	prepare_button = editor.button(MapperI18n.text("Préparer cette zone"), controls, prepare_camera_zone, "", "", "Primary")
	last_button = editor.button(MapperI18n.text("Dernière zone"), controls, reopen_last_zone)
	cancel_button = editor.button(MapperI18n.text("Annuler"), controls, cancel_preparation)
	var options: HBoxContainer = editor.row(parent)
	collision_option = CheckBox.new()
	collision_option.text = "Collisions"
	collision_option.tooltip_text = MapperI18n.text("Ajoute les maillages physiques. Cette option peut prendre plus de temps et d’espace.")
	options.add_child(collision_option)
	navmesh_option = CheckBox.new()
	navmesh_option.text = MapperI18n.text("Surfaces navigables")
	options.add_child(navmesh_option)
	game_button = editor.button(MapperI18n.text("Choisir le dossier du jeu…"), options, choose_game)
	progress_bar = ProgressBar.new()
	progress_bar.show_percentage = false
	progress_bar.custom_minimum_size.y = 8.0
	parent.add_child(progress_bar)
	progress_bar.hide()

func refresh_preparation_buttons() -> void:
	var busy := runner.running or worker != null
	prepare_button.disabled = busy
	load_button.disabled = busy
	preview_button.disabled = busy
	zone_size.disabled = busy
	collision_option.disabled = busy
	navmesh_option.disabled = busy
	game_button.disabled = busy
	game_button.visible = not FileAccess.file_exists(MapperPaths.game().path_join("levels.rpf"))
	cancel_button.visible = runner.running
	cancel_button.disabled = false
	progress_bar.visible = runner.running
	last_button.visible = not Prepare.last_zone(MapperPaths.game(), MapperPaths.cache()).is_empty()
	last_button.disabled = busy
	reset_button.disabled = busy or data.is_empty()
	update_actions()

func prepare_camera_zone() -> void:
	var target: Vector3 = editor.cam.target
	var center := Vector2(roundf(target.x), roundf(-target.z))
	var size := float(zone_size.get_selected_metadata())
	var area := Rect2(center - Vector2.ONE * size * 0.5, Vector2.ONE * size)
	prepare_zone(area, target.y, collision_option.button_pressed, navmesh_option.button_pressed)

func reopen_last_zone() -> void:
	var saved := Prepare.last_zone(MapperPaths.game(), MapperPaths.cache())
	if saved.is_empty():
		return
	var size := float(saved.size)
	var center := Vector2(saved.center[0], saved.center[1])
	var height := clampf(float(saved.get("height", 4.0)), -500.0, 1000.0)
	var area := Rect2(center - Vector2.ONE * size * 0.5, Vector2.ONE * size)
	var point := Vector3(center.x, height, -center.y)
	editor.cam.jump(point + Vector3(0.35, 0.65, 0.65) * size, point)
	editor.world.refresh()
	for i in zone_size.item_count:
		if zone_size.get_item_metadata(i) == int(size):
			zone_size.select(i)
	collision_option.button_pressed = saved.get("collision", false) == true
	navmesh_option.button_pressed = saved.get("navmesh", false) == true
	prepare_zone(area, height, collision_option.button_pressed, navmesh_option.button_pressed)

func prepare_zone(area: Rect2, height: float, collision: bool, navmesh: bool) -> void:
	if runner.running or worker != null:
		return
	var plan := Prepare.make_plan(MapperPaths.game(), area, collision, navmesh, MapperPaths.cache())
	if plan.has("error"):
		summary.text = plan.error
		summary.tooltip_text = ""
		return
	automatic_plan = plan
	automatic_height = height
	next_poll = 0
	advance_preparation(runner.begin(plan, MapperPaths.root().path_join("tools/sixng/sixng.exe")))
	refresh_preparation_buttons()
	set_process(runner.running or worker != null)

func advance_preparation(event: Dictionary) -> void:
	if event.has("error"):
		automatic_plan = {}
		summary.text = event.error
		summary.tooltip_text = event.get("details", "")
		editor.status(summary.text)
		refresh_preparation_buttons()
	elif event.get("done", false):
		var task := Data.load_folder.bind(automatic_plan.zone, automatic_plan.area,
			PackedStringArray(editor.cat.by_name.keys()), automatic_plan.shared, automatic_plan.types)
		if start_job("automatic", task):
			summary.text = MapperI18n.text("Affichage de la zone en cours…")
			summary.tooltip_text = ""
		else:
			automatic_plan = {}
		refresh_preparation_buttons()
	elif not event.is_empty():
		progress_bar.max_value = event.total
		progress_bar.value = event.completed
		var text := MapperI18n.text("%s · étape %d sur %d · %d min %02d s") % [
			event.label, event.completed + 1, event.total, int(event.seconds) / 60, int(event.seconds) % 60]
		if summary.text != text:
			summary.text = text
			summary.tooltip_text = ""
			if editor.status_label != null:
				editor.status_label.text = "  " + text

func cancel_preparation() -> void:
	if runner.cancel():
		automatic_plan = {}
		summary.text = MapperI18n.text("Préparation arrêtée. Les étapes terminées seront réutilisées.")
		summary.tooltip_text = ""
		editor.status(summary.text)
	else:
		summary.text = MapperI18n.text("SixNG termine une opération. Réessaie dans un instant.")
	refresh_preparation_buttons()

func choose_game() -> void:
	if runner.running or worker != null:
		return
	var prompt := FileDialog.new()
	prompt.title = MapperI18n.text("Choisir le dossier GTA VI")
	prompt.access = FileDialog.ACCESS_FILESYSTEM
	prompt.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	var current := MapperPaths.game()
	if DirAccess.dir_exists_absolute(current):
		prompt.current_dir = current
	prompt.canceled.connect(prompt.queue_free)
	prompt.dir_selected.connect(func(path):
		prompt.queue_free()
		if not FileAccess.file_exists(path.path_join("levels.rpf")):
			summary.text = MapperI18n.text("Ce dossier ne contient pas levels.rpf. Choisis l’installation GTA VI.")
			return
		var config := ConfigFile.new()
		var result := config.load("user://settings.cfg")
		if result not in [OK, ERR_FILE_NOT_FOUND]:
			summary.text = MapperI18n.text("Impossible de lire les réglages actuels du mappeur.")
			return
		config.set_value("paths", "game", path)
		if config.save("user://settings.cfg") != OK:
			summary.text = MapperI18n.text("Impossible d’enregistrer le dossier du jeu.")
			return
		summary.text = MapperI18n.text("Dossier du jeu détecté. Tu peux préparer la zone.")
		summary.tooltip_text = ""
		refresh_preparation_buttons()
	)
	dialog.add_child(prompt)
	prompt.popup_centered_ratio(0.65)

func use_camera() -> void:
	var target: Vector3 = editor.cam.target
	center_x.value = snappedf(target.x, 0.1)
	center_y.value = snappedf(-target.z, 0.1)
	update_bbox()

func current_area() -> Rect2:
	var half := Vector2.ONE * radius.value
	return Rect2(Vector2(center_x.value, center_y.value) - half, half * 2.0)

func update_bbox() -> void:
	bbox_label.text = Data.bbox_arg(current_area())

func copy_bbox() -> void:
	DisplayServer.clipboard_set(Data.bbox_arg(current_area()))
	editor.status(MapperI18n.text("Filtre régional SixNG copié"))

func choose_file(directory: bool) -> void:
	if worker != null or runner.running:
		return
	var prompt := FileDialog.new()
	prompt.title = MapperI18n.text("Choisir la sortie de SixNG") if directory else MapperI18n.text("Ouvrir un modèle ou une scène GLB")
	prompt.access = FileDialog.ACCESS_FILESYSTEM
	prompt.file_mode = FileDialog.FILE_MODE_OPEN_DIR if directory else FileDialog.FILE_MODE_OPEN_FILE
	if DirAccess.dir_exists_absolute(folder.text.strip_edges()):
		prompt.current_dir = folder.text.strip_edges()
	prompt.canceled.connect(prompt.queue_free)
	if directory:
		prompt.dir_selected.connect(func(path): folder.text = path; prompt.queue_free(); load_region())
	else:
		prompt.add_filter("*.glb", MapperI18n.text("Modèles glTF binaires"))
		prompt.file_selected.connect(func(path): prompt.queue_free(); open_preview(path))
	dialog.add_child(prompt)
	prompt.popup_centered_ratio(0.65)

func load_region() -> void:
	if worker != null or runner.running:
		return
	var path := folder.text.strip_edges()
	if not path.is_absolute_path() or not DirAccess.dir_exists_absolute(path):
		summary.text = MapperI18n.text("Indiquez un dossier d’export SixNG existant.")
		return
	if start_job("region", Data.load_folder.bind(path, current_area(), PackedStringArray(editor.cat.by_name.keys()))):
		summary.text = MapperI18n.text("Lecture des exports SixNG en cours…")

func start_job(name: String, work: Callable) -> bool:
	worker = Thread.new()
	var error := worker.start(work)
	if error != OK:
		worker = null
		summary.text = MapperI18n.text("Impossible de démarrer la lecture · ") + error_string(error)
		return false
	job = name
	refresh_preparation_buttons()
	set_process(true)
	return true

func _process(delta: float) -> void:
	var now := Time.get_ticks_msec()
	if runner.running and now >= next_poll:
		next_poll = now + 200
		advance_preparation(runner.poll())
	if worker != null and not worker.is_alive():
		var result = worker.wait_to_finish()
		if not result is Dictionary:
			result = {"error": MapperI18n.text("La lecture SixNG a été interrompue.")}
		worker = null
		match job:
			"region": apply_region(result)
			"automatic":
				apply_region(result)
				if not result.get("sources", []).is_empty():
					Prepare.remember(automatic_plan, automatic_height)
				automatic_plan = {}
			"mesh": apply_mesh(result)
			"preview": apply_preview(result)
		refresh_preparation_buttons()
	var preview_visible := is_instance_valid(preview) and preview.visible
	if preview_visible:
		preview_holder.rotate_y(delta * 0.45)
	set_process(worker != null or runner.running or preview_visible)

func apply_region(result: Dictionary) -> void:
	if result.has("error"):
		summary.text = result.error
		return
	if result.sources.is_empty():
		summary.text = MapperI18n.text("Aucun export reconnu. Choisissez le dossier qui contient les sous-dossiers SixNG.")
		return
	var first_zone := data.is_empty()
	empty_layers()
	data = result
	result_panel.show()
	if first_zone and dialog.visible:
		dialog.popup_centered(Vector2i(1050, 670))
	for key in Data.LABELS:
		layer_toggles[key].disabled = key not in data.sources
		if key in ["collision", "navmesh"]:
			continue
		var lines: PackedVector3Array = data.roads if key == "paths" else PackedVector3Array()
		for record in data.records[key]:
			if key == "interiors" and not record.bounds.is_empty():
				add_box(lines, record.bounds)
			elif key != "paths":
				var p: Vector3 = Data.to_godot(record.position)
				var size := 0.9 if key == "lights" else 0.5
				lines.append_array(PackedVector3Array([p - Vector3.RIGHT * size, p + Vector3.RIGHT * size,
					p - Vector3.FORWARD * size, p + Vector3.FORWARD * size, p, p + Vector3.UP * size * 2]))
		add_lines(layers[key], lines, Data.COLORS[key])
	var area: Rect2 = data.area
	summary.text = MapperI18n.text("Zone de %d × %d m prête · %d calques disponibles") % [area.size.x, area.size.y, data.sources.size()]
	if not data.notices.is_empty():
		var notice: String = data.notices[0]
		summary.text += "\n" + notice + (" (+%d)" % (data.notices.size() - 1) if data.notices.size() > 1 else "")
		summary.tooltip_text = "\n".join(data.notices)
	else:
		summary.tooltip_text = ""
	editor.status(MapperI18n.text("Références SixNG chargées"))
	refresh_items()

func empty_layers() -> void:
	for layer in layers.values():
		for node in layer.get_children():
			layer.remove_child(node)
			node.queue_free()
	meshes.clear()

func clear_region() -> void:
	empty_layers()
	data.clear()
	result_panel.hide()
	if dialog.visible:
		dialog.popup_centered(Vector2i(900, 325))
	for toggle in layer_toggles.values():
		toggle.disabled = true
	summary.text = MapperI18n.text("Références retirées de la carte.")
	summary.tooltip_text = ""
	reset_button.disabled = true
	refresh_items()

static func add_box(lines: PackedVector3Array, box: Array) -> void:
	var box_a := Data.to_godot(box[0])
	var box_b := Data.to_godot(box[1])
	var a := box_a.min(box_b)
	var b := box_a.max(box_b)
	var corners := [Vector3(a.x, a.y, a.z), Vector3(b.x, a.y, a.z), Vector3(b.x, a.y, b.z), Vector3(a.x, a.y, b.z),
		Vector3(a.x, b.y, a.z), Vector3(b.x, b.y, a.z), Vector3(b.x, b.y, b.z), Vector3(a.x, b.y, b.z)]
	for i in 4:
		var next := (i + 1) % 4
		lines.append_array(PackedVector3Array([corners[i], corners[next], corners[i + 4],
			corners[next + 4], corners[i], corners[i + 4]]))

func add_lines(parent: Node3D, lines: PackedVector3Array, color: Color) -> void:
	if lines.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = lines
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = editor.line_material(color)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)

func refresh_items() -> void:
	items.clear()
	selected = {}
	details.text = ""
	var query := filter.text.strip_edges().to_lower()
	var key: String = kind.get_selected_metadata()
	var count := 0
	for layer in Data.LABELS:
		if not key.is_empty() and key != layer:
			continue
		for record in data.get("records", {}).get(layer, []):
			if not query.is_empty() and query not in record.search:
				continue
			count += 1
			if items.item_count == LIST_LIMIT:
				continue
			var index := items.add_item("%s · %s" % [MapperI18n.text(Data.LABELS[layer]), record.name])
			items.set_item_metadata(index, record)
			items.set_item_custom_fg_color(index, Data.COLORS[layer])
	result_count.text = MapperI18n.text("%d résultats") % count if count <= LIST_LIMIT else MapperI18n.text("%d / %d · affinez la recherche") % [LIST_LIMIT, count]
	update_actions()

func select_item(index: int) -> void:
	selected = items.get_item_metadata(index)
	var title := MapperI18n.text("%s · %s\nXYZ jeu · %s\n\n") % [MapperI18n.text(Data.LABELS[selected.kind]), selected.name, position_text(selected.position)]
	details.text = title + JSON.stringify(selected.details, "  ", false)
	update_actions()

func update_actions() -> void:
	var picked := not selected.is_empty()
	focus_button.disabled = not picked
	copy_button.disabled = not picked
	catalog_button.disabled = not picked or not editor.cat.by_name.has(selected_model())
	mesh_button.disabled = not picked or worker != null or runner.running or selected.get("file", "").is_empty()

static func position_text(p: Vector3) -> String:
	return "%.3f  %.3f  %.3f" % [p.x, p.y, p.z]

func copy_position() -> void:
	if not selected.is_empty():
		DisplayServer.clipboard_set(position_text(selected.position))
		editor.status(MapperI18n.text("Coordonnées de la référence SixNG copiées"))

func focus_record() -> void:
	if selected.is_empty():
		return
	var point := Data.to_godot(selected.position)
	var distance := 22.0
	if not selected.bounds.is_empty():
		distance = clampf(selected.bounds[0].distance_to(selected.bounds[1]) * 1.2, 22.0, 350.0)
	editor.cam.stop()
	editor.cam.jump(point + Vector3(1, 0.65, 1).normalized() * distance, point)
	editor.world.refresh()
	dialog.hide()
	editor.canvas.grab_focus()
	editor.status(MapperI18n.text("Référence SixNG cadrée · ") + selected.name)

func selected_model() -> String:
	var info: Dictionary = selected.get("details", {})
	var name := Data.text(info.get("name"))
	return name if editor.cat.by_name.has(name) else Data.text(info.get("catalogue_name"))

func find_catalogue() -> void:
	if catalog_button.disabled:
		return
	editor.select_catalogue_model(selected_model())
	dialog.hide()

func show_mesh() -> void:
	if mesh_button.disabled:
		return
	pending_record = selected
	if start_job("mesh", read_glb.bind(selected.file, false)):
		summary.text = MapperI18n.text("Lecture de la tuile GLB…")

static func read_glb(path: String, read_metadata: bool) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > Data.MAX_GLB or file.get_length() < 12:
		return {"error": MapperI18n.text("GLB illisible ou supérieur à 64 Mio · ") + path.get_file()}
	if file.get_32() != 0x46546c67:
		return {"error": MapperI18n.text("Fichier GLB invalide · ") + path.get_file()}
	file.close()
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(path, state)
	if error != OK:
		return {"error": MapperI18n.text("Échec de lecture GLB · ") + error_string(error)}
	var metadata = Data.read_json(path.get_base_dir().path_join("model.json"), 8 * 1024 * 1024) if read_metadata else null
	return {"document": document, "state": state, "file": path, "metadata": metadata}

func apply_mesh(result: Dictionary) -> void:
	if result.has("error"):
		summary.text = result.error
		return
	var scene: Node3D = result.document.generate_scene(result.state)
	if scene == null:
		summary.text = MapperI18n.text("La tuile GLB ne contient pas de scène exploitable.")
		return
	var key: String = pending_record.kind
	var wrapper := Node3D.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color(Data.COLORS[key], 0.55)
	copy_meshes(scene, wrapper, Transform3D.IDENTITY, material)
	scene.free()
	if wrapper.get_child_count() == 0:
		wrapper.free()
		summary.text = MapperI18n.text("La tuile GLB ne contient aucun maillage.")
		return
	if meshes.has(key):
		layers[key].remove_child(meshes[key])
		meshes[key].queue_free()
	layers[key].add_child(wrapper)
	meshes[key] = wrapper
	layer_toggles[key].button_pressed = true
	summary.text = MapperI18n.text("Tuile affichée · %s · %s") % [MapperI18n.text(Data.LABELS[key]), pending_record.name]
	editor.status(summary.text)

static func copy_meshes(node: Node, parent: Node3D, transform: Transform3D, material: Material) -> void:
	if node is Node3D:
		transform *= node.transform
	if node is MeshInstance3D and node.mesh != null:
		var copy := MeshInstance3D.new()
		copy.mesh = node.mesh
		copy.transform = transform
		copy.material_override = material
		copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(copy)
	for child in node.get_children():
		copy_meshes(child, parent, transform, material)

func open_preview(path: String) -> void:
	if is_instance_valid(preview):
		preview.queue_free()
	preview = AcceptDialog.new()
	preview.title = MapperI18n.text("SixNG · Aperçu GLB")
	preview.get_ok_button().text = MapperI18n.text("Fermer")
	preview.close_requested.connect(preview.queue_free)
	preview.confirmed.connect(preview.queue_free)
	dialog.add_child(preview)
	var content := VBoxContainer.new()
	preview.add_child(content)
	preview_models = OptionButton.new()
	content.add_child(preview_models)
	var selected_index := 0
	for file in preview_files(path):
		var index := preview_models.item_count
		preview_models.add_item(file.get_file())
		preview_models.set_item_metadata(index, file)
		if file == path:
			selected_index = index
	preview_models.select(selected_index)
	preview_models.item_selected.connect(func(i): load_preview(preview_models.get_item_metadata(i)))
	var view := SubViewportContainer.new()
	view.stretch = true
	view.custom_minimum_size = Vector2(600, 375)
	content.add_child(view)
	preview_vp = SubViewport.new()
	preview_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	view.add_child(preview_vp)
	preview_camera = Studio.setup(preview_vp)
	preview_holder = Node3D.new()
	preview_vp.add_child(preview_holder)
	preview_title = editor.label("", content, true)
	preview_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	preview.popup_centered()
	load_preview(path)

static func preview_files(path: String) -> Array[String]:
	var files: Array[String] = [path]
	var leaf := path.get_file().to_lower()
	if leaf != "model.glb" and not leaf.begins_with("model_lod") and leaf != "model_parts.glb":
		return files
	var dir := path.get_base_dir()
	var all := DirAccess.get_files_at(dir)
	all.sort()
	files.clear()
	for name in all:
		var lower := name.to_lower()
		if lower in ["model.glb", "model_parts.glb"] or (lower.begins_with("model_lod") and lower.ends_with(".glb")):
			files.append(dir.path_join(name))
	return files if path in files else [path]

func load_preview(path: String) -> void:
	if worker != null:
		return
	preview_models.disabled = true
	preview_title.text = MapperI18n.text("Lecture du modèle…")
	if not start_job("preview", read_glb.bind(path, true)):
		preview_title.text = summary.text
		preview_models.disabled = preview_models.item_count < 2

func apply_preview(result: Dictionary) -> void:
	if not is_instance_valid(preview) or preview.is_queued_for_deletion():
		return
	preview_models.disabled = preview_models.item_count < 2
	for child in preview_holder.get_children():
		preview_holder.remove_child(child)
		child.queue_free()
	if result.has("error"):
		preview_title.text = result.error
		return
	var scene: Node3D = result.document.generate_scene(result.state)
	if scene == null:
		preview_title.text = MapperI18n.text("Aucune scène GLB exploitable.")
		return
	var box := Assets.measure(scene)
	if not box.has_surface() or not box.is_finite():
		scene.free()
		preview_title.text = MapperI18n.text("Aucune géométrie visible dans cette scène.")
		return
	preview_holder.rotation.y = 0.0
	preview_holder.add_child(scene)
	Studio.frame_model(preview_camera, scene, box)
	var description := "%s · %.2f × %.2f × %.2f m" % [result.file.get_file(), box.size.x, box.size.z, box.size.y]
	var metadata = result.metadata
	if metadata is Dictionary:
		for key in ["name", "type", "surface_hint"]:
			var value := Data.text(metadata.get(key))
			if not value.is_empty():
				description += " · " + value
	preview_title.text = description

func stop_for_exit() -> void:
	set_process(false)
	runner.cancel()
	if worker != null:
		worker.wait_to_finish()
		worker = null

func _exit_tree() -> void:
	stop_for_exit()
