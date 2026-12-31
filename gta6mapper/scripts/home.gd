class_name MapperHome
extends RefCounted

# First screen: the user's projects, then the two things a new installation still needs.
const MAX_CARDS := 24
const MAX_BYTES := 4 * 1024 * 1024
const PICTURE := Vector2i(576, 324)
var app
var root: PanelContainer
var grid: HFlowContainer
var empty: VBoxContainer
var resume: Button
var setup: VBoxContainer
var game_step := {}
var map_step := {}

# Projects saved before previews existed are drawn as a plan of their objects.
class Plan extends Control:
	var points := PackedVector2Array()
	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), MapperTheme.FIELD)
		if points.is_empty(): return
		var box := Rect2(points[0], Vector2.ZERO)
		for p in points: box = box.expand(p)
		box = box.grow(maxf(maxf(box.size.x, box.size.y) * 0.12, 4.0))
		var ratio := minf(size.x / box.size.x, size.y / box.size.y)
		for p in points: draw_circle((p - box.get_center()) * ratio + size * 0.5, 2.4, Color(MapperTheme.ACCENT, 0.75))

func _init(editor, parent: Control) -> void:
	app = editor
	root = PanelContainer.new()
	root.theme_type_variation = "Screen"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(root)
	root.hide()
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 0)
	root.add_child(columns)
	build_side(columns)
	build_projects(columns)

func text(value: String) -> String:
	return MapperI18n.text(value)

func padded(parent: Node, side: int, top: int) -> VBoxContainer:
	var margin := MarginContainer.new()
	for key in ["left", "right"]: margin.add_theme_constant_override("margin_" + key, side)
	for key in ["top", "bottom"]: margin.add_theme_constant_override("margin_" + key, top)
	parent.add_child(margin)
	var column := VBoxContainer.new()
	margin.add_child(column)
	return column

func build_side(parent: Node) -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 372
	parent.add_child(panel)
	var column := padded(panel, 32, 36)
	column.add_theme_constant_override("separation", 10)
	var brand: HBoxContainer = app.row(column)
	brand.add_theme_constant_override("separation", 12)
	var logo := TextureRect.new()
	logo.texture = MapperIcons.logo(MapperTheme.ACCENT, MapperTheme.ACCENT_INK, 44)
	logo.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	brand.add_child(logo)
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", -2)
	brand.add_child(names)
	app.label("GTA6 Mapper", names).theme_type_variation = "Headline"
	app.label("Version " + str(ProjectSettings.get_setting("application/config/version")), names).theme_type_variation = "Small"
	gap(column, 18)
	action(column, "Nouveau projet", "add", func(): app.confirm_discard(start_empty), "Primary")
	action(column, "Ouvrir un fichier…", "folder", func(): app.file_dialog(false))
	action(column, "Essayer avec un exemple", "star", func(): app.confirm_discard(start_example))
	if MapperPortable.enabled(): action(column, "Ouvrir les fichiers du Mapper", "folder", func(): OS.shell_open(MapperPaths.root()))
	resume = action(column, "Revenir à la carte", "map", close)
	var space := Control.new()
	space.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(space)
	setup = VBoxContainer.new()
	setup.add_theme_constant_override("separation", 14)
	column.add_child(setup)
	app.shell.section(setup, text("Avant de commencer"))
	game_step = step(setup, "Dossier du jeu", "Le jeu reste en lecture seule.", "Choisir…", app.choose_game_folder)
	map_step = step(setup, "Carte de Vice City", "À faire une fois. Compte une dizaine de minutes.", "Préparer", app.prepare_world)
	gap(column, 12)
	var tools: HBoxContainer = app.row(column)
	app.button(text("Paramètres"), tools, app.settings_dialog, "", "settings", "Ghost")
	app.button(text("Aide"), tools, app.help_dialog, "", "help", "Ghost")
	app.button("FR / EN", tools, app.language_dialog, text("Langue / Language"), "globe", "Ghost")

func gap(parent: Node, height: int) -> void:
	var space := Control.new()
	space.custom_minimum_size.y = height
	parent.add_child(space)

func action(parent: Node, caption: String, icon: String, callback: Callable, variation := "") -> Button:
	var b: Button = app.button(text(caption), parent, callback, "", icon, variation)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size.y = 44
	return b

func step(parent: Node, title: String, detail: String, caption: String, callback: Callable) -> Dictionary:
	var line: HBoxContainer = app.row(parent)
	line.add_theme_constant_override("separation", 10)
	var mark := TextureRect.new()
	mark.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	line.add_child(mark)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 1)
	line.add_child(words)
	app.label(text(title), words)
	var note: Label = app.shell.wrapped(words, text(detail), "Small")
	var b: Button = app.button(text(caption), line, callback)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return {"mark": mark, "note": note, "button": b, "detail": text(detail)}

