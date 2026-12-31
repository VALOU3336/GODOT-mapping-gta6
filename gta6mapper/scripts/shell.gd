class_name MapperShell
extends RefCounted

# The map fills the window. Everything else floats over it and appears when it is useful.
const Studio = preload("res://scripts/preview_studio.gd")
const FILTERS := ["Tous", "Prêts", "Favoris", "Vérifiés"]
const TOAST_SECONDS := 4.5
var app
var area: Control
var hud: Control
var home: MapperHome
var export_screen: MapperExportScreen
var palette: MapperPalette
var space := ""
var space_buttons := {}
var project_menu: MenuButton
var search_button: Button
var undo_button: Button
var redo_button: Button
var measure_button: Button
var view_rail: PanelContainer
var popovers := {}
var scene_toggle: Button
var scene_card: PanelContainer
var scene_empty: Label
var card: PanelContainer
var single_box: VBoxContainer
var several_box: VBoxContainer
var property_subtitle: Label
var bubble: PanelContainer
var settings_button: Button
var settings_open := false
var dock: PanelContainer
var build_bar: HBoxContainer
var city_bar: HBoxContainer
var terrain_bar: HBoxContainer
var brush: PanelContainer
var family_buttons: Array[Button] = []
var pick_button: Button
var facade_button: Button
var plot_button: Button
var changes_button: Button
var compare_button: Button
var drawer: PanelContainer
var drawer_open := false
var drawer_title: Label
var pick_label := ""
var pick_action := Callable()
var family := 0
var filter_buttons: Array[Button] = []
var preview_card: Control
var favourite_button: Button
var page_label: Label
var prepare_bar: ProgressBar
var activity: PanelContainer
var corner: PanelContainer
var coordinates: Button
var hint_card: PanelContainer
var hint_row: HBoxContainer
var hint_state := ""
var toast: PanelContainer
var toast_label: Label
var toast_left := 0.0

func _init(editor) -> void:
	app = editor

# --- small builders

func text(value: String) -> String:
	return MapperI18n.text(value)

func styled(control: Control, variation: String) -> Control:
	control.theme_type_variation = variation
	return control

func icon_button(icon: String, parent: Node, action: Callable, tip: String, variation := "Ghost") -> Button:
	var b: Button = app.button("", parent, action, tip, icon, variation)
	b.custom_minimum_size = Vector2(34, 32)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return b

func spacer(parent: Node) -> Control:
	var space := Control.new()
	space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(space)
	return space

