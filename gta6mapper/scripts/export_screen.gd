class_name MapperExportScreen
extends RefCounted

# Last step: what leaves the project, then the two destinations.
var app
var root: ColorRect
var lines: VBoxContainer
var warning: Label
var buttons: Array[Button] = []

func _init(editor, parent: Control) -> void:
	app = editor
	root = ColorRect.new()
	root.color = Color(MapperTheme.BASE, 0.78)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(root)
	root.hide()
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var sheet: PanelContainer = app.shell.frame(center, "Sheet")
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 860
	column.add_theme_constant_override("separation", 22)
	sheet.add_child(column)
	var top: HBoxContainer = app.row(column)
	var title: Label = app.label(text("Exporter ta carte"), top)
	title.theme_type_variation = "Headline"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.shell.icon_button("close", top, close, text("Retour à la carte") + " · " + text("Échap"))
	var body: HBoxContainer = app.row(column)
	body.add_theme_constant_override("separation", 36)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 330
	left.add_theme_constant_override("separation", 10)
	body.add_child(left)
	app.shell.section(left, text("Dans l’export"))
	lines = VBoxContainer.new()
	lines.add_theme_constant_override("separation", 9)
	left.add_child(lines)
	warning = app.shell.wrapped(left, "", "Small")
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 14)
	body.add_child(right)
	choice(right, "Jouer sur ce PC", "Installe la carte pour ton jeu. Relance ensuite le jeu avec le mapping ; F7 l’active ou la désactive.", "Installer", "play", func(): app.export_game(), "Primary")
	choice(right, "Partager un dossier", "Crée un paquet complet à donner à d’autres joueurs ou à poser sur ton serveur VI MP.", "Choisir le dossier…", "folder", func(): app.choose_export_folder(), "")

func text(value: String) -> String:
	return MapperI18n.text(value)

func choice(parent: Node, title: String, detail: String, caption: String, icon: String, callback: Callable, variation: String) -> void:
	var card: PanelContainer = app.shell.frame(parent, "Choice")
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	card.add_child(column)
	app.label(text(title), column).theme_type_variation = "Title"
	app.shell.wrapped(column, text(detail))
	var b: Button = app.button(text(caption), column, func(): close(); callback.call(), "", icon, variation)
	b.custom_minimum_size.y = 40
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	buttons.append(b)

func visible() -> bool:
	return root.visible

func open() -> void:
	app.cam.stop()
	app.placing = false
	app.ghost.hide()
	refresh()
	app.modal_open = true
	root.show()
	for key in app.shell.space_buttons: app.shell.space_buttons[key].set_pressed_no_signal(key == "export")

func close() -> void:
	if not root.visible: return
	root.hide()
	app.modal_open = false
	app.shell.sync()

func count(caption: String, icon: String, value: int) -> void:
	if value == 0: return
	var line: HBoxContainer = app.row(lines)
	line.add_theme_constant_override("separation", 12)
	var mark := TextureRect.new()
	mark.texture = MapperIcons.make(icon, 20, MapperTheme.MUTED)
	mark.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	line.add_child(mark)
	var name: Label = app.label(text(caption), line)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.label(str(value), line).theme_type_variation = "Title"

func refresh() -> void:
	for child in lines.get_children():
		lines.remove_child(child)
		child.queue_free()
	var stock := 0
	var custom := 0
	var kept := 0
	for item in app.doc.objects:
		if item.has("block_size") or item.type == "ped" or not item.enabled: kept += 1
		elif item.get("custom", false): custom += 1
		else: stock += 1
	count("Objets du jeu", "cube", stock)
	count("Mes props", "crate", custom)
	count("Changements dans la ville", "building", app.doc.world_edits.size())
	count("Parcelles vidées", "plot", app.doc.enabled_plots().size())
	count("Terrain, en carrés de 4 m", "hill", app.doc.terrain.tiles.size())
	var empty := lines.get_child_count() == 0
	if empty: app.shell.wrapped(lines, text("Ton projet est vide. Un export vers le jeu retire la carte installée."))
	var notes := PackedStringArray()
	if kept > 0: notes.append(text("%d élément(s) restent dans le projet : blocs intérieurs, personnages ou objets exclus de l’export.") % kept)
	if not app.doc.terrain.tiles.is_empty():
		notes.append(text("Le terrain est expérimental. Il demande VODKA 0.9.1 et n’est pas vérifié sur VI MP."))
		if not app.doc.enabled_plots().is_empty() or app.doc.world_edits.values().any(func(edit): return not edit.get("cuts", []).is_empty()):
			notes.append(text("Un mur ouvert ou une parcelle vidée ne se lance pas avec le terrain en mode Histoire. Sépare-les en deux projets."))
	warning.visible = not notes.is_empty()
	warning.text = "\n\n".join(notes)
	buttons[1].disabled = empty