func update_step(item: Dictionary, done: bool, available: bool, note := "") -> void:
	item.mark.texture = MapperIcons.make("check", 20, MapperTheme.GOOD) if done else MapperIcons.make("minus", 20, MapperTheme.FAINT)
	item.button.visible = not done
	item.button.disabled = not available
	item.note.text = note if not note.is_empty() else item.detail

func sync() -> void:
	var game := MapperPaths.game()
	var has_game: bool = not game.is_empty() and FileAccess.file_exists(game.path_join("levels.rpf"))
	var ready: bool = app.world != null and app.world.ready_manifest
	setup.visible = not (has_game and ready)
	update_step(game_step, has_game, true)
	var busy: bool = app.map_process >= 0
	update_step(map_step, ready, has_game and not busy, text("Préparation en cours… Tu peux déjà créer ton projet.") if busy else "")

func build_projects(parent: Node) -> void:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)
	var column := padded(scroll, 44, 40)
	column.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 22)
	app.label(text("Tes projets"), column).theme_type_variation = "Headline"
	empty = VBoxContainer.new()
	empty.add_theme_constant_override("separation", 22)
	column.add_child(empty)
	app.shell.wrapped(empty, text("Tes projets enregistrés apparaîtront ici, avec une image de la carte."))
	for entry in [["crane", "Construire", "Ouvre une famille en bas de l’écran et fais glisser un modèle dans la ville."],
			["building", "Modifier la ville", "Clique un élément du jeu pour le déplacer, le remplacer ou le retirer."],
			["export", "Exporter", "Joue à ta carte sur ce PC ou partage-la dans un dossier."]]:
		var line: HBoxContainer = app.row(empty)
		line.add_theme_constant_override("separation", 18)
		var mark := TextureRect.new()
		mark.texture = MapperIcons.make(entry[0], 34, MapperTheme.ACCENT)
		mark.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		line.add_child(mark)
		var words := VBoxContainer.new()
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_theme_constant_override("separation", 2)
		line.add_child(words)
		app.label(text(entry[1]), words).theme_type_variation = "Title"
		app.shell.wrapped(words, text(entry[2]))
	grid = HFlowContainer.new()
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 20)
	grid.add_theme_constant_override("v_separation", 20)
	column.add_child(grid)

func visible() -> bool:
	return root.visible

func open() -> void:
	app.modal_open = true
	root.show()
	app.view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	resume.visible = app.doc.dirty or not app.doc.path.is_empty() or not app.doc.objects.is_empty()
	sync()
	fill()

func close() -> void:
	app.modal_open = false
	root.hide()
	app.view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	app.canvas.grab_focus()

func start_empty() -> void:
	app.new_project()
	close()
	app.shell.go("build")
	app.shell.show_drawer(true)

func start_example() -> void:
	app.new_project()
	close()
	app.shell.go("build")
	app.load_example()

func open_project(path: String) -> void:
	app.confirm_discard(func():
		if app.open_file(path): close()
		else: app.show_export_result(text("Projet impossible à ouvrir"), app.status_label.text))

# --- project cards

static func picture_path(project: String) -> String:
	return MapperPaths.cache() + "/projets/" + project.replace("\\", "/").to_lower().md5_text() + ".jpg"

func remember(project: String) -> void:
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	if "--test-mode" in OS.get_cmdline_user_args(): return
	var recent: Array = cfg.get_value("interface", "recent", [])
	recent.erase(project)
	recent.push_front(project)
	app.save_setting("interface", "recent", recent.slice(0, MAX_CARDS))

func capture(project: String) -> void:
	if DisplayServer.get_name() == "headless": return
	var picture: Image = app.view.get_texture().get_image()
	if picture == null or picture.is_empty(): return
	var ratio := float(PICTURE.x) / PICTURE.y
	var part := Vector2i(mini(picture.get_width(), int(picture.get_height() * ratio)), mini(picture.get_height(), int(picture.get_width() / ratio)))
	picture = picture.get_region(Rect2i((picture.get_size() - part) / 2, part))
	picture.resize(PICTURE.x, PICTURE.y, Image.INTERPOLATE_LANCZOS)
	picture.convert(Image.FORMAT_RGB8)
	var file := picture_path(project)
	DirAccess.make_dir_recursive_absolute(file.get_base_dir())
	picture.save_jpg(file, 0.86)