func frame(parent: Node, variation: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = variation
	parent.add_child(p)
	return p

func section(parent: Node, caption: String) -> Label:
	var title: Label = app.label(caption, parent)
	styled(title, "Section")
	return title

func wrapped(parent: Node, caption: String, variation := "Muted") -> Label:
	# Wrapping comes before the text, otherwise a dialog first grows to the length of the sentence.
	var l: Label = app.label("", parent)
	styled(l, variation)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.text = caption
	return l

func search_field(parent: Node, placeholder: String) -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.clear_button_enabled = true
	field.right_icon = MapperIcons.make("search", 16, MapperTheme.FAINT)
	field.custom_minimum_size.y = 32
	parent.add_child(field)
	return field

# --- window

func build() -> void:
	var layer := CanvasLayer.new()
	app.add_child(layer)
	app.ui = Control.new()
	app.ui.theme = MapperTheme.build()
	app.ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(app.ui)
	area = Control.new()
	area.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	area.clip_contents = true
	app.ui.add_child(area)
	build_view()
	hud = Control.new()
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	area.add_child(hud)
	build_top()
	build_rail()
	build_scene_card()
	build_card()
	build_bubble()
	build_dock()
	build_brush()
	build_drawer()
	build_activity()
	build_hints()
	build_toast()
	export_screen = MapperExportScreen.new(app, area)
	home = MapperHome.new(app, area)
	palette = MapperPalette.new(app, area)
	app.search_timer = Timer.new()
	app.search_timer.one_shot = true
	app.search_timer.wait_time = 0.18
	app.search_timer.timeout.connect(app.refresh_catalogue)
	app.add_child(app.search_timer)
	area.resized.connect(arrange)
	arrange.call_deferred()
	go("build")

func build_preparation(foot: Node) -> void:
	app.catalogue_prepare = app.button(text("Préparer"), foot, app.toggle_catalogue_preparation,
		text("Prépare les modèles 3D et leurs miniatures dans la liste. La préparation peut être interrompue et reprise."), "download", "Ghost")
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	column.add_theme_constant_override("separation", 3)
	foot.add_child(column)
	app.catalogue_preparation = app.label("", column)
	styled(app.catalogue_preparation, "Small")
	app.catalogue_preparation.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	app.catalogue_preparation.mouse_filter = Control.MOUSE_FILTER_STOP
	prepare_bar = ProgressBar.new()
	prepare_bar.show_percentage = false
	prepare_bar.custom_minimum_size.y = 4
	prepare_bar.hide()
	column.add_child(prepare_bar)
	app.assets.catalogue_progress.connect(app.update_catalogue_preparation)

func build_preview(body: Node) -> void:
	preview_card = VBoxContainer.new()
	preview_card.custom_minimum_size.x = 226
	body.add_child(preview_card)
	var picture := Control.new()
	picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picture.custom_minimum_size.y = 100
	picture.clip_contents = true
	preview_card.add_child(picture)
	var holder := SubViewportContainer.new()
	holder.stretch = true
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	picture.add_child(holder)
	app.preview_view = SubViewport.new()
	app.preview_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	holder.add_child(app.preview_view)
	app.preview_cam = Studio.setup(app.preview_view)
	app.preview_holder = Node3D.new()
	app.preview_view.add_child(app.preview_holder)
	favourite_button = icon_button("star", picture, app.favourite_selected, text("Ajouter aux favoris ou retirer"))
	favourite_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	app.preview_title = app.label("", preview_card)
	styled(app.preview_title, "Section")
	app.preview_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	app.preview_title.mouse_filter = Control.MOUSE_FILTER_STOP
	app.preview_info = app.label("", preview_card)
	styled(app.preview_info, "Small")
	app.preview_info.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	app.place_button = app.button(text("Placer sur la carte"), preview_card, app.start_place, text("Double-clic sur une vignette, ou fais-la glisser sur la carte"), "", "Primary")
	app.place_button.disabled = true
	preview_card.hide()

# --- quiet information in the lower corners

func build_view() -> void:
	app.canvas = SubViewportContainer.new()
	app.canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.canvas.stretch = true
	app.canvas.focus_mode = Control.FOCUS_ALL
	area.add_child(app.canvas)
	app.view = SubViewport.new()
	app.view.own_world_3d = true
	app.view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	app.canvas.add_child(app.view)
	app.canvas.gui_input.connect(app.canvas_input)
	app.canvas.set_drag_forwarding(Callable(), app.can_drop_model, app.drop_model)
	app.gizmo = MapperGizmo.new()
	area.add_child(app.gizmo)

# --- top: project, workspaces, search

func build_hints() -> void:
	hint_card = frame(area, "Hint")
	hint_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_row = app.row(hint_card)
	hint_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fix(hint_card, Control.PRESET_CENTER_BOTTOM, 0, 94)

func build_toast() -> void:
	toast = frame(area, "Floating")
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line: HBoxContainer = app.row(toast)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mark := TextureRect.new()
	mark.texture = MapperIcons.make("info", 18, MapperTheme.MUTED)
	mark.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	line.add_child(mark)
	toast_label = app.label("", line)
	toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	fix(toast, Control.PRESET_CENTER_TOP, 0, 72)
	toast.hide()

# --- state

func show_toast(message: String) -> void:
	if toast == null or message.is_empty(): return
	var wanted := toast_label.get_theme_font("font").get_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 6.0
	toast_label.custom_minimum_size.x = minf(wanted, minf(maxf(200.0, area.size.x - 340.0), 560.0))
	toast_label.text = message
	settle(toast)
	toast.modulate.a = 1.0
	toast.show()
	toast_left = TOAST_SECONDS + message.length() * 0.02

# Keys of the shell itself. Returns true when the editor must not see the event.

# --- scene and properties

func build_scene(right: VBoxContainer) -> void:
	app.scene_filter = search_field(right, text("Filtrer la scène…"))
	app.scene_filter.text_changed.connect(func(_s): app.refresh_scene_list())
	scene_empty = wrapped(right, text("Rien n’est encore placé. Ouvre une famille en bas de l’écran et fais glisser un modèle sur la carte."))
	app.scene_list = Tree.new()
	app.scene_list.hide_root = true
	app.scene_list.select_mode = Tree.SELECT_MULTI
	app.scene_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	app.scene_list.add_theme_font_size_override("font_size", 13)
	app.scene_list.multi_selected.connect(app.scene_selected)
	app.scene_list.item_activated.connect(app.focus_selection)
	app.scene_list.button_clicked.connect(app.scene_button)
	right.add_child(app.scene_list)

# --- settings of what is selected

func build_inspector(right: VBoxContainer) -> void:
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	app.inspector = VBoxContainer.new()
	app.inspector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.inspector.add_theme_constant_override("separation", 10)
	scroll.add_child(app.inspector)
	var top: HBoxContainer = app.row(app.inspector)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.add_theme_constant_override("separation", 0)
	top.add_child(names)
	app.property_title = app.label("", names)
	styled(app.property_title, "Title")
	app.property_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	app.property_title.mouse_filter = Control.MOUSE_FILTER_STOP
	property_subtitle = app.label("", names)
	styled(property_subtitle, "Small")
	icon_button("close", top, show_settings.bind(false), text("Fermer"))
	single_box = VBoxContainer.new()
	single_box.add_theme_constant_override("separation", 10)
	app.inspector.add_child(single_box)
	section(single_box, text("Position"))
	var pose := GridContainer.new()
	pose.columns = 2
	single_box.add_child(pose)
	for i in 4:
		var field: SpinBox = app.spin(pose, 0, -100000, 100000, 0.01)
		field.prefix = ["X", "Y", "Z", "↻"][i]
		field.tooltip_text = ["X", "Y", text("Z · hauteur"), text("Cap · degrés")][i]
		if i == 3: field.suffix = "°"
		field.get_line_edit().add_theme_color_override("font_color", MapperTheme.AXES[i].lerp(Color.WHITE, 0.45))
		field.value_changed.connect(app.property_changed.bind(i))
		app.fields.append(field)
	app.build_size_controls()
	several_box = VBoxContainer.new()
	app.inspector.add_child(several_box)
	section(several_box, text("Aligner sur le premier objet"))
	var axes: HBoxContainer = app.row(several_box)
	for i in 3:
		var b: Button = app.button(["X", "Y", "Z"][i], axes, app.align_selection.bind(i))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.button(text("Créer une rangée…"), app.inspector, app.array_dialog, text("Répète la sélection à intervalles réguliers"), "row").alignment = HORIZONTAL_ALIGNMENT_LEFT
	section(app.inspector, text("Options"))
	var options := GridContainer.new()
	options.columns = 2
	app.inspector.add_child(options)
	styled(app.label(text("Calque"), options), "Muted")
	app.layer_edit = LineEdit.new()
	app.layer_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.layer_edit.text_submitted.connect(app.set_layer)
	options.add_child(app.layer_edit)
	styled(app.label("Type", options), "Muted")
	app.type_opt = OptionButton.new()
	app.type_opt.fit_to_longest_item = false
	app.type_opt.clip_text = true
	app.type_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for t in [text("Objet"), text("Véhicule"), text("Personnage · export indisponible")]: app.type_opt.add_item(t)
	app.type_opt.item_selected.connect(app.change_type)
	options.add_child(app.type_opt)
	var switches := VBoxContainer.new()
	switches.add_theme_constant_override("separation", 0)
	app.inspector.add_child(switches)
	app.export_check = switch(switches, text("Inclure dans l’export jeu"), "enabled")
	app.lock_check = switch(switches, text("Verrouillé dans l’éditeur"), "locked")
	app.hide_check = switch(switches, text("Masqué dans l’éditeur"), "hidden")

func switch(parent: Node, caption: String, key: String) -> CheckButton:
	var s := CheckButton.new()
	s.text = caption
	s.focus_mode = Control.FOCUS_NONE
	s.toggled.connect(app.toggle_flag.bind(key))
	parent.add_child(s)
	return s

# --- state

func toggle_panels() -> void:
	hud.visible = not hud.visible
	if not hud.visible: show_toast(text("Interface masquée · Tab pour la retrouver"))

func sync_mode() -> void:
	pick_button.set_pressed_no_signal(app.world_tools.mode == 1)
	facade_button.set_pressed_no_signal(app.world_tools.mode == 2)
	plot_button.set_pressed_no_signal(app.plot_tools.framing)
	compare_button.set_pressed_no_signal(app.world_tools.original)

func sync() -> void:
	if toast == null or app.world_tools == null: return
	var mode: int = app.world_tools.mode
	var picked: bool = not app.doc.selection.is_empty()
	if mode == 3: space = "terrain"
	elif mode != 0: space = "city"
	elif space == "terrain" or (space == "city" and picked): space = "build"
	for key in space_buttons: space_buttons[key].set_pressed_no_signal(key == space)
	sync_mode()
	build_bar.visible = space == "build"
	city_bar.visible = space == "city"
	terrain_bar.visible = space == "terrain"
	settle(dock)
	brush.visible = space == "terrain"
	drawer.visible = wants_drawer()
	for i in family_buttons.size(): family_buttons[i].set_pressed_no_signal(drawer.visible and i == family)
	app.place_button.text = text(pick_label) if pick_action.is_valid() else text("Placer sur la carte")
	if pick_action.is_valid(): drawer_title.text = text(pick_label) + "…"
	else: drawer_title.text = text(MapperFamilies.LIST[family].name) if family >= 0 and app.search.text.is_empty() else text("Tous les modèles")
	settings_button.set_pressed_no_signal(settings_open)
	single_box.visible = app.doc.selection.size() == 1
	several_box.visible = app.doc.selection.size() > 1
	card.visible = (mode == 0 and picked and settings_open) or (mode in [1, 2] and not app.world_tools.selected.is_empty())
	if card.visible: close_popovers()
	var edits: int = app.doc.world_edits.size() + app.doc.plots.size()
	changes_button.text = text("Changements") if edits == 0 else "%s %d" % [text("Changements"), edits]
	scene_toggle.text = "%d %s" % [app.doc.objects.size(), text("objet") if app.doc.objects.size() == 1 else text("objets")]
	fit_card()

func tick(dt: float) -> void:
	if toast_left > 0.0:
		toast_left -= dt
		toast.modulate.a = clampf(toast_left / 0.35, 0.0, 1.0)
		if toast_left <= 0.0: toast.hide()
	undo_button.disabled = app.doc.undo_stack.is_empty()
	redo_button.disabled = app.doc.redo_stack.is_empty()
	measure_button.set_pressed_no_signal(app.measure_mode)
	follow_selection()
	fit_card()
	if drawer.visible != wants_drawer(): sync()
	var state := current_state()
	if state != hint_state:
		show_hints(state)
		sync_mode()
	hint_card.visible = not drawer.visible
	view_rail.visible = not drawer.visible or view_rail.get_rect().end.y < drawer.position.y
	for item in [activity, corner]: item.visible = area.size.x > 1420.0 and not drawer.visible

func current_state() -> String:
	if app.cam.looking: return "fly"
	if app.plot_tools.framing: return "plot"
	if app.measure_mode: return "measure"
	if app.placing: return "place"
	if app.world_tools.mode == 1: return "world"
	if app.world_tools.mode == 2: return "facade"
	if app.world_tools.mode == 3: return "sample" if app.terrain_tools.sampling else ("level" if app.terrain_tools.picking else "terrain")
	return "idle" if app.doc.selection.is_empty() else "selection"

func show_hints(state: String) -> void:
	hint_state = state
	for child in hint_row.get_children():
		hint_row.remove_child(child)
		child.queue_free()
	var hints: Array = {
		"fly": [["ZQSD", "voler"], ["E / C", "monter, descendre"], ["Molette", "vitesse"], ["Maj", "accélérer"]],
		"plot": [["Clic", "poser un coin"], ["Échap", "annuler"]],
		"measure": [["Clic", "deux points à mesurer"], ["Échap", "annuler"]],
		"place": [["Clic", "poser"], ["Maj + clic", "en poser plusieurs"], ["Échap", "arrêter"]],
		"world": [["Clic", "choisir un élément"], ["Ctrl + clic", "en ajouter"], ["Échap", "revenir aux objets"]],
		"facade": [["Clic", "viser un mur"], ["Échap", "revenir aux objets"]],
		"terrain": [["Glisser", "sculpter ou peindre"], ["Ctrl + molette", "taille"], ["Ctrl + clic", "prélever la hauteur"], ["Échap", "revenir aux objets"]],
		"level": [["Clic", "prélever la hauteur"], ["Échap", "annuler"]],
		"sample": [["Clic", "choisir un sol de la ville"], ["Échap", "annuler"]],
		"idle": [["Clic droit + ZQSD", "voler"], ["Molette", "avancer"], ["Alt + clic", "tourner autour"]],
		"selection": [["R", "tourner"], ["F", "cadrer"], ["Ctrl + D", "dupliquer"], ["Suppr", "supprimer"]],
	}.get(state, [["Échap", "revenir aux objets"]])
	for hint in hints:
		var key: Label = app.label(text(hint[0]), hint_row)
		styled(key, "KeyCap")
		var words: Label = app.label(text(hint[1]), hint_row)
		styled(words, "Small")
	hint_card.set_meta("fixed", [Control.PRESET_CENTER_BOTTOM, 0, 150 if state in ["terrain", "level", "sample"] or (state == "fly" and space == "terrain") else 94])
	settle.call_deferred(hint_card)

func fix(control: Control, preset: int, x := 12.0, y := 12.0) -> void:
	control.set_meta("fixed", [preset, x, y])
	control.grow_horizontal = {0: Control.GROW_DIRECTION_END, 1: Control.GROW_DIRECTION_BEGIN}.get(int(preset in [Control.PRESET_TOP_RIGHT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_RIGHT]))
	if preset in [Control.PRESET_CENTER_TOP, Control.PRESET_CENTER_BOTTOM, Control.PRESET_CENTER]: control.grow_horizontal = Control.GROW_DIRECTION_BOTH
	control.grow_vertical = Control.GROW_DIRECTION_BEGIN if preset in [Control.PRESET_BOTTOM_LEFT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_BOTTOM] else Control.GROW_DIRECTION_END
	if preset in [Control.PRESET_CENTER_RIGHT, Control.PRESET_CENTER_LEFT, Control.PRESET_CENTER]: control.grow_vertical = Control.GROW_DIRECTION_BOTH
	control.set_anchors_preset(preset)
	control.offset_left = -x if preset in [Control.PRESET_TOP_RIGHT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_RIGHT] else (0.0 if control.grow_horizontal == Control.GROW_DIRECTION_BOTH else x)
	control.offset_right = control.offset_left
	control.offset_top = -y if control.grow_vertical == Control.GROW_DIRECTION_BEGIN else (0.0 if control.grow_vertical == Control.GROW_DIRECTION_BOTH else y)
	control.offset_bottom = control.offset_top

# Shrinks a floating control back to its content without moving its anchor.
func settle(control: Control) -> void:
	var place: Array = control.get_meta("fixed")
	fix(control, place[0], place[1], place[2])

func island(preset: int, x := 12.0, y := 12.0, variation := "Floating") -> PanelContainer:
	var card := frame(hud, variation)
	fix(card, preset, x, y)
	return card

func build_top() -> void:
	var left: HBoxContainer = app.row(island(Control.PRESET_TOP_LEFT))
	left.add_theme_constant_override("separation", 2)
	var back := icon_button("home", left, open_home, text("Accueil et projets"), "Tool")
	back.icon = MapperIcons.logo(MapperTheme.ACCENT, MapperTheme.ACCENT_INK)
	back.custom_minimum_size = Vector2(38, 36)
	project_menu = app.menu(left, text("Nouveau projet"), [
		[2, text("Enregistrer"), "save", KEY_MASK_CTRL | KEY_S],
		[3, text("Enregistrer sous…"), "save", KEY_MASK_CTRL | KEY_MASK_SHIFT | KEY_S], null,
		[0, text("Nouveau projet"), "file"],
		[1, text("Ouvrir…"), "folder", KEY_MASK_CTRL | KEY_O],
		[4, text("Importer placements…"), "download"],
		[6, text("Reprendre l’autosauvegarde"), "restore"], null,
		[20, text("Accueil et projets"), "home"]], func(id: int):
			if id == 20: open_home()
			else: app.project_action(id))
	project_menu.name = "ProjectMenu"
	project_menu.clip_text = true
	project_menu.alignment = HORIZONTAL_ALIGNMENT_LEFT
	project_menu.custom_minimum_size = Vector2(170, 36)
	project_menu.icon = MapperIcons.make("chevron_down", 16)
	project_menu.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	project_menu.add_theme_font_override("font", MapperTheme.font(600))
	undo_button = icon_button("undo", left, app.undo, text("Annuler") + " · Ctrl+Z", "Tool")
	redo_button = icon_button("redo", left, app.redo, text("Rétablir") + " · Ctrl+Y", "Tool")

	var steps: HBoxContainer = app.row(island(Control.PRESET_CENTER_TOP))
	steps.add_theme_constant_override("separation", 2)
	var group := ButtonGroup.new()
	for entry in [["build", "Construire", "crane", "Placer des objets sur la carte"], ["city", "Modifier la ville", "building", "Changer ou retirer ce qui existe déjà dans le jeu"], ["terrain", "Terrain", "hill", "Sculpter le relief et peindre les sols"], ["export", "Exporter", "export", "Jouer à ta carte ou la partager"]]:
		var b: Button = app.button(text(entry[1]), steps, go.bind(entry[0]), text(entry[3]), entry[2], "Space")
		b.custom_minimum_size.y = 36
		b.toggle_mode = true
		b.button_group = group
		space_buttons[entry[0]] = b

	var right: HBoxContainer = app.row(island(Control.PRESET_TOP_RIGHT))
	right.add_theme_constant_override("separation", 2)
	search_button = app.button(text("Rechercher…") + "   Ctrl K", right, func(): palette.open(), text("Toutes les actions et tous les modèles"), "search", "Tool")
	search_button.custom_minimum_size.y = 36
	icon_button("help", right, app.help_dialog, text("Aide et raccourcis"), "Tool")
	icon_button("settings", right, app.settings_dialog, text("Paramètres"), "Tool")

# --- right rail: how the map is seen

func build_rail() -> void:
	view_rail = island(Control.PRESET_CENTER_RIGHT)
	var rail := VBoxContainer.new()
	rail.add_theme_constant_override("separation", 2)
	view_rail.add_child(rail)
	icon_button("camera", rail, toggle_popover.bind("views"), text("Points de vue"), "Tool")
	measure_button = icon_button("ruler", rail, app.start_measure, text("Mesurer une distance"), "Tool")
	measure_button.toggle_mode = true
	icon_button("magnet", rail, toggle_popover.bind("guides"), text("Accrochage, grille et vitesse"), "Tool")
	icon_button("panels", rail, toggle_panels, text("Masquer ou afficher l’interface") + " · Tab", "Tool")

	var views := popover("views", text("Points de vue"))
	for entry in [["Vue de dessus", "top", app.top_view], ["Perspective", "cube", app.perspective], ["Vue d’ensemble", "map", app.overview],
			["Aller aux coordonnées…", "pin", app.teleport_dialog], ["Repères…", "bookmark", app.bookmarks_dialog], ["Charger ce quartier en détail", "download", app.prepare_region]]:
		var action: Callable = entry[2]
		var b: Button = app.button(text(entry[0]), views, func(): close_popovers(); action.call(), "", entry[1], "Tool")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT

	var guides := popover("guides", text("Aides au placement"))
	app.snap_check = CheckButton.new()
	app.snap_check.text = text("Accrochage à la grille")
	app.snap_check.button_pressed = true
	guides.add_child(app.snap_check)
	app.snap_size = labelled_spin(guides, text("Pas"), 1, 0.01, 100, 0.25, "m")
	app.grid_check = CheckButton.new()
	app.grid_check.text = text("Afficher la grille")
	app.grid_check.button_pressed = true
	guides.add_child(app.grid_check)
	app.speed_spin = labelled_spin(guides, text("Vitesse de vol"), 60, 0.5, 4000, 0.5, "m/s")
	app.speed_spin.value_changed.connect(func(v): if app.cam != null: app.cam.speed = v)

func labelled_spin(parent: Node, caption: String, value: float, low: float, high: float, step: float, unit: String) -> SpinBox:
	var line: HBoxContainer = app.row(parent)
	var l: Label = app.label(caption, line, true)
	l.custom_minimum_size.x = 104
	var s: SpinBox = app.spin(line, value, low, high, step)
	s.suffix = unit
	return s

func popover(id: String, caption: String) -> VBoxContainer:
	var card := island(Control.PRESET_CENTER_RIGHT, 66)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]: margin.add_theme_constant_override("margin_" + side, 8)
	card.add_child(margin)
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 236
	column.add_theme_constant_override("separation", 5)
	margin.add_child(column)
	section(column, caption)
	card.hide()
	popovers[id] = card
	return column

func toggle_popover(id: String) -> void:
	var show: bool = not popovers[id].visible
	close_popovers()
	popovers[id].visible = show
	sync()

func close_popovers() -> void:
	for card in popovers.values(): card.hide()

# --- objects of the project

func build_scene_card() -> void:
	scene_toggle = app.button("", hud, func(): show_scene(not scene_card.visible), text("Liste des objets du projet"), "list", "Pill")
	fix(scene_toggle, Control.PRESET_TOP_LEFT, 12, 68)
	scene_toggle.custom_minimum_size.y = 36
	scene_card = island(Control.PRESET_TOP_LEFT, 12, 112)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]: margin.add_theme_constant_override("margin_" + side, 8)
	scene_card.add_child(margin)
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 286
	margin.add_child(column)
	build_scene(column)
	scene_card.hide()

func show_scene(on: bool) -> void:
	scene_card.visible = on
	arrange()

func build_card() -> void:
	card = island(Control.PRESET_TOP_RIGHT, 66, 68)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]: margin.add_theme_constant_override("margin_" + side, 8)
	card.add_child(margin)
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 288
	margin.add_child(column)
	var props := VBoxContainer.new()
	column.add_child(props)
	build_inspector(props)
	app.world_tools.build(column, props)
	card.hide()

func show_settings(on: bool) -> void:
	settings_open = on
	app.save_setting("interface", "object_settings", on)
	sync()