func projects() -> Array:
	var found := {}
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	for path in cfg.get_value("interface", "recent", []):
		if FileAccess.file_exists(str(path)): found[str(path).simplify_path()] = true
	var folder := MapperPaths.root() + "/projects"
	if DirAccess.dir_exists_absolute(folder):
		for file in DirAccess.get_files_at(folder):
			if file.ends_with(".json"): found[folder.path_join(file).simplify_path()] = true
	var result := []
	for path in found: result.append({"path": path, "time": FileAccess.get_modified_time(path)})
	result.sort_custom(func(a, b): return a.time > b.time)
	return result.slice(0, MAX_CARDS)

func fill() -> void:
	for child in grid.get_children():
		grid.remove_child(child)
		child.queue_free()
	var auto := MapperPaths.cache() + "/autosave.json"
	if FileAccess.file_exists(auto): add_card(auto, FileAccess.get_modified_time(auto), text("Travail non enregistré"))
	for project in projects(): add_card(project.path, project.time, project.path.get_file().get_basename())
	empty.visible = grid.get_child_count() == 0

static func when(time: int) -> String:
	var bias := int(Time.get_time_zone_from_system().bias) * 60
	var date := Time.get_datetime_dict_from_unix_time(time + bias)
	var days := int((Time.get_unix_time_from_system() + bias) / 86400) - int((time + bias) / 86400)
	if days == 0: return MapperI18n.text("Aujourd’hui à %02d:%02d") % [date.hour, date.minute]
	if days == 1: return MapperI18n.text("Hier à %02d:%02d") % [date.hour, date.minute]
	return "%04d-%02d-%02d" % [date.year, date.month, date.day] if MapperI18n.locale == "en" else "%02d/%02d/%04d" % [date.day, date.month, date.year]

func add_card(path: String, time: int, title: String) -> void:
	var summary := read(path)
	if summary.is_empty(): return
	var b: Button = app.button("", grid, open_project.bind(path), path, "", "ProjectCard")
	b.custom_minimum_size = Vector2(300, 236)
	b.focus_mode = Control.FOCUS_ALL
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
	column.add_theme_constant_override("separation", 3)
	b.add_child(column)
	var picture: Control
	var shot := Image.load_from_file(picture_path(path)) if FileAccess.file_exists(picture_path(path)) else null
	if shot != null and not shot.is_empty():
		picture = TextureRect.new()
		picture.texture = ImageTexture.create_from_image(shot)
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	else:
		picture = Plan.new()
		picture.points = summary.points
	picture.clip_contents = true
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(picture)
	var name: Label = app.label(title, column)
	name.theme_type_variation = "Title"
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var parts := PackedStringArray([when(time)])
	if summary.objects > 0 or summary.changes + summary.relief == 0: parts.append("%d %s" % [summary.objects, text("objet") if summary.objects == 1 else text("objets")])
	if summary.changes > 0: parts.append("%d %s" % [summary.changes, text("changement") if summary.changes == 1 else text("changements")])
	if summary.relief > 0: parts.append(text("terrain"))
	app.label(" · ".join(parts), column).theme_type_variation = "Small"

# Empty when the file is not a Mapper project.
static func read(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return {}
	if file.get_length() > MAX_BYTES: return {"objects": 0, "changes": 0, "relief": 0, "points": PackedVector2Array()}
	var data = JSON.parse_string(file.get_as_text())
	if not data is Dictionary or not data.get("objects") is Array: return {}
	var points := PackedVector2Array()
	for item in data.objects:
		if item is Dictionary and item.get("pos") is Array and item.pos.size() == 3: points.append(Vector2(float(item.pos[0]), -float(item.pos[1])))
	var edits = data.get("world_edits")
	if edits is Dictionary:
		for edit in edits.values():
			if edit is Dictionary and edit.get("origin") is Array and edit.origin.size() == 12: points.append(Vector2(float(edit.origin[9]), float(edit.origin[11])))
	if data.get("plots") is Array:
		for plot in data.plots:
			if plot is Dictionary and plot.get("center") is Array and plot.center.size() == 2: points.append(Vector2(float(plot.center[0]), -float(plot.center[1])))
	var relief := 0
	if data.get("terrain") is Dictionary and data.terrain.get("tiles") is Dictionary:
		relief = data.terrain.tiles.size()
		for tile in data.terrain.tiles:
			var at: PackedStringArray = str(tile).split(",")
			if at.size() == 2: points.append(Vector2(float(at[0]), -float(at[1])))
	var changes := 0
	for key in ["world_edits", "plots"]:
		if data.get(key) is Array or data.get(key) is Dictionary: changes += data[key].size()
	return {"objects": data.objects.size(), "changes": changes, "relief": relief, "points": points}