# --- actions beside the selected object

func build_bubble() -> void:
	bubble = frame(hud, "Floating")
	var line: HBoxContainer = app.row(bubble)
	line.add_theme_constant_override("separation", 1)
	app.mode_move = icon_button("move", line, app.set_mode.bind("move"), text("Déplacer") + " · W", "Tool")
	app.mode_rotate = icon_button("rotate", line, app.set_mode.bind("rotate"), text("Tourner") + " · R", "Tool")
	for b: Button in [app.mode_move, app.mode_rotate]: b.toggle_mode = true
	app.mode_move.button_pressed = true
	line.add_child(VSeparator.new())
	icon_button("ground", line, app.ground_selection, text("Poser au sol"), "Tool")
	app.duplicate_prop_button = icon_button("copy", line, app.duplicate_selection, text("Dupliquer") + " · Ctrl+D", "Tool")
	icon_button("focus", line, app.focus_selection, text("Cadrer") + " · F", "Tool")
	settings_button = icon_button("settings", line, func(): show_settings(not settings_open), text("Position, taille et options"), "Tool")
	settings_button.toggle_mode = true
	line.add_child(VSeparator.new())
	icon_button("trash", line, app.delete_selection, text("Supprimer") + " · " + text("Suppr"), "Danger")
	bubble.hide()

func follow_selection() -> void:
	var point: Vector3 = app.gizmo.point
	var shown: bool = not app.doc.selection.is_empty() and app.world_tools.mode == 0 and not app.placing and not app.cam.looking \
		and app.gizmo.drag_axis < 0 and not app.plot_tools.framing and not app.measure_mode and not app.cam.is_position_behind(point)
	bubble.visible = shown
	if not shown: return
	var ratio: Vector2 = app.canvas.size / Vector2(app.view.size).max(Vector2.ONE)
	var at: Vector2 = app.cam.unproject_position(point) * ratio
	var floor_line := area.size.y - bubble.size.y - (drawer.size.y + 106.0 if drawer.visible else 136.0)
	# Below the arrows, or above them when the bottom of the window is taken.
	var below := at.y + 92.0
	var y := below if below <= floor_line else at.y - 96.0 - bubble.size.y
	bubble.position = Vector2(at.x - bubble.size.x * 0.5, y).clamp(Vector2(12, 68), Vector2(maxf(12.0, area.size.x - bubble.size.x - (384.0 if card.visible else 66.0)), maxf(68.0, floor_line))).round()

# --- bottom dock, one per workspace

func dock_button(parent: Node, caption: String, icon: String, action: Callable, tip := "") -> Button:
	var b: Button = app.button(caption, parent, action, tip, "", "Dock")
	b.icon = MapperIcons.make(icon, 24)
	b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(76, 58)
	b.clip_text = true
	b.tooltip_text = tip if not tip.is_empty() else caption
	return b

func build_dock() -> void:
	dock = island(Control.PRESET_CENTER_BOTTOM, 0, 12, "DockPanel")
	var stack: HBoxContainer = app.row(dock)
	build_bar = app.row(stack)
	build_bar.add_theme_constant_override("separation", 2)
	for i in MapperFamilies.LIST.size():
		var entry: Dictionary = MapperFamilies.LIST[i]
		var b := dock_button(build_bar, text(entry.name), entry.icon, choose_family.bind(i))
		b.toggle_mode = true
		family_buttons.append(b)
	city_bar = app.row(stack)
	city_bar.add_theme_constant_override("separation", 2)
	pick_button = dock_button(city_bar, text("Choisir"), "pointer", app.world_tools.set_mode.bind(1), text("Clique un élément du jeu pour le déplacer, le remplacer ou le retirer · M"))
	facade_button = dock_button(city_bar, text("Ouvrir un mur"), "cut", app.world_tools.set_mode.bind(2), text("Ouvrir une porte ou une fenêtre dans un bâtiment · K"))
	for b in [pick_button, facade_button]: b.toggle_mode = true
	plot_button = dock_button(city_bar, text("Vider une parcelle"), "plot", app.plot_tools.open, text("Retire un bâtiment entier, avec ses collisions et ses versions lointaines"))
	plot_button.toggle_mode = true
	dock_button(city_bar, text("Ajouter un bloc"), "cube", app.world_tools.block_dialog, text("Sol, cloison ou plafond simple"))
	city_bar.add_child(VSeparator.new())
	changes_button = dock_button(city_bar, text("Changements"), "list", app.world_tools.records_dialog, text("Tout ce que ce projet change dans la ville"))
	dock_button(city_bar, text("Calques"), "layers", app.world_tools.layer_dialog)
	compare_button = dock_button(city_bar, text("Voir l’original"), "eye", func(): app.world_tools.set_compare(not app.world_tools.original))
	compare_button.toggle_mode = true
	for b in city_bar.get_children():
		if b is Button: b.custom_minimum_size.x = 104
	terrain_bar = app.row(stack)
	terrain_bar.add_theme_constant_override("separation", 2)
	app.terrain_tools.build_dock(terrain_bar)

func build_brush() -> void:
	brush = island(Control.PRESET_CENTER_BOTTOM, 0, 94)
	var margin := MarginContainer.new()
	for side in ["left", "right"]: margin.add_theme_constant_override("margin_" + side, 8)
	brush.add_child(margin)
	app.terrain_tools.build_strip(app.row(margin))
	brush.hide()

func choose_family(index: int) -> void:
	if drawer_open and family == index and app.search.text.is_empty():
		show_drawer(false)
		return
	app.search.text = ""
	set_family(index)
	app.page = 0
	app.refresh_catalogue()
	show_drawer(true)

func set_family(index: int) -> void:
	family = index
	fill_categories()

func fill_categories() -> void:
	app.categories.clear()
	app.categories.add_item(text("Toute la famille") if family >= 0 else text("Toutes les catégories"), 0)
	var wanted := MapperFamilies.groups(family, app.cat.groups)
	for i in app.cat.groups.size():
		if family < 0 or wanted.has(i): app.categories.add_item(MapperI18n.group(str(app.cat.groups[i].title)), i + 1)
	app.categories.visible = app.categories.item_count > 2

func select_category(group_id: int) -> void:
	set_family(MapperFamilies.of_group(group_id, app.cat.groups))
	app.categories.select(app.categories.get_item_index(group_id + 1))

func show_drawer(on: bool) -> void:
	drawer_open = on
	sync()
	arrange()

func wants_drawer() -> bool:
	if pick_action.is_valid(): return space == "city" and not app.world_tools.selected.is_empty()
	return drawer_open and space == "build" and not app.placing

# Opens the catalogue to choose the model used by a tool of the city workspace.
func pick_model(caption: String, action: Callable) -> void:
	pick_label = caption
	pick_action = action
	app.search.text = ""
	app.page = 0
	app.refresh_catalogue()
	arrange()

func finish_pick(run := true) -> void:
	var action := pick_action
	pick_action = Callable()
	sync()
	if run and action.is_valid(): action.call()

func build_drawer() -> void:
	drawer = island(Control.PRESET_CENTER_BOTTOM, 0, 94)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]: margin.add_theme_constant_override("margin_" + side, 8)
	drawer.add_child(margin)
	var column := VBoxContainer.new()
	margin.add_child(column)
	var top: HBoxContainer = app.row(column)
	drawer_title = app.label("", top)
	styled(drawer_title, "Title")
	drawer_title.custom_minimum_size.x = 130
	app.search = search_field(top, text("Nom, barrière, voiture, arbre…"))
	app.search.custom_minimum_size.x = 210
	app.search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.search.text_changed.connect(func(_s): app.page = 0; if app.search_timer != null: app.search_timer.start())
	app.categories = OptionButton.new()
	app.categories.fit_to_longest_item = false
	app.categories.clip_text = true
	app.categories.custom_minimum_size = Vector2(170, 32)
	app.categories.item_selected.connect(func(_i): app.page = 0; app.refresh_catalogue())
	top.add_child(app.categories)
	var group := ButtonGroup.new()
	var tips := ["Tous les modèles", "Aperçus disponibles", "Favoris", "Vérifiés en jeu"]
	for i in FILTERS.size():
		var chip: Button = app.button(text(FILTERS[i]), top, app.set_filter.bind(i), text(tips[i]), "", "Chip")
		chip.custom_minimum_size.y = 26
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		chip.toggle_mode = true
		chip.button_group = group
		filter_buttons.append(chip)
	filter_buttons[app.filter_mode].set_pressed_no_signal(true)
	icon_button("close", top, func(): show_drawer(false) if not pick_action.is_valid() else finish_pick(false), text("Fermer") + " · " + text("Échap"))
	var body: HBoxContainer = app.row(column)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	var results := VBoxContainer.new()
	results.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(results)
	app.catalogue = ItemList.new()
	app.catalogue.size_flags_vertical = Control.SIZE_EXPAND_FILL
	app.catalogue.allow_reselect = true
	app.catalogue.icon_mode = ItemList.ICON_MODE_TOP
	app.catalogue.max_columns = 0
	app.catalogue.same_column_width = true
	app.catalogue.fixed_column_width = 128
	app.catalogue.fixed_icon_size = Vector2i(118, 76)
	app.catalogue.max_text_lines = 1
	app.catalogue.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	app.catalogue.add_theme_font_size_override("font_size", 12)
	app.catalogue.item_selected.connect(app.catalogue_selected)
	app.catalogue.item_activated.connect(func(_i): app.start_place())
	app.catalogue.set_drag_forwarding(app.catalogue_drag, Callable(), Callable())
	results.add_child(app.catalogue)
	var foot: HBoxContainer = app.row(results)
	app.button(text("Importer un modèle"), foot, app.import_custom_prop, text("Ajoute un prop statique à la bibliothèque du Mapper") + " (.glb)", "add", "Ghost")
	build_preparation(foot)
	app.catalogue_count = app.label("", foot)
	styled(app.catalogue_count, "Small")
	icon_button("chevron_left", foot, app.turn_page.bind(-1), text("Page précédente"))
	page_label = app.label("", foot)
	styled(page_label, "Small")
	icon_button("chevron_right", foot, app.turn_page.bind(1), text("Page suivante"))
	build_preview(body)
	fill_categories()
	drawer.hide()

func build_activity() -> void:
	activity = island(Control.PRESET_BOTTOM_LEFT, 12, 12, "Hint")
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	activity.add_child(column)
	app.status_label = app.label(text("Prêt"), column)
	app.map_label = app.label(text("Chargement de la carte…"), column)
	for l: Label in [app.status_label, app.map_label]:
		styled(l, "Small")
		l.custom_minimum_size.x = 214
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.mouse_filter = Control.MOUSE_FILTER_STOP
	app.view_label = app.label("Perspective", column)
	app.view_label.hide()
	corner = island(Control.PRESET_BOTTOM_RIGHT, 12, 12, "Hint")
	var place := VBoxContainer.new()
	place.add_theme_constant_override("separation", 0)
	corner.add_child(place)
	coordinates = app.button("0   0   0", place, app.teleport_dialog, text("Position de la caméra · clique pour aller à des coordonnées"), "", "Link")
	coordinates.custom_minimum_size.y = 0
	app.metrics_label = app.label("", place)
	styled(app.metrics_label, "Small")
	app.metrics_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	app.metrics_label.mouse_filter = Control.MOUSE_FILTER_STOP

func go(target: String) -> void:
	if target == "export":
		export_screen.open()
		return
	export_screen.close()
	var changed := space != target
	pick_action = Callable()
	space = target
	close_popovers()
	if changed and target in ["city", "terrain"]:
		app.doc.selection.clear()
		app.placing = false
		if app.ghost != null: app.ghost.hide()
		app.refresh_scene_list()
		app.refresh_selection()
		if target == "terrain": app.world_tools.set_mode(3)
		elif app.live_world != null and app.live_world.enabled: app.world_tools.set_mode(1)
		elif app.world_tools.mode != 0: app.world_tools.set_mode(0)
		space = target
	elif changed and target == "build" and app.world_tools.mode != 0:
		app.world_tools.set_mode(0)
	sync()

func open_home() -> void:
	app.cam.stop()
	home.open()

func arrange() -> void:
	if drawer == null: return
	drawer.custom_minimum_size = Vector2(minf(area.size.x - 24.0, 1240.0), clampf(area.size.y * 0.38, 270.0, 400.0))
	settle(drawer)
	var compact := area.size.x < 1330.0
	project_menu.custom_minimum_size.x = 170.0 if area.size.x >= 1180.0 else 118.0
	search_button.text = "" if compact else text("Rechercher…") + "   Ctrl K"
	for b in family_buttons: b.custom_minimum_size.x = 76.0 if not compact else 70.0
	app.scene_list.custom_minimum_size.y = clampf(area.size.y - 400.0 if not drawer.visible else area.size.y * 0.62 - 290.0, 120.0, 460.0)
	settle(scene_card)

func fit_card() -> void:
	if not card.visible: return
	var content: Control = app.inspector if app.world_tools.mode == 0 else app.world_tools.panel
	var bottom := drawer.size.y + 106.0 if drawer.visible else 100.0
	var height := minf(content.get_combined_minimum_size().y, area.size.y - 68.0 - 26.0 - bottom)
	var scroll: Control = content.get_parent()
	if is_equal_approx(scroll.custom_minimum_size.y, height): return
	scroll.custom_minimum_size.y = height
	settle(card)

func handle_key(ev: InputEventKey) -> bool:
	if app.initial_language_screen != null: return false
	if ev.ctrl_pressed and ev.keycode == KEY_K:
		if home.visible(): return true
		if palette.visible(): palette.close()
		else: palette.open()
		return true
	if palette.visible(): return palette.key(ev)
	if ev.keycode == KEY_ESCAPE:
		if home.visible(): home.close(); return true
		if export_screen.visible(): export_screen.close(); return true
		for popup in popovers.values():
			if popup.visible: close_popovers(); return true
		if drawer.visible and not app.cam.looking:
			if pick_action.is_valid(): finish_pick(false)
			else: show_drawer(false)
			app.canvas.grab_focus()
			return true
		if space == "terrain" and not app.cam.looking:
			if app.terrain_tools.sampling or app.terrain_tools.picking: app.terrain_tools.stop_picking()
			else: go("build")
			return true
		if space == "city" and app.world_tools.mode != 0: go("build"); return true
	# Physical keys: the number row also works on an AZERTY keyboard.
	var number := ev.physical_keycode - KEY_1
	if space == "terrain" and number >= 0 and number < MapperTerrainTools.TOOLS.size() and not app.modal_open and not app.cam.looking \
			and not ev.ctrl_pressed and not ev.alt_pressed and not app.get_viewport().gui_get_focus_owner() is LineEdit:
		app.terrain_tools.choose_tool(number)
		return true
	return false

# Everything the editor can do, listed by the search window.

func commands() -> Array:
	return [
		["Enregistrer", "save", "Ctrl+S", app.save_project], ["Enregistrer sous…", "save", "", app.save_as],
		["Nouveau projet", "file", "", app.project_action.bind(0)], ["Ouvrir…", "folder", "Ctrl+O", app.file_dialog.bind(false)],
		["Accueil et projets", "home", "", open_home], ["Importer placements…", "download", "", app.project_action.bind(4)],
		["Reprendre l’autosauvegarde", "restore", "", app.project_action.bind(6)],
		["Exporter", "export", "", go.bind("export")], ["Exporter vers le jeu", "play", "", app.export_game], ["Exporter vers un dossier…", "export", "", app.choose_export_folder],
		["Annuler la dernière modification", "undo", "Ctrl+Z", app.undo], ["Rétablir", "redo", "Ctrl+Y", app.redo],
		["Tout sélectionner", "check", "Ctrl+A", app.select_all], ["Dupliquer", "copy", "Ctrl+D", app.duplicate_selection],
		["Créer une rangée…", "row", "", app.array_dialog], ["Poser au sol", "ground", "", app.ground_selection], ["Supprimer", "trash", text("Suppr"), app.delete_selection],
		["Aligner X", "row", "", app.align_selection.bind(0)], ["Aligner Y", "row", "", app.align_selection.bind(1)], ["Aligner Z", "row", "", app.align_selection.bind(2)],
		["Cadrer la sélection", "focus", "F", app.focus_selection], ["Vue de dessus", "top", "", app.top_view], ["Perspective", "cube", "", app.perspective],
		["Vue d’ensemble", "map", "", app.overview], ["Aller aux coordonnées…", "pin", "", app.teleport_dialog], ["Repères…", "bookmark", "", app.bookmarks_dialog],
		["Ajouter un repère", "add", "", app.add_bookmark], ["Zone de test", "pin", "", app.test_zone], ["Mesurer une distance", "ruler", "", app.start_measure],
		["Afficher la grille", "grid", "G", func(): app.grid_check.button_pressed = not app.grid_check.button_pressed],
		["Accrochage à la grille", "magnet", "", func(): app.snap_check.button_pressed = not app.snap_check.button_pressed],
		["Masquer ou afficher l’interface", "panels", "Tab", toggle_panels],
		["Modifier la ville", "building", "M", go.bind("city")], ["Sculpter le terrain", "hill", "T", go.bind("terrain")], ["Cadrer le terrain", "focus", "", app.terrain_tools.frame], ["Ouvrir un mur", "cut", "K", app.world_tools.set_mode.bind(2)],
		["Vider une parcelle", "plot", "", app.plot_tools.open], ["Ajouter un bloc intérieur…", "cube", "", app.world_tools.block_dialog],
		["Modifications du monde…", "list", "", app.world_tools.records_dialog], ["Calques du monde…", "layers", "", app.world_tools.layer_dialog],
		["Comparer avec l’original", "eye", "", func(): app.world_tools.set_compare(not app.world_tools.original)],
		["Importer un modèle", "add", "", app.import_custom_prop], ["Préparer la carte", "map", "", app.prepare_world],
		["Charger ce quartier en détail", "download", "", app.prepare_region], ["SixNG : préparer une zone…", "layers", "", app.open_sixng],
		["Exemple validé", "star", "", app.load_example], ["Diagnostics du jeu", "info", "", app.diagnostics_dialog],
		["Aide et raccourcis", "help", "", app.help_dialog], ["Paramètres", "settings", "", app.settings_dialog], ["Langue / Language", "globe", "", app.language_dialog],
	]
