extends Node3D

const Cat = preload("res://scripts/catalogue.gd")
const Assets = preload("res://scripts/asset_store.gd")
const World = preload("res://scripts/world_stream.gd")
const Doc = preload("res://scripts/document.gd")
const Navigation = preload("res://scripts/navigation.gd")
const Gizmo = preload("res://scripts/gizmo.gd")
const FacadeExport = preload("res://scripts/facade_export.gd")
const FolderExport = preload("res://scripts/folder_export.gd")
const Studio = preload("res://scripts/preview_studio.gd")
const SixNGPanel = preload("res://scripts/sixng_panel.gd")
const CustomProps = preload("res://scripts/custom_props.gd")
var cat = Cat.new()
var doc = Doc.new()
var assets: MapperAssetStore
var world: MapperWorldStream
var live_world: MapperLiveWorld
var world_tools: MapperWorldTools
var terrain_tools: MapperTerrainTools
var plot_tools: MapperPlotTools
var cam: MapperNavigation
var view: SubViewport
var canvas: SubViewportContainer
var gizmo: MapperGizmo
var world_root: Node3D
var objects_root: Node3D
var nodes: Dictionary = {}
var shell: MapperShell
var search: LineEdit
var categories: OptionButton
var filter_mode := 0
var catalogue_touched := false
var pictures := {}
var model_dragged := false
var catalogue: ItemList
var catalogue_count: Label
var catalogue_prepare: Button
var catalogue_preparation: Label
var results: Array = []
var page := 0
const PAGE_SIZE := 100
var chosen := ""
var placing := false
var placing_block := Vector3.ZERO
var block_caption := ""
var speed_spin: SpinBox
var sun: DirectionalLight3D
var antialiasing := 2
var shadows := false
var fps_limit := 120
var preview_view: SubViewport
var preview_cam: Camera3D
var preview_holder: Node3D
var preview_info: Label
var preview_title: Label
var preview_angle := 0.0
var scene_list: Tree
var scene_rows := {}
var scene_signature := []
var scene_sync := false
var scene_waiting := false
var scene_filter: LineEdit
var inspector: VBoxContainer
var property_title: Label
var duplicate_prop_button: Button
var fields: Array = []
var size_panel: VBoxContainer
var prop_collision_check: CheckButton
var prop_damageable_check: CheckButton
var size_input: SpinBox
var size_reset: Button
var size_dimensions: Label
var size_trial: Button
var prop_trial: Dictionary = {}
var lock_check: CheckButton
var hide_check: CheckButton
var export_check: CheckButton
var layer_edit: LineEdit
var type_opt: OptionButton
var status_label: Label
var metrics_label: Label
var view_label: Label
var map_label: Label
var place_button: Button
var mode_move: Button
var mode_rotate: Button
var snap_check: BaseButton
var snap_size: SpinBox
var grid_check: BaseButton
var grid: MeshInstance3D
var grid_origin := Vector3.INF
var plane_height := 4.0
var drag_origins: Dictionary = {}
var transform_mode := "move"
var sync_lock := false
var dirty_timer := 0.0
var stats_timer := 0.0
var search_timer: Timer
var ghost: Node3D
var outline: MeshInstance3D
var ui: Control
var modal_open := false
var shutting_down := false
var map_process := -1
var map_result_path := ""
var measure_mode := false
var measure_first = null
var initial_language_screen: CanvasLayer
var initial_language_error: Label
var facade_worker: Thread
var sixng: SixNGPanel

const HELP_KEYS := [[
	"Se déplacer",
	["Clic droit + ZQSD", "Voler. E monte, C descend, Maj accélère."],
	["Molette", "Avancer ou reculer. En vol, règle la vitesse."],
	["Ctrl + molette", "Avancer à petits pas. Maj + molette : grands pas."],
	["Alt + clic", "Tourner autour du point visé."],
	["Clic milieu", "Faire glisser la vue."],
	["F", "Cadrer la sélection."],
	"Placer",
	["Glisser", "Faire glisser une vignette sur la carte."],
	["Double-clic", "Prendre un modèle, puis cliquer sur la carte pour le poser."],
	["Maj + clic", "Poser plusieurs fois le même modèle."],
	["Échap", "Arrêter l’outil en cours."],
], [
	"Modifier",
	["W", "Flèches de déplacement."],
	["R", "Passer du déplacement à la rotation."],
	["Ctrl + clic", "Ajouter à la sélection."],
	["Ctrl + D", "Dupliquer."],
	["Suppr", "Supprimer."],
	["Ctrl + Z / Y", "Annuler ou rétablir."],
	"Fenêtre et modes",
	["Ctrl + K", "Trouver une action ou un modèle."],
	["Ctrl + F", "Chercher dans le catalogue."],
	["Tab", "Masquer ou afficher l’interface."],
	["G", "Afficher la grille."],
	["M", "Modifier la carte d’origine."],
	["K", "Ouvrir un mur."],
	["T", "Sculpter le terrain. 1 à 6 : outils, Ctrl + molette : taille."],
	["Ctrl + S / O", "Enregistrer ou ouvrir un projet."],
]]
const HELP_NOTES := [
	"Les petits carrés sur les flèches déplacent finement, sans accrochage. Les champs de position utilisent les coordonnées X, Y et Z du jeu.",
	"Les vrais détails se chargent autour de la caméra. Points de vue > Charger ce quartier en détail prépare un quartier complet.",
	"Exporter vers le jeu prépare les placements, les changements compatibles et les ouvertures vérifiées. Pour charger les ouvertures, redémarre avec « Jouer avec le mapping.bat ».",
	"Dans le jeu, F7 active ou désactive la carte exportée. Les blocs intérieurs, l’échelle et les inclinaisons restent dans le projet.",
]

static func g2v(p: Array) -> Vector3:
	return Vector3(float(p[0]), float(p[2]), -float(p[1]))

static func v2g(v: Vector3) -> Array:
	return [v.x, -v.z, v.y]

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var automation := "--test-mode" in args or "--verify-build" in args or "--verify-detail-build" in args
	var onboarding_test := "--verify-portable" in args and OS.get_environment("GTA6_MAPPER_SMOKE") == "1" \
		and ("--first-run-en" in args or "--first-run-fr" in args or "--expect-chooser" in args)
	if MapperI18n.saved_locale().is_empty() and (onboarding_test or (DisplayServer.get_name() != "headless" and not automation)):
		show_initial_language()
		if onboarding_test: verify_initial_language.call_deferred()
		return
	start_editor()

func show_initial_language() -> void:
	initial_language_screen = CanvasLayer.new()
	add_child(initial_language_screen)
	var surface := ColorRect.new()
	surface.color = MapperTheme.BASE
	surface.theme = make_theme()
	initial_language_screen.add_child(surface)
	surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	surface.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var stack := VBoxContainer.new()
	stack.custom_minimum_size.x = 420
	stack.add_theme_constant_override("separation", 14)
	center.add_child(stack)

	var title := label("Choose your language", stack)
	title.name = "LanguageQuestion"
	title.theme_type_variation = "Headline"
	label("You can change it later in the Mapper.", stack, true)
	var options := row(stack)
	for choice in [["en", "English"], ["fr", "Français"]]:
		var value: String = choice[0]
		var option := button(choice[1], options, accept_initial_language.bind(value))
		option.name = "ChooseEnglish" if value == "en" else "ChooseFrench"
		option.focus_mode = Control.FOCUS_ALL
		option.custom_minimum_size.y = 48
		option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	initial_language_error = label("", stack)
	initial_language_error.modulate = MapperTheme.DANGER
	initial_language_error.hide()

func accept_initial_language(value: String) -> void:
	if initial_language_screen == null: return
	if MapperI18n.save_locale(value) != OK:
		initial_language_error.text = "Could not save your language. Please try again."
		initial_language_error.show()
		return
	initial_language_screen.hide()
	initial_language_screen.queue_free()
	initial_language_screen = null
	initial_language_error = null
	MapperI18n.apply_locale(value)
	start_editor()

func start_editor() -> void:
	MapperI18n.setup()
	if MapperPortable.enabled(): OS.set_environment("GTA6_MAPPER_ENGINE", OS.get_executable_path())
	var portable_error := MapperPortable.prepare()
	get_tree().auto_accept_quit = false
	cat.load_from("res://data/catalogue_full.json")
	assets = Assets.new()
	add_child(assets)
	register_custom_props()
	for model in cat.by_name.values(): if model.type != "object": assets.converted[model.name] = true
	assets.reload_index()
	assets.ready_model.connect(_model_ready)
	assets.message.connect(status.bind(true))
	world_tools = MapperWorldTools.new(self)
	terrain_tools = MapperTerrainTools.new(self)
	plot_tools = MapperPlotTools.new(self)
	build_ui()
	build_world()
	plot_tools.attach()
	terrain_tools.attach()
	world_tools.attach()
	refresh_catalogue()
	refresh_objects()
	if "--test-mode" not in OS.get_cmdline_user_args(): prepare_cached_thumbnails.call_deferred()
	var args := OS.get_cmdline_user_args()
	if "--test-mode" not in args and "--verify-build" not in args and "--verify-detail-build" not in args: shell.home.open()
	status(MapperI18n.text("Prêt · carte réelle chargée par secteurs · clic droit pour naviguer") if world.ready_manifest else MapperI18n.text("Prêt · la carte de Vice City se prépare depuis l’accueil."), true)
	shell.home.sync()
	if portable_error != OK:
		status(MapperI18n.text("Des composants internes n’ont pas pu être préparés. Consulte les diagnostics."))
		push_error("Portable payload: " + error_string(portable_error))
	if "--verify-portable" in OS.get_cmdline_user_args() and OS.get_environment("GTA6_MAPPER_SMOKE") == "1":
		verify_portable.call_deferred(portable_error)
	elif "--verify-detail-build" in OS.get_cmdline_user_args(): call_deferred("verify_detail_build")
	elif "--verify-build" in OS.get_cmdline_user_args(): call_deferred("verify_build")

func make_theme() -> Theme:
	return MapperTheme.build()

func label(text: String, parent: Node, muted := false) -> Label:
	var l = Label.new()
	l.text = text
	if muted: l.theme_type_variation = "Muted"
	parent.add_child(l)
	return l

func button(text: String, parent: Node, action: Callable, tip := "", icon := "", variation := "") -> Button:
	var b = Button.new()
	b.text = text
	b.tooltip_text = tip
	b.custom_minimum_size.y = 32
	if not icon.is_empty(): b.icon = MapperIcons.make(icon)
	if not variation.is_empty(): b.theme_type_variation = variation
	b.pressed.connect(action)
	b.focus_mode = Control.FOCUS_NONE
	parent.add_child(b)
	return b

func row(parent: Node) -> HBoxContainer:
	var r = HBoxContainer.new()
	parent.add_child(r)
	return r

func spin(parent: Node, value: float, minimum := -100000.0, maximum := 100000.0, step := 0.01) -> SpinBox:
	var field := PanelContainer.new()
	field.theme_type_variation = "Field"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(field)
	var s = SpinBox.new()
	s.min_value = minimum
	s.max_value = maximum
	s.step = step
	s.value = value
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size.x = 85
	var input: LineEdit = s.get_line_edit()
	input.theme_type_variation = "BareField"
	input.focus_entered.connect(func(): field.theme_type_variation = "FieldFocus")
	input.focus_exited.connect(func(): field.theme_type_variation = "Field")
	field.add_child(s)
	return s

func panel(parent: Node, width := 0) -> VBoxContainer:
	var p = PanelContainer.new()
	p.custom_minimum_size.x = width
	parent.add_child(p)
	var m = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]: m.add_theme_constant_override("margin_" + side, 12)
	p.add_child(m)
	var v = VBoxContainer.new()
	m.add_child(v)
	return v

func build_ui() -> void:
	var cfg := ConfigFile.new()
	shell = MapperShell.new(self)
	if cfg.load("user://settings.cfg") == OK: shell.settings_open = bool(cfg.get_value("interface", "object_settings", false))
	shell.build()

# Each item is [action id, caption, icon, optional shortcut]; null draws a separator.
# The shortcuts are shown for reference: _input handles the keys.

func menu(parent: Node, text: String, items: Array, action: Callable) -> MenuButton:
	var m = MenuButton.new()
	m.text = text
	m.flat = false
	m.custom_minimum_size.y = 32
	m.set_disable_shortcuts(true)
	parent.add_child(m)
	var popup: PopupMenu = m.get_popup()
	for item in items:
		if item == null:
			popup.add_separator()
			continue
		var icon: String = item[2]
		if icon.is_empty(): popup.add_item(item[1], item[0])
		else: popup.add_icon_item(MapperIcons.make(icon, 18, MapperTheme.MUTED), item[1], item[0])
		if item.size() > 3: popup.set_item_accelerator(popup.item_count - 1, item[3])
	popup.id_pressed.connect(action)
	popup.about_to_popup.connect(func(): if cam != null: cam.stop())
	return m

func build_size_controls() -> void:
	size_panel = VBoxContainer.new()
	inspector.add_child(size_panel)
	shell.section(size_panel, MapperI18n.text("Taille du prop"))
	var controls := row(size_panel)
	size_input = spin(controls, 100, Doc.MIN_SIZE_FACTOR * 100, Doc.MAX_SIZE_FACTOR * 100, 1)
	size_input.suffix = "%"
	size_input.tooltip_text = MapperI18n.text("Échelle uniforme sur les trois axes, autour du point de placement")
	size_input.value_changed.connect(change_prop_size)
	size_reset = shell.icon_button("restore", controls, func(): change_prop_size(100), MapperI18n.text("Rétablit la taille du modèle d’origine"), "")
	size_dimensions = shell.wrapped(size_panel, "", "Small")
	prop_collision_check = CheckButton.new()
	prop_collision_check.text = MapperI18n.text("Collision en jeu")
	prop_collision_check.tooltip_text = MapperI18n.text("Désactive la collision pour un objet purement décoratif.")
	prop_collision_check.toggled.connect(change_prop_game_flag.bind("prop_collision", true))
	size_panel.add_child(prop_collision_check)
	prop_damageable_check = CheckButton.new()
	prop_damageable_check.text = MapperI18n.text("Destructible en jeu")
	prop_damageable_check.tooltip_text = MapperI18n.text("Quand sa santé tombe à zéro, le prop disparaît pour le reste de la session.")
	prop_damageable_check.toggled.connect(change_prop_game_flag.bind("prop_damageable", false))
	size_panel.add_child(prop_damageable_check)
	size_trial = button(MapperI18n.text("Tester en jeu"), size_panel, start_prop_trial, MapperI18n.text("Prépare le maillage et la collision de la caisse puis lance le port VODKA installé"), "play")
	size_panel.hide()

func register_custom_props() -> void:
	var models := CustomProps.models()
	cat.add_custom_models(models)
	assets.add_custom_sources(models)

func import_custom_prop() -> void:
	cam.stop()
	var dialog := FileDialog.new()
	dialog.title = MapperI18n.text("Importer un prop personnalisé")
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.use_native_dialog = true
	dialog.filters = PackedStringArray([MapperI18n.text("*.glb ; Modèle glTF binaire")])
	dialog.file_selected.connect(func(path: String):
		var result := CustomProps.import_file(path)
		if result.has("error"):
			show_export_result(MapperI18n.text("Import GLB refusé"), result.error)
		else:
			register_custom_props()
			shell.show_drawer(true)
			select_catalogue_model(result.model)
			status(MapperI18n.text("Prop importé dans sa pose d’origine · animations ignorées.") if result.static_pose
				else MapperI18n.text("Prop importé · place-le dans la vue 3D pour régler sa taille."))
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	ui.add_child(dialog)
	dialog.popup_centered_ratio(0.7)


func build_world() -> void:
	world_root = Node3D.new()
	view.add_child(world_root)
	var env = WorldEnvironment.new()
	var e = Environment.new()
	var heaven := ProceduralSkyMaterial.new()
	heaven.sky_top_color = Color("#3f6fae")
	heaven.sky_horizon_color = Color("#c3d3e2")
	heaven.ground_horizon_color = Color("#aebccb")
	heaven.ground_bottom_color = Color("#5d6b7c")
	heaven.sky_curve = 0.12
	heaven.sun_angle_max = 0.0
	e.sky = Sky.new()
	e.sky.sky_material = heaven
	e.background_mode = Environment.BG_SKY
	e.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color("#cdd9e6")
	e.ambient_light_energy = 0.45
	env.environment = e
	world_root.add_child(env)
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.light_energy = 0.95
	sun.directional_shadow_max_distance = 145.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	world_root.add_child(sun)
	cam = Navigation.new()
	world_root.add_child(cam)
	gizmo.camera = cam
	world = World.new()
	world.camera = cam
	world_root.add_child(world)
	if "--no-live" not in OS.get_cmdline_user_args():
		live_world = MapperLiveWorld.new()
		live_world.camera = cam
		live_world.context = world
		assets.provider = live_world.prepare_models
		world_root.add_child(live_world)
	var cfg = ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		world.radius = float(cfg.get_value("world", "radius", 1800))
		world.budget_mb = float(cfg.get_value("world", "budget", 512))
		plane_height = float(cfg.get_value("world", "ground", 4))
		cam.wheel_sensitivity = clampf(float(cfg.get_value("navigation", "wheel_sensitivity", 1.0)), 0.25, 2.0)
		antialiasing = clampi(int(cfg.get_value("render", "msaa", 2)), 0, 2)
		shadows = bool(cfg.get_value("render", "shadows", false))
		fps_limit = int(cfg.get_value("render", "fps", 120))
	apply_graphics()
	objects_root = Node3D.new()
	world_root.add_child(objects_root)
	grid = MeshInstance3D.new()
	world_root.add_child(grid)
	outline = MeshInstance3D.new()
	outline.material_override = line_material(Color("#eac271"))
	world_root.add_child(outline)
	ghost = Node3D.new()
	world_root.add_child(ghost)

func apply_graphics() -> void:
	view.msaa_3d = antialiasing
	preview_view.msaa_3d = antialiasing
	sun.shadow_enabled = shadows
	fps_limit = fps_limit if fps_limit in [0, 60, 120, 144] else 120
	Engine.max_fps = fps_limit
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if fps_limit == 0 else DisplayServer.VSYNC_DISABLED)

func line_material(col: Color) -> StandardMaterial3D:
	var m = StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.no_depth_test = true
	return m

func make_lines(points: PackedVector3Array, col: Color) -> MeshInstance3D:
	var mi = MeshInstance3D.new()
	var im = ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for p in points: im.surface_add_vertex(p)
	im.surface_end()
	mi.mesh = im
	mi.material_override = line_material(col)
	return mi

func box_lines(box: AABB) -> ArrayMesh:
	var mesh = ArrayMesh.new()
	var verts = PackedVector3Array()
	for i in 8:
		for bit in [1, 2, 4]:
			if i & bit: continue
			for c in [i, i | bit]:
				verts.append(box.position + Vector3(box.size.x if c & 1 else 0.0, box.size.y if c & 2 else 0.0, box.size.z if c & 4 else 0.0))
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return mesh

func refresh_grid() -> void:
	if cam == null: return
	grid.visible = grid_check.button_pressed and cam.position.y < 700
	if not grid.visible: return
	var origin = Vector3(snappedf(cam.position.x, 100), plane_height, snappedf(cam.position.z, 100))
	# The lines dissolve before they merge into a solid band at the horizon.
	var reach := 130.0 + absf(cam.position.y - plane_height) * 2.0
	if grid.material_override != null: grid.material_override.distance_fade_min_distance = reach
	if origin == grid_origin: return
	grid_origin = origin
	grid.position = origin
	var mesh := ArrayMesh.new()
	for major in [false, true]:
		var verts := PackedVector3Array()
		for i in range(-40, 41):
			if (i % 5 == 0) != major: continue
			var off = i * 5.0
			for part in range(-8, 8):
				verts.append_array(PackedVector3Array([Vector3(off, 0, part * 25.0), Vector3(off, 0, part * 25.0 + 25.0), Vector3(part * 25.0, 0, off), Vector3(part * 25.0 + 25.0, 0, off)]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		var colors := PackedColorArray()
		colors.resize(verts.size())
		colors.fill(Color(0.72, 0.76, 0.85, 0.42 if major else 0.16))
		arrays[Mesh.ARRAY_COLOR] = colors
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	grid.mesh = mesh
	if grid.material_override != null: return
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mat.distance_fade_min_distance = reach
	mat.distance_fade_max_distance = 20.0
	grid.material_override = mat

# Background steps stay in the status bar; answers to an action also appear over the view.

func status(text: String, quiet := false) -> void:
	if status_label != null:
		status_label.text = text
		status_label.tooltip_text = text
	if not quiet and shell != null: shell.show_toast(text)
	print("MAPPER ", text)

func refresh_catalogue() -> void:
	if catalogue == null: return
	# A typed name is searched everywhere; without one the dock family decides.
	var typed := not search.text.strip_edges().is_empty()
	var group := categories.get_selected_id() - 1
	results = cat.search(search.text, -1 if typed else group, filter_mode, assets.index, {} if typed or group >= 0 else MapperFamilies.groups(shell.family, cat.groups))
	shell.sync()
	page = mini(page, maxi(0, (results.size() - 1) / PAGE_SIZE))
	render_catalogue()

func prepare_cached_thumbnails() -> void:
	var priority: Array = []
	for i in catalogue.item_count: priority.append(catalogue.get_item_metadata(i))
	assets.fill_cached_thumbnails(priority)

func toggle_catalogue_preparation() -> void:
	if assets.catalogue_pid >= 0:
		assets.stop_catalogue()
	else:
		# What the library shows now comes first.
		var models := {}
		for model in results + cat.by_name.values():
			if model.type != "ped": models[model.name] = true
		assets.start_catalogue(models.keys())

func update_catalogue_preparation(progress: Dictionary) -> void:
	var state := str(progress.get("state", "running"))
	var running := state in ["running", "stopping"]
	catalogue_prepare.text = MapperI18n.text("Arrêter") if running else MapperI18n.text("Préparer")
	catalogue_prepare.icon = MapperIcons.make("close" if running else "download")
	catalogue_prepare.disabled = state == "stopping"
	shell.prepare_bar.visible = running
	if progress.has("total"):
		shell.prepare_bar.max_value = maxi(1, int(progress.total))
		shell.prepare_bar.value = int(progress.get("done", 0))
	var ready_count := int(progress.get("ready", 0))
	var info := "%d / %d · %d %s" % [progress.get("done", 0), progress.get("total", 0),
		ready_count, MapperI18n.text("prêt") if ready_count == 1 else MapperI18n.text("prêts")]
	var failures := int(progress.get("failed", 0))
	if failures > 0: info += " · %d %s" % [failures, MapperI18n.text("indisponible") if failures == 1 else MapperI18n.text("indisponibles")]
	match state:
		"stopping": catalogue_preparation.text = MapperI18n.text("Arrêt après la conversion en cours…")
		"stopped": catalogue_preparation.text = MapperI18n.text("Préparation interrompue · ") + info
		"complete": catalogue_preparation.text = MapperI18n.text("Préparation terminée · ") + info
		"error": catalogue_preparation.text = str(progress.get("detail", MapperI18n.text("Échec de la préparation")))
		_: catalogue_preparation.text = info
	catalogue_preparation.tooltip_text = str(progress.get("log", ""))
	catalogue_touched = true
	if not running: refresh_catalogue()

func render_catalogue() -> void:
	catalogue.clear()
	var kept := {}
	var start = page * PAGE_SIZE
	for i in range(start, mini(start + PAGE_SIZE, results.size())):
		var m = results[i]
		var prefix = "★ " if m.name in cat.favourites else ""
		var icon: Texture2D = pictures.get(m.name)
		if icon == null: icon = catalogue_icon(m.name)
		if icon != null: kept[m.name] = icon
		var caption := str(MapperI18n.text(m.label) if m.name == CustomProps.SAMPLE else m.label)
		catalogue.add_item(prefix + caption, icon if icon != null else placeholder(m))
		var idx = catalogue.item_count - 1
		catalogue.set_item_metadata(idx, m.name)
		catalogue.set_item_tooltip(idx, "%s\n%s · %s\n%s" % [m.name, MapperI18n.group(m.group), MapperI18n.model_type(m.type), MapperI18n.text("Aperçu local disponible") if assets.index.has(m.name) else MapperI18n.text("Préparation automatique à la sélection")])
		if m.name == chosen: catalogue.select(idx)
	pictures = kept
	catalogue_count.text = (MapperI18n.text("%s modèle") if results.size() == 1 else MapperI18n.text("%s modèles")) % thousands(results.size())
	shell.page_label.text = "%d / %d" % [page + 1, maxi(1, ceili(results.size() / float(PAGE_SIZE)))]
	if not catalogue_touched:
		catalogue_preparation.text = MapperI18n.text("Aperçus 3D prêts : %s sur %s") % [thousands(assets.index.size()), thousands(cat.total_models)]

func catalogue_icon(model: String) -> Texture2D:
	var path := assets.thumbnail_path(model)
	if not FileAccess.file_exists(path): return null
	var picture := Image.load_from_file(path)
	return ImageTexture.create_from_image(picture) if picture != null and not picture.is_empty() else null

func refresh_catalogue_icons() -> void:
	for i in catalogue.item_count:
		var model := str(catalogue.get_item_metadata(i))
		if pictures.has(model): continue
		var icon := catalogue_icon(model)
		if icon == null: continue
		pictures[model] = icon
		catalogue.set_item_icon(i, icon)

func select_catalogue_model(model: String) -> void:
	var entry: Dictionary = cat.by_name.get(model, {})
	if entry.is_empty(): return
	var custom := bool(entry.get("custom", false))
	search.text = "" if custom else model
	shell.select_category(int(entry.group_id))
	page = 0
	search_timer.stop()
	set_filter(0)
	for i in results.size():
		if results[i].name != model:
			continue
		page = i / PAGE_SIZE
		render_catalogue()
		var index := i % PAGE_SIZE
		catalogue.select(index)
		catalogue.ensure_current_is_visible()
		catalogue_selected(index)
		break

func catalogue_selected(index: int) -> void:
	chosen = str(catalogue.get_item_metadata(index))
	assets.pinned = [chosen]
	show_preview()
	assets.request(chosen)
	save_thumbnail(chosen)
	place_button.disabled = false

func show_preview() -> void:
	for c in preview_holder.get_children():
		preview_holder.remove_child(c)
		c.queue_free()
	preview_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	preview_angle = 0.0
	preview_title.text = chosen
	preview_title.tooltip_text = chosen
	shell.preview_card.visible = not chosen.is_empty()
	if chosen.is_empty(): return
	shell.favourite_button.icon = MapperIcons.make("star_full" if chosen in cat.favourites else "star", 18, MapperTheme.WARN)
	var meta = cat.by_name[chosen]
	if meta.get("custom", false): preview_title.text = MapperI18n.text(meta.label) if chosen == CustomProps.SAMPLE else meta.label
	var node = assets.instance(chosen)
	if node == null:
		var loading := MapperI18n.text("Chargement de l’aperçu…") if assets.index.has(chosen) else MapperI18n.text("Préparation de la géométrie…")
		preview_info.text = str(assets.failures.get(chosen, loading + "\n" + MapperI18n.group(str(meta.group))))
		return
	var box: AABB = assets.bounds.get(chosen, AABB(Vector3.ZERO, Vector3.ONE))
	preview_holder.add_child(node)
	preview_view.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	Studio.frame_model(preview_cam, node, box)
	preview_info.text = "%.2f × %.2f × %.2f m · %s\n%s" % [box.size.x, box.size.z, box.size.y, MapperI18n.model_type(meta.type), MapperI18n.group(meta.group)]

func _model_ready(model: String) -> void:
	if live_world != null:
		for edit in doc.world_edits.values():
			if edit.replacement == model:
				live_world.set_replacement(model, assets.scenes.get(model))
				break
	for o in doc.objects:
		if not o.has("block_size") and o.model == model and nodes.has(o.id): fill_visual(nodes[o.id], model)
	if chosen == model:
		show_preview()
		save_thumbnail(model)
	if placing and chosen == model: refresh_ghost()
	if doc.selection.size() == 1 and doc.get_object(doc.selection[0]).get("model") == model: refresh_selection()
	refresh_catalogue()
	refresh_selection()

func favourite_selected() -> void:
	if chosen.is_empty(): return
	cat.toggle_favourite(chosen)
	shell.favourite_button.icon = MapperIcons.make("star_full" if chosen in cat.favourites else "star", 18, MapperTheme.WARN)
	refresh_catalogue()

func start_place() -> void:
	if chosen.is_empty(): return
	if shell.pick_action.is_valid():
		shell.finish_pick()
		return
	begin_place()
	canvas.grab_focus()

func prepare_block(size: Vector3, caption: String) -> void:
	if world_tools.mode != 0: world_tools.set_mode(0)
	plot_tools.cancel()
	placing_block = size
	block_caption = caption
	placing = true
	set_mode("move")
	measure_mode = false
	refresh_ghost()
	canvas.grab_focus()
	status(MapperI18n.text("Bloc intérieur prêt. Cliquez dans la vue pour le placer · Maj+clic pour répéter"))

func block_visual(size: Vector3) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#c4b9a6")
	material.roughness = 0.85
	mesh.material = material
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position.y = size.y * 0.5
	return instance

func object_bounds(item: Dictionary) -> AABB:
	if item.has("block_size"):
		var size := MapperWorldEdit.vector(item.block_size)
		return AABB(Vector3(-size.x * 0.5, 0.0, -size.z * 0.5), size)
	return assets.bounds.get(item.model, AABB(Vector3(-0.5, 0, -0.5), Vector3.ONE))

func refresh_ghost() -> void:
	for child in ghost.get_children():
		ghost.remove_child(child)
		child.queue_free()
	var node: Node3D
	if placing_block != Vector3.ZERO:
		node = block_visual(placing_block)
	else:
		node = assets.instance(chosen)
	if node != null: ghost.add_child(node)
	ghost.visible = placing
	for mi in get_meshes(ghost): mi.transparency = 0.5

func get_meshes(node: Node) -> Array:
	var result = []
	if node is MeshInstance3D: result.append(node)
	for c in node.get_children(): result.append_array(get_meshes(c))
	return result

func refresh_objects() -> void:
	var keep = {}
	for o in doc.objects:
		keep[o.id] = true
		if nodes.has(o.id):
			var previous: Node3D = nodes[o.id]
			if previous.get_meta("model", "") != o.model or previous.get_meta("block_size", []) != o.get("block_size", []):
				previous.hide()
				previous.queue_free()
				nodes.erase(o.id)
		if not nodes.has(o.id):
			var holder = Node3D.new()
			holder.set_meta("model", o.model)
			holder.set_meta("block_size", o.get("block_size", []))
			holder.set_meta("id", o.id)
			objects_root.add_child(holder)
			nodes[o.id] = holder
			if o.has("block_size"):
				holder.add_child(block_visual(MapperWorldEdit.vector(o.block_size)))
				add_object_collider(holder, object_bounds(o), 3)
			else:
				fill_visual(holder, o.model)
				assets.request(o.model)
		var n = nodes[o.id]
		n.position = g2v(o.pos)
		# Game XY headings map to Godot rotation about the positive Y axis.
		n.basis = Doc.object_basis(o)
		n.visible = not o.hidden and bool(doc.world_layers.get(o.layer, true))
	for id in nodes.keys():
		if not keep.has(id):
			nodes[id].queue_free()
			nodes.erase(id)
	assets.pinned = [chosen]
	refresh_scene_list()
	refresh_selection()

func fill_visual(holder: Node3D, model: String) -> void:
	for c in holder.get_children():
		holder.remove_child(c)
		c.queue_free()
	var node = assets.instance(model)
	var box = AABB(Vector3(-0.5, 0, -0.5), Vector3.ONE)
	if node != null:
		holder.add_child(node)
		box = assets.bounds[model]
	else:
		var marker = MeshInstance3D.new()
		marker.mesh = box_lines(box)
		marker.material_override = line_material(Color("#d9a441"))
		holder.add_child(marker)
	add_object_collider(holder, box, 1)

func add_object_collider(holder: Node3D, box: AABB, layers: int) -> void:
	var body = StaticBody3D.new()
	body.collision_layer = layers
	body.collision_mask = 0
	body.set_meta("id", str(holder.get_meta("id")))
	var shape = CollisionShape3D.new()
	var collision = BoxShape3D.new()
	collision.size = box.size.max(Vector3(0.05, 0.05, 0.05))
	shape.shape = collision
	shape.position = box.get_center()
	body.add_child(shape)
	holder.add_child(body)

func refresh_scene_list() -> void:
	var query := scene_filter.text.strip_edges().to_lower()
	var shown := []
	var signature := [query, doc.world_layers.duplicate()]
	for o in doc.objects:
		if not query.is_empty() and not (str(o.model) + " " + str(o.layer)).to_lower().contains(query): continue
		shown.append(o)
		signature.append([o.id, o.model, o.layer, o.type, o.locked, o.hidden, o.enabled])
	if signature != scene_signature:
		scene_signature = signature
		build_scene_rows(shown)
	select_scene_rows()

func scene_selected(_item: TreeItem, _column: int, _selected: bool) -> void:
	if scene_sync or scene_waiting: return
	scene_waiting = true
	read_scene_selection.call_deferred()

func refresh_selection() -> void:
	sync_lock = true
	var single = doc.selection.size() == 1
	var o = doc.get_object(str(doc.selection[0])) if single else {}
	var meta: Dictionary = cat.by_name.get(o.get("model", ""), {})
	var custom := bool(meta.get("custom", false))
	property_title.text = str(o.get("model", MapperI18n.text("%d objets sélectionnés") % doc.selection.size()))
	property_title.tooltip_text = property_title.text
	shell.property_subtitle.text = "%s · %s" % [MapperI18n.model_type(o.type), MapperI18n.group(str(meta.get("group", MapperI18n.text("Bloc intérieur"))))] if single and not o.is_empty() else ""
	shell.property_subtitle.visible = not shell.property_subtitle.text.is_empty()
	if custom: property_title.text = MapperI18n.text(meta.label) if o.get("model") == CustomProps.SAMPLE else meta.label
	duplicate_prop_button.disabled = doc.selection.is_empty()
	for i in fields.size():
		fields[i].editable = single and not o.get("locked", false)
		if single: fields[i].set_value_no_signal(float(o.pos[i]) if i < 3 else float(o.rot))
	layer_edit.editable = single
	layer_edit.text = str(o.get("layer", ""))
	lock_check.set_pressed_no_signal(bool(o.get("locked", false)))
	hide_check.set_pressed_no_signal(bool(o.get("hidden", false)))
	export_check.set_pressed_no_signal(bool(o.get("enabled", true)))
	export_check.disabled = single and o.has("block_size")
	export_check.visible = not custom
	type_opt.disabled = not single or o.has("block_size") or custom
	if single and not o.has("block_size"): type_opt.select(["object", "vehicle", "ped"].find(o.type))
	size_panel.visible = custom
	if custom: refresh_prop_size(o)
	gizmo.active = not doc.selection.is_empty() and world_tools.mode == 0
	gizmo.mode = transform_mode
	if not doc.selection.is_empty():
		var centre = Vector3.ZERO
		var count = 0
		for id in doc.selection:
			var item = doc.get_object(id)
			if not item.is_empty(): centre += g2v(item.pos); count += 1
		if count > 0: gizmo.point = centre / count
	outline.visible = single and nodes.has(o.get("id", "")) and world_tools.mode == 0
	if outline.visible:
		var box := object_bounds(o)
		outline.mesh = box_lines(box.grow(0.03))
		outline.transform = nodes[o.id].transform
	sync_lock = false
	shell.sync()

func refresh_prop_size(item: Dictionary) -> void:
	var factor := Doc.size_factor(item)
	size_input.set_value_no_signal(factor * 100.0)
	size_input.editable = not item.locked
	size_reset.disabled = item.locked or is_equal_approx(factor, 1.0)
	prop_collision_check.set_pressed_no_signal(item.get("prop_collision", true))
	prop_damageable_check.set_pressed_no_signal(item.get("prop_damageable", false))
	prop_collision_check.disabled = item.locked
	prop_damageable_check.disabled = item.locked
	var size: Vector3 = object_bounds(item).size * factor
	size_dimensions.text = MapperI18n.text("%.2f × %.2f × %.2f m  ·  L × P × H") % [size.x, size.z, size.y] if assets.bounds.has(item.model) else MapperI18n.text("Mesure du modèle en cours…")
	size_trial.visible = item.model == CustomProps.SAMPLE
	var available := CustomProps.trial_available(MapperPaths.root())
	size_trial.disabled = not available or not prop_trial.is_empty() or item.has("visual_basis")
	size_trial.tooltip_text = MapperI18n.text("Lance VODKA avec la caisse et sa collision à cette taille") if available else MapperI18n.text("Un bac d’essai Kenney local et VODKA sont requis")
	if not size_trial.visible: size_dimensions.text += MapperI18n.text("\nAperçu éditeur · ressource de jeu à préparer")

func change_prop_size(percent: float) -> void:
	if sync_lock or doc.selection.size() != 1: return
	var item := doc.get_object(str(doc.selection[0]))
	var factor := percent / 100.0
	if not item.get("custom", false) or item.locked or not Doc.valid_size_factor(factor) or is_equal_approx(Doc.size_factor(item), factor): return
	doc.checkpoint()
	if is_equal_approx(factor, 1.0): item.erase("size_factor")
	else: item.size_factor = factor
	refresh_objects()

func change_prop_game_flag(enabled: bool, key: String, default: bool) -> void:
	if sync_lock or doc.selection.size() != 1: return
	var item := doc.get_object(str(doc.selection[0]))
	if not item.get("custom", false) or item.locked or item.get(key, default) == enabled: return
	doc.checkpoint()
	if enabled == default: item.erase(key)
	else: item[key] = enabled
	refresh_objects()

func start_prop_trial() -> void:
	if not prop_trial.is_empty() or doc.selection.size() != 1: return
	var item := doc.get_object(str(doc.selection[0]))
	if item.get("model") != CustomProps.SAMPLE or item.has("visual_basis"): return
	var started := CustomProps.launch_trial(MapperPaths.root(), MapperPaths.game(), item)
	if started.has("error"):
		show_export_result(MapperI18n.text("Essai Kenney indisponible"), started.error)
		return
	prop_trial = started
	refresh_selection()
	status(MapperI18n.text("Préparation de la caisse Kenney et de sa collision…"))
	var report := str(started.path) + "/result.json"
	while not shutting_down and not FileAccess.file_exists(report) and OS.is_process_running(started.pid):
		await get_tree().create_timer(0.25).timeout
	prop_trial = {}
	if shutting_down: return
	refresh_selection()
	var result = JSON.parse_string(FileAccess.get_file_as_string(report)) if FileAccess.file_exists(report) else null
	if result is Dictionary and result.get("ok", false):
		status(MapperI18n.text("VODKA lancé · la caisse sera chargée près du point de placement en mode Histoire."))
	else:
		var message := str(result.get("error", MapperI18n.text("La préparation s’est arrêtée."))) if result is Dictionary else MapperI18n.text("La préparation s’est arrêtée.")
		show_export_result(MapperI18n.text("Essai Kenney indisponible"), message + "\n" + str(started.path) + "/preparation.log")

func property_changed(value: float, axis: int) -> void:
	if sync_lock or doc.selection.size() != 1: return
	var o = doc.get_object(doc.selection[0])
	if o.is_empty() or o.locked: return
	doc.checkpoint()
	if axis < 3: o.pos[axis] = value
	else: o.rot = fposmod(value, 360)
	refresh_objects()

func toggle_flag(value: bool, key: String) -> void:
	if sync_lock or doc.selection.is_empty(): return
	doc.checkpoint()
	for id in doc.selection:
		var o = doc.get_object(id)
		if not o.is_empty() and (key != "enabled" or not o.has("block_size")): o[key] = value
	refresh_objects()

func set_layer(text: String) -> void:
	if doc.selection.is_empty(): return
	doc.checkpoint()
	for id in doc.selection: doc.get_object(id).layer = text.strip_edges()
	refresh_objects()

func change_type(index: int) -> void:
	if sync_lock or doc.selection.size() != 1: return
	var item := doc.get_object(doc.selection[0])
	if item.has("block_size"): return
	doc.checkpoint()
	item.type = ["object", "vehicle", "ped"][index]
	refresh_objects()

func set_mode(mode: String) -> void:
	finish_drag()
	transform_mode = mode
	mode_move.button_pressed = mode == "move"
	mode_rotate.button_pressed = mode == "rotate"
	refresh_selection()

func pick_object(mouse: Vector2) -> String:
	var from = cam.project_ray_origin(mouse)
	var ray = cam.project_ray_normal(mouse)
	# Exclude hidden and locked bodies so they cannot occlude selectable objects.
	var query = PhysicsRayQueryParameters3D.create(from, from + ray * 40000, 1)
	var excluded: Array[RID] = []
	for o in doc.objects:
		if o.hidden or o.locked or not nodes[o.id].visible:
			for child in nodes[o.id].get_children():
				if child is StaticBody3D: excluded.append(child.get_rid())
	query.exclude = excluded
	var hit = cam.get_world_3d().direct_space_state.intersect_ray(query)
	return str(hit.collider.get_meta("id", "")) if not hit.is_empty() else ""

func surface_point(mouse: Vector2) -> Vector3:
	var from = cam.project_ray_origin(mouse)
	var dir = cam.project_ray_normal(mouse)
	var hit = world.pick_surface(from, dir)
	if hit != null: return hit
	var point = Plane(Vector3.UP, plane_height).intersects_ray(from, dir)
	if point != null: return point
	return from + dir * 30

func apply_wheel(event: InputEventMouseButton) -> void:
	var direction := 1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
	var ticks := direction * (minf(absf(event.factor), 2.0) if event.factor != 0.0 else 1.0)
	var surface = null
	if not cam.looking:
		var forward = -cam.global_basis.z
		surface = world.pick_surface(cam.position, forward, 2000.0)
		if surface == null and cam.position.y > plane_height:
			surface = Plane(Vector3.UP, plane_height).intersects_ray(cam.position, forward)
	if world_tools.mode == 3 and event.ctrl_pressed and not cam.looking:
		terrain_tools.resize_brush(signf(ticks))
		return
	cam.wheel(ticks, event.shift_pressed, event.ctrl_pressed, surface)
	if cam.looking: speed_spin.set_value_no_signal(cam.speed)

func canvas_input(ev: InputEvent) -> void:
	if modal_open or shutting_down: return
	if ev is InputEventMouseButton:
		if ev.pressed: canvas.grab_focus()
		if ev.button_index == MOUSE_BUTTON_RIGHT:
			if ev.pressed:
				finish_drag()
				cam.looking = true
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			else: cam.stop()
			canvas.accept_event()
			return
		if ev.button_index == MOUSE_BUTTON_MIDDLE:
			cam.panning = ev.pressed
			canvas.accept_event()
			return
		if ev.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and ev.pressed:
			apply_wheel(ev)
			canvas.accept_event()
			return
		if ev.button_index != MOUSE_BUTTON_LEFT: return
		if not ev.pressed:
			cam.orbiting = false
			finish_drag()
			return
		if ev.alt_pressed:
			cam.orbiting = true
			return
		if plot_tools.framing:
			plot_tools.click(ev.position)
			canvas.accept_event()
			return
		if world_tools.mode == 3:
			terrain_tools.begin(ev.position, ev.ctrl_pressed)
			canvas.accept_event()
			return
		if measure_mode:
			var point = surface_point(ev.position)
			if measure_first == null:
				measure_first = point
				status(MapperI18n.text("Mesure : cliquez le second point"))
			else:
				status(MapperI18n.text("Distance : %.3f m") % measure_first.distance_to(point))
				var line = make_lines(PackedVector3Array([measure_first, point]), Color("#eac16e"))
				world_root.add_child(line)
				measure_first = null
				measure_mode = false
			return
		if placing:
			place_at(ev.position, ev.shift_pressed)
			return
		if world_tools.mode != 0:
			world_tools.click(ev.position, ev.ctrl_pressed)
			canvas.accept_event()
			return
		var axis = gizmo.hit_test(ev.position)
		if axis >= 0:
			var can_edit = false
			for id in doc.selection:
				if not doc.get_object(id).locked: can_edit = true
			if can_edit:
				doc.checkpoint()
				drag_origins.clear()
				for id in doc.selection: drag_origins[id] = doc.get_object(id).duplicate(true)
				gizmo.begin(axis, ev.position)
			return
		var id = pick_object(ev.position)
		if not ev.ctrl_pressed: doc.selection.clear()
		if not id.is_empty():
			if id in doc.selection: doc.selection.erase(id)
			else: doc.selection.append(id)
		refresh_scene_list()
		refresh_selection()
	if ev is InputEventMouseMotion:
		if cam.panning: cam.pan_by(ev.relative)
		elif cam.orbiting: cam.rotate_by(ev.relative)
		elif gizmo.drag_axis >= 0: update_drag(ev.position)
		elif plot_tools.framing: plot_tools.hover(ev.position)
		elif world_tools.mode == 3: terrain_tools.hover(ev.position)
		elif placing:
			ghost.position = placement_point(ev.position)

func update_drag(mouse: Vector2) -> void:
	var rotating := gizmo.drag_axis == 3
	var angle := gizmo.angle(mouse, 15.0 if snap_check.button_pressed else 0.0) if rotating else 0.0
	var offset := Vector3.ZERO if rotating else gizmo.delta(mouse, snap_size.value if snap_check.button_pressed else 0.0)
	for id in drag_origins:
		var o = doc.get_object(id)
		if o.is_empty() or o.locked: continue
		var base = drag_origins[id]
		if rotating:
			o.rot = fposmod(float(base.rot) - angle, 360)
		else:
			o.pos = v2g(g2v(base.pos) + offset)
		nodes[id].position = g2v(o.pos)
		nodes[id].basis = Doc.object_basis(o)
	if not rotating: gizmo.point = gizmo.drag_point + offset
	outline.visible = false

func finish_drag() -> void:
	if gizmo.drag_axis < 0: return
	gizmo.drag_axis = -1
	gizmo.drag_fine = false
	drag_origins.clear()
	refresh_objects()

func _input(ev: InputEvent) -> void:
	if cam == null or shutting_down: return
	if ev is InputEventKey:
		if ev.pressed and not ev.echo and shell.handle_key(ev):
			get_viewport().set_input_as_handled()
			return
		if modal_open: return
		cam.handle_key(ev)
	if cam.looking and not modal_open and ev is InputEventMouseButton and ev.pressed:
		if ev.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			apply_wheel(ev)
			get_viewport().set_input_as_handled()
			return
	if cam.looking and ev is InputEventMouseMotion:
		cam.rotate_by(ev.relative)
		get_viewport().set_input_as_handled()
	elif gizmo.drag_axis >= 0 and not modal_open and ev is InputEventMouseMotion:
		update_drag(canvas.get_global_transform_with_canvas().affine_inverse() * ev.position)
		get_viewport().set_input_as_handled()
	if ev is InputEventMouseButton and not ev.pressed:
		if ev.button_index == MOUSE_BUTTON_RIGHT: cam.stop()
		if ev.button_index == MOUSE_BUTTON_MIDDLE: cam.panning = false
		if ev.button_index == MOUSE_BUTTON_LEFT:
			terrain_tools.drawing = false
			cam.orbiting = false
			finish_drag()
	if ev is InputEventKey and ev.pressed and not ev.echo:
		var focus := get_viewport().gui_get_focus_owner()
		if ev.keycode == KEY_ESCAPE:
			cam.stop()
			placing = false
			measure_mode = false
			ghost.visible = false
			plot_tools.cancel()
			if world_tools.mode != 0: world_tools.set_mode(0)
		if ev.ctrl_pressed:
			if focus is LineEdit or focus is TextEdit: return
			match ev.keycode:
				KEY_S:
					if ev.shift_pressed: save_as()
					else: save_project()
				KEY_O: file_dialog(false)
				KEY_Z: undo()
				KEY_Y: redo()
				KEY_D: duplicate_selection()
				KEY_A: select_all()
				KEY_F:
					shell.go("build")
					shell.show_drawer(true)
					search.grab_focus()
					search.select_all()
			return
		if ev.keycode == KEY_R and not ev.alt_pressed and not ev.meta_pressed and not modal_open \
				and not cam.looking and not (focus is LineEdit or focus is TextEdit):
			set_mode("move" if transform_mode == "rotate" else "rotate")
			get_viewport().set_input_as_handled()
			return
		if canvas.has_focus() and not cam.looking:
			match ev.keycode:
				KEY_DELETE: delete_selection()
				KEY_F: focus_selection()
				KEY_W: set_mode("move")
				KEY_G: grid_check.button_pressed = not grid_check.button_pressed
				KEY_TAB:
					shell.toggle_panels()
					get_viewport().set_input_as_handled()
				KEY_M: world_tools.set_mode(0 if world_tools.mode != 0 else 1)
				KEY_K: world_tools.set_mode(2)
				KEY_T: shell.go("build" if world_tools.mode == 3 else "terrain")

func _process(dt: float) -> void:
	if cam == null or shutting_down: return
	world_tools.tick(dt)
	terrain_tools.tick()
	shell.tick(dt)
	cam.enabled = false # Movement is deliberately gated by held right mouse, never by text-entry focus.
	if preview_holder.get_child_count() > 0:
		preview_angle += dt * 0.25
		preview_holder.rotation.y = preview_angle
	refresh_grid()
	dirty_timer += dt
	stats_timer += dt
	if dirty_timer > 30:
		dirty_timer = 0
		if doc.dirty and "--test-mode" not in OS.get_cmdline_user_args():
			var err = Doc.write_atomic(MapperPaths.cache() + "/autosave.json", doc.project_json(camera_data()))
			if err != OK: status(MapperI18n.text("Échec de l’autosauvegarde : ") + error_string(err))
	if stats_timer > 0.5:
		stats_timer = 0
		poll_region()
		if assets.thumbnails_updating(): refresh_catalogue_icons()
		var name: String = (doc.path.get_file().get_basename() if not doc.path.is_empty() else MapperI18n.text("Nouveau projet")) + (" •" if doc.dirty else "")
		shell.project_menu.text = name
		shell.project_menu.tooltip_text = (doc.path if not doc.path.is_empty() else MapperI18n.text("Projet pas encore enregistré")) + ("\n" + MapperI18n.text("Modifications non enregistrées") if doc.dirty else "")
		get_window().title = name + " — GTA6 Mapper " + str(ProjectSettings.get_setting("application/config/version"))
		var gp = v2g(cam.position)
		shell.coordinates.text = "%.0f   %.0f   %.0f" % [gp[0], gp[1], gp[2]]
		metrics_label.text = MapperI18n.text("%d objets · %d sélectionnés · %d i/s") % [doc.objects.size(), doc.selection.size(), Engine.get_frames_per_second()]
		metrics_label.tooltip_text = MapperI18n.text("Mémoire : %.0f Mio") % (OS.get_static_memory_usage() / 1048576.0)
		map_label.text = world.status() + (" · " + live_world.status() if live_world != null else "")
		map_label.tooltip_text = map_label.text
		if shell.home.visible(): shell.home.sync()
		if map_process >= 0 and not OS.is_process_running(map_process):
			map_process = -1
			var result = JSON.parse_string(FileAccess.get_file_as_string(map_result_path)) if FileAccess.file_exists(map_result_path) else null
			world._ready()
			world.refresh()
			if result is Dictionary and not result.get("ok", false):
				status(str(result.get("error", MapperI18n.text("La préparation de la carte a échoué."))))
			elif result is Dictionary and world.ready_manifest:
				if live_world != null: live_world.start_provider()
				status(MapperI18n.text("Préparation de la carte terminée"))
			else:
				status(MapperI18n.text("La préparation a échoué. Vérifie le chemin de Python 3 dans les Paramètres."))


func selected_editable() -> Array:
	var result = []
	for id in doc.selection:
		var o = doc.get_object(id)
		if not o.is_empty() and not o.locked: result.append(o)
	return result

func duplicate_selection() -> void:
	if world_tools.mode != 0:
		world_tools.duplicate_selected()
		return
	var objects := []
	for id in doc.selection:
		var item: Dictionary = doc.get_object(id)
		if not item.is_empty(): objects.append(item)
	if objects.is_empty(): return
	doc.checkpoint()
	var ids = []
	for o in objects:
		var copy = o.duplicate(true)
		copy.id = unique_id()
		copy.locked = false
		copy.pos[0] = float(copy.pos[0]) + maxf(snap_size.value, 1)
		doc.objects.append(copy)
		ids.append(copy.id)
	doc.selection = ids
	refresh_objects()
	status(MapperI18n.text("%d copie(s) créée(s) · Ctrl+Z pour annuler") % ids.size())

func unique_id() -> String:
	var id = "o" + str(doc.seq)
	doc.seq += 1
	while not doc.get_object(id).is_empty():
		id = "o" + str(doc.seq)
		doc.seq += 1
	return id

func delete_selection() -> void:
	if world_tools.mode != 0:
		world_tools.remove_selected()
		return
	var objects = selected_editable()
	if objects.is_empty(): return
	doc.checkpoint()
	for o in objects: doc.objects.erase(o)
	doc.selection.clear()
	refresh_objects()

func select_all() -> void:
	doc.selection.clear()
	for o in doc.objects:
		if not o.hidden: doc.selection.append(o.id)
	refresh_scene_list()
	refresh_selection()

func undo() -> void:
	if doc.undo():
		refresh_objects()
		world_tools.sync()
		status(MapperI18n.text("Modification annulée"))

func redo() -> void:
	if doc.redo():
		refresh_objects()
		world_tools.sync()
		status(MapperI18n.text("Modification rétablie"))

func align_selection(axis: int) -> void:
	var objects = selected_editable()
	if objects.size() < 2: return
	doc.checkpoint()
	var value = objects[0].pos[axis]
	for o in objects: o.pos[axis] = value
	refresh_objects()

func ground_selection() -> void:
	var objects = selected_editable()
	if objects.is_empty(): return
	doc.checkpoint()
	var hits = 0
	for o in objects:
		var p = g2v(o.pos)
		var ignored: Array[RID] = []
		for child in nodes[o.id].get_children():
			if child is StaticBody3D: ignored.append(child.get_rid())
		var hit = world.pick_surface(Vector3(p.x, 10000, p.z), Vector3.DOWN, 40000, ignored)
		if hit != null:
			var model_bounds := object_bounds(o)
			o.pos[2] = hit.y - model_bounds.position.y
			hits += 1
	refresh_objects()
	status(MapperI18n.text("%d / %d objets plaqués sur la géométrie lointaine") % [hits, objects.size()])

func focus_selection() -> void:
	if world_tools.mode == 3:
		terrain_tools.frame()
		return
	if world_tools.mode != 0:
		world_tools.focus()
		return
	if doc.selection.is_empty(): return
	var box = AABB()
	var first = true
	for id in doc.selection:
		var o = doc.get_object(id)
		if o.is_empty() or not nodes.has(id): continue
		var b := object_bounds(o)
		b = nodes[id].transform * b
		box = b if first else box.merge(b)
		first = false
	if first: return
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.focus_point(box.get_center(), maxf(box.size.length() * 1.8, 6))
	world.refresh()
	canvas.grab_focus()

func top_view() -> void:
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	var target = gizmo.point if not doc.selection.is_empty() else cam.target
	cam.jump(target + Vector3(0, maxf(cam.orbit_distance, 50), 0.01), target)
	view_label.text = MapperI18n.text("Vue de dessus")
	canvas.grab_focus()

func perspective() -> void:
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.jump(cam.target + Vector3(40, 30, 40), cam.target)
	view_label.text = "Perspective"
	canvas.grab_focus()

func test_zone() -> void:
	cam.jump(Vector3(-1105, 20, 1705), Vector3(-1120, 4, 1730))
	world.refresh()
	canvas.grab_focus()

func overview() -> void:
	world.radius = 15000
	cam.jump(Vector3(-1200, 11000, 11500), Vector3(-1200, 0, 0))
	world.refresh()
	status(MapperI18n.text("Vue d’ensemble · carte lointaine · chargement limité au budget mémoire"))
	canvas.grab_focus()

func camera_data() -> Dictionary:
	return {"pos": v2g(cam.position), "target": v2g(cam.target), "speed": cam.speed}

func save_project() -> void:
	if doc.path.is_empty(): save_as(); return
	var err = Doc.write_atomic(doc.path, doc.project_json(camera_data()))
	if err != OK: status(MapperI18n.text("Échec sauvegarde : ") + error_string(err)); return
	doc.dirty = false
	shell.home.remember(doc.path)
	shell.home.capture(doc.path)
	status(MapperI18n.text("Projet enregistré : ") + doc.path)

func save_as() -> void:
	file_dialog(true)

func file_dialog(save: bool, placements := false) -> void:
	cam.stop()
	var dialog = FileDialog.new()
	dialog.title = MapperI18n.text("Enregistrer le projet") if save else MapperI18n.text("Ouvrir un projet ou des placements")
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = false
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE if save else FileDialog.FILE_MODE_OPEN_FILE
	dialog.add_filter("*.json", MapperI18n.text("Projet / placements JSON"))
	if not save: dialog.add_filter("*.txt", MapperI18n.text("Placements MapLoader"))
	var dest = MapperPaths.root() + "/projects"
	DirAccess.make_dir_recursive_absolute(dest)
	dialog.current_dir = dest
	if save: dialog.current_file = "nouvelle_map.json"
	dialog.file_selected.connect(func(file):
		if save:
			doc.path = file
			save_project()
		else:
			if doc.dirty: confirm_discard(func(): open_file(file))
			else: open_file(file)
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	ui.add_child(dialog)
	dialog.popup_centered_ratio(0.7)

func open_file(file: String) -> bool:
	if not FileAccess.file_exists(file):
		status(MapperI18n.text("Fichier absent : ") + file)
		return false
	var text = FileAccess.get_file_as_string(file)
	var previous = doc.snapshot()
	if not doc.load_text(text, cat.by_name):
		status(MapperI18n.text("Import refusé : ") + doc.error)
		return false
	doc.undo_stack.append(previous)
	doc.redo_stack.clear()
	doc.path = file if file.ends_with(".json") and not file.ends_with("autosave.json") else ""
	doc.dirty = false
	var j = JSON.parse_string(text) if text.strip_edges().begins_with("{") else null
	if j is Dictionary and j.get("camera") is Dictionary:
		var c = j.camera
		if c.get("pos") is Array and c.get("target") is Array and c.pos.size() == 3 and c.target.size() == 3:
			cam.jump(g2v(c.pos), g2v(c.target))
	else:
		doc.selection.clear()
		for o in doc.objects: doc.selection.append(o.id)
		focus_selection()
		doc.selection.clear()
	refresh_objects()
	world_tools.reset_selection()
	world_tools.sync()
	if not doc.path.is_empty(): shell.home.remember(doc.path)
	if shell.home.visible(): shell.home.close()
	status(MapperI18n.text("Projet ouvert : %d objets, %d modifications du monde") % [doc.objects.size(), doc.world_edits.size()])
	return true

func choose_export_folder() -> void:
	if facade_worker != null:
		status(MapperI18n.text("Un export est déjà en cours."))
		return
	cam.stop()
	var dialog := FileDialog.new()
	dialog.title = MapperI18n.text("Choisir le dossier d’export")
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	dialog.use_native_dialog = true
	dialog.current_dir = doc.path.get_base_dir() if not doc.path.is_empty() else MapperPaths.root()
	dialog.dir_selected.connect(func(folder: String):
		dialog.hide()
		dialog.queue_free()
		export_game(folder)
	)
	dialog.canceled.connect(dialog.queue_free)
	ui.add_child(dialog)
	dialog.popup_centered_ratio(0.7)

func export_game(destination: String = "") -> void:
	if facade_worker != null:
		status(MapperI18n.text("Un export est déjà en cours."))
		return
	var workspace := MapperPaths.root()
	var portable := not destination.is_empty()
	var has_custom: bool = not doc.terrain.tiles.is_empty() or doc.objects.any(func(item): return item.get("enabled", true) and item.get("custom", false))
	if not portable and not has_custom and FacadeExport.pending(workspace):
		var ready := make_dialog(MapperI18n.text("Installer l’export Tequesta"))
		ready.dialog_text = MapperI18n.text("Le paquet Tequesta a été vérifié. Publie-le, puis relance le jeu pour l’appliquer.")
		ready.get_ok_button().text = MapperI18n.text("Installer")
		ready.add_cancel_button(MapperI18n.text("Annuler"))
		ready.canceled.connect(ready.queue_free)
		ready.confirmed.connect(start_facade_export.bind(PackedStringArray(), 0, {}, "", ""))
		ready.popup_centered()
		return
	if plot_tools.worker != null:
		status(MapperI18n.text("L’analyse de la parcelle est en cours."))
		return
	var has_plot := not doc.enabled_plots().is_empty()
	if has_plot:
		var plot_problem := MapperPlotExport.prerequisites(workspace, MapperPaths.game())
		if not plot_problem.is_empty():
			show_export_result(MapperI18n.text("Export refusé"), MapperI18n.text("Une parcelle est à vider. ") + plot_problem)
			return
	var batch := FacadeExport.collect(doc)
	if not str(batch.error).is_empty():
		show_export_result(MapperI18n.text("Export refusé"), batch.error)
		return
	if int(batch.count) > 0:
		var prerequisite := FacadeExport.prerequisites(workspace, MapperPaths.game())
		if not prerequisite.is_empty():
			show_export_result(MapperI18n.text("Export refusé"), prerequisite)
			return
	var out := workspace + "/mods/CustomMap"
	var nearby := live_world.export_records() if live_world != null else {}
	var data := MapperRuntimeExport.build(doc, cat.by_name, nearby, batch.ids, true)
	if not str(data.error).is_empty():
		show_export_result(MapperI18n.text("Export refusé"), str(data.error))
		return
	data.plan = MapperPlotExport.build_plan(doc, data, assets.bounds)
	data.server = MapperPaths.server()
	data.project_id = doc.project_id
	var prop_count: int = data.props.size()
	if prop_count > 0 or int(batch.count) > 0 or has_plot:
		var folder := destination if portable else workspace + "/exports"
		if DirAccess.make_dir_recursive_absolute(folder) != OK:
			show_export_result(MapperI18n.text("Export refusé"), MapperI18n.text("Impossible de créer le dossier d’export."))
			return
		var dialog := make_dialog(MapperI18n.text("Exporter le mapping et ses ressources"))
		var details := MapperI18n.text("%d placements natifs · %d props personnalisés · %d ouvertures") % [data.placements.size(), prop_count, batch.count]
		details += plan_summary(data.plan) + export_warnings(data)
		if not data.skipped.is_empty(): details += MapperI18n.text("\n\nÉléments réservés au projet\n") + "\n".join(data.skipped)
		dialog.get_ok_button().text = MapperI18n.text("Exporter")
		dialog.add_cancel_button(MapperI18n.text("Annuler"))
		dialog.canceled.connect(dialog.queue_free)
		var project_name: String = doc.path.get_file().get_basename()
		if batch.rows.is_empty():
			dialog.dialog_autowrap = true
			dialog.dialog_text = details + ("\n" + MapperI18n.text("Les props sont streamés avec les archives de jeu déjà installées.") if prop_count > 0 else "")
			dialog.confirmed.connect(start_folder_export.bind(folder, batch.rows, data.duplicate(true), project_name, not portable))
		else:
			var content := VBoxContainer.new()
			var summary := Label.new()
			summary.text = details
			summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			content.add_child(summary)
			var streaming := CheckBox.new()
			streaming.text = MapperI18n.text("Streamer les façades (expérimental)")
			if has_plot or not doc.terrain.tiles.is_empty():
				streaming.button_pressed = true
				streaming.disabled = true
				streaming.tooltip_text = MapperI18n.text("Obligatoire quand une parcelle est à vider.") if has_plot else MapperI18n.text("Le terrain exige un export en streaming. Sépare les façades ou choisis un profil compatible.")
			content.add_child(streaming)
			var storage := Label.new()
			storage.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			content.add_child(storage)
			var update_storage := func(enabled: bool):
				storage.text = (MapperI18n.text("Profil VODKA Xbox Series 1.0.2.1. Le jeu utilise les archives déjà installées.")
					if enabled else MapperI18n.text("Le premier lancement prépare une copie de ressources d’environ 75 Gio."))
			streaming.toggled.connect(update_storage)
			update_storage.call(streaming.button_pressed)
			dialog.add_child(content)
			var export_data := data.duplicate(true)
			dialog.confirmed.connect(func(): start_folder_export(folder, batch.rows, export_data, project_name, not portable, streaming.button_pressed))
		dialog.popup_centered(Vector2i(610, 245))
		return
	var empty_export: bool = int(data.count) == 0 and int(batch.count) == 0 and (not portable or data.plan.rows.is_empty())
	var current := workspace.path_join(FolderExport.CURRENT)
	var active_resources := FileAccess.file_exists(current) and FileAccess.get_file_as_string(current).strip_edges() != "placements"
	var remove_facades := not portable and (FacadeExport.active(workspace) or active_resources)
	if not portable and empty_export and not remove_facades and not FileAccess.file_exists(out + "/" + MapperRuntimeExport.FILE) and not FileAccess.file_exists(out + "/placements.txt"):
		status(MapperI18n.text("Aucune opération compatible à exporter."))
		if data.skipped.is_empty(): return
	var confirm := make_dialog(MapperI18n.text("Exporter vers un dossier") if portable else MapperI18n.text("Exporter le mapping en jeu"))
	confirm.dialog_text = MapperI18n.text("%d ajouts · %d masquages · %d remplacements ou déplacements") % [data.placements.size(), data.masks, data.swaps]
	if portable and empty_export:
		confirm.dialog_text = MapperI18n.text("Aucun placement ni ouverture compatible à exporter.")
	elif portable:
		confirm.dialog_text += MapperI18n.text("\nLe paquet sera créé dans un nouveau sous-dossier de\n") + destination
	else:
		confirm.dialog_text += MapperI18n.text("\nLe MapLoader v6 applique les opérations près du joueur. F7 permet de désactiver ou réactiver la carte exportée.")
	if empty_export and not portable:
		confirm.dialog_text += MapperI18n.text("\nCet export vide retire la carte actuellement exportée.")
	elif remove_facades:
		confirm.dialog_text += MapperI18n.text("\nLe paquet d’ouvertures du précédent export sera désactivé.")
	confirm.dialog_autowrap = true
	if portable: confirm.dialog_text += plan_summary(data.plan)
	elif not data.plan.rows.is_empty():
		confirm.dialog_text += MapperI18n.text("\nCet export rapide ne corrige pas l’occlusion du jeu. Utilise Exporter > « Partager un dossier » pour l’inclure.")
	confirm.dialog_text += export_warnings(data)
	if not data.skipped.is_empty():
		confirm.dialog_text += MapperI18n.text("\n\n%d élément(s) restent dans le projet JSON.") % data.skipped.size()
		for i in mini(9, data.skipped.size()):
			confirm.dialog_text += "\n• " + data.skipped[i]
		if data.skipped.size() > 9:
			confirm.dialog_text += MapperI18n.text("\n• %d autre(s) élément(s)") % (data.skipped.size() - 9)
	if portable and empty_export:
		confirm.get_ok_button().text = MapperI18n.text("Fermer")
		confirm.popup_centered(Vector2i(610, 230))
		return
	confirm.get_ok_button().text = MapperI18n.text("Retirer la carte exportée") if empty_export else MapperI18n.text("Exporter")
	confirm.add_cancel_button(MapperI18n.text("Annuler"))
	confirm.canceled.connect(confirm.queue_free)
	if portable:
		confirm.confirmed.connect(start_folder_export.bind(destination, batch.rows, data.duplicate(true), doc.path.get_file().get_basename()))
	else:
		confirm.confirmed.connect(func(): export_placements(data, out, remove_facades))
	confirm.popup_centered(Vector2i(610, 300))

func plan_summary(plan: Dictionary) -> String:
	var text := ""
	if int(plan.plots) > 0: text += MapperI18n.text("\n%d parcelle(s) à vider dans les fichiers du jeu.") % plan.plots
	if int(plan.deletions) + int(plan.volumes) > 0:
		text += MapperI18n.text("\nOcclusion corrigée automatiquement autour de %d objet(s) ajouté(s) et %d objet(s) d’origine retiré(s).") % [plan.volumes, plan.deletions]
	if int(plan.unknown) > 0:
		text += MapperI18n.text("\n%d objet(s) ajouté(s) sans dimensions connues : leur occlusion ne sera pas corrigée. Attends leur aperçu 3D, puis exporte.") % plan.unknown
	return text

func export_warnings(data: Dictionary) -> String:
	if data.warnings.is_empty(): return ""
	return MapperI18n.text("\n\nÀ savoir avant d’exporter") + "\n• " + "\n• ".join(data.warnings)

func start_folder_export(destination: String, rows: PackedStringArray, data: Dictionary, project_name: String, activate_locally := false, stream_facades := false) -> void:
	if facade_worker != null: return
	facade_worker = Thread.new()
	var started := facade_worker.start(FolderExport.run.bind(MapperPaths.root(), MapperPaths.game(), destination, project_name, rows, data, stream_facades))
	if started != OK:
		facade_worker = null
		show_export_result(MapperI18n.text("Export refusé"), error_string(started))
		return
	status(MapperI18n.text("Préparation du dossier de mapping…"))
	await get_tree().process_frame
	while facade_worker.is_alive(): await get_tree().process_frame
	var result: Dictionary = facade_worker.wait_to_finish()
	facade_worker = null
	if not str(result.error).is_empty():
		show_export_result(MapperI18n.text("Export vers le dossier refusé"), result.error)
		return
	if activate_locally:
		var active := MapperDocument.write_atomic(MapperPaths.root().path_join(FolderExport.CURRENT), str(result.path).get_file() + "\n")
		if active != OK: result.notes.append(MapperI18n.text("Le raccourci principal n’a pas pu être actualisé. Lance le mapping depuis ce dossier."))
	status(MapperI18n.text("Paquet exporté · ") + str(result.path))
	if shutting_down: return
	var dialog := make_dialog(MapperI18n.text("Paquet de mapping exporté"))
	dialog.dialog_autowrap = true
	dialog.dialog_text = str(result.path)
	if not result.notes.is_empty(): dialog.dialog_text += "\n\n" + "\n".join(result.notes)
	dialog.add_button(MapperI18n.text("Ouvrir le dossier"), true, "open_folder")
	dialog.add_button(MapperI18n.text("Lancer avec VODKA"), false, "launch_mapping")
	dialog.custom_action.connect(func(action: StringName):
		if action == &"open_folder": OS.shell_open(str(result.path))
		if action == &"launch_mapping":
			var launch := str(result.path).path_join("Lancer le mapping.ps1")
			if OS.create_process("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", launch, "-DossierMapper", MapperPaths.root(), "-DossierJeu", MapperPaths.game()], true) < 0:
				status(MapperI18n.text("Impossible de démarrer le lanceur du mapping."))
	)
	dialog.popup_centered(Vector2i(610, 230))

func start_facade_export(rows: PackedStringArray, count: int, data: Dictionary, out: String, project_name: String) -> void:
	if facade_worker != null: return
	facade_worker = Thread.new()
	var started := facade_worker.start(FacadeExport.run.bind(MapperPaths.root(), MapperPaths.game(), rows))
	if started != OK:
		facade_worker = null
		show_export_result(MapperI18n.text("Export refusé"), error_string(started))
		return
	status(MapperI18n.text("Export des façades en cours · recherche, vérification et compactage…"))
	while facade_worker.is_alive(): await get_tree().process_frame
	var result: Dictionary = facade_worker.wait_to_finish()
	facade_worker = null
	if not result.exported:
		show_export_result(MapperI18n.text("Export de façade refusé"), result.message)
		return
	var message: String = result.message
	if count > 0: message = MapperI18n.text("%d ouverture(s) vérifiée(s).\n%s") % [count, message]
	if result.installed and int(data.get("count", 0)) > 0:
		var saved := MapperRuntimeExport.save_package(out, data, project_name)
		if saved.error != OK: message += MapperI18n.text("\nÉchec de l’export MapLoader : ") + error_string(saved.error)
		elif saved.mirrors != OK: message += MapperI18n.text("\nMapLoader exporté. Fichiers de compatibilité non actualisés.")
		else: message += MapperI18n.text("\n%d opération(s) MapLoader exportée(s).") % data.count
	if result.installed:
		var active := MapperDocument.write_atomic(MapperPaths.root().path_join(FolderExport.CURRENT), "placements\n")
		if active != OK: message += MapperI18n.text("\nLe raccourci principal n’a pas pu être actualisé.")
	show_export_result(MapperI18n.text("Export des façades prêt à jouer") if result.installed else MapperI18n.text("Export des façades à installer"), message)

func show_export_result(title: String, message: String) -> void:
	status(title)
	if shutting_down: return
	var result := make_dialog(title)
	result.dialog_autowrap = true
	result.dialog_text = message
	result.popup_centered(Vector2i(610, 230))

func export_placements(data: Dictionary, out: String, remove_facades := false) -> void:
	var result := MapperRuntimeExport.save_package(out, data, doc.path.get_file().get_basename())
	if result.error != OK:
		status(MapperI18n.text("Échec export · ") + error_string(result.error))
		return
	if remove_facades:
		var removed := FacadeExport.retire(MapperPaths.root())
		if removed != OK:
			show_export_result(MapperI18n.text("Ouvertures précédentes encore actives"), error_string(removed))
			return
	var current := MapperDocument.write_atomic(MapperPaths.root().path_join(FolderExport.CURRENT), "placements\n")
	if current != OK:
		show_export_result(MapperI18n.text("Raccourci du mapping non actualisé"), error_string(current))
		return
	if result.mirrors != OK:
		status(MapperI18n.text("Carte exportée · fichier de compatibilité non actualisé · ") + error_string(result.mirrors))
		return
	status(MapperI18n.text("Carte exportée · %d opération(s) · %d élément(s) conservé(s) dans le projet") % [data.count, data.skipped.size()])

func project_action(index: int) -> void:
	match index:
		0: confirm_discard(new_project)
		1, 4: file_dialog(false, index == 4)
		2: save_project()
		3: save_as()
		5: export_game()
		6: confirm_discard(func(): open_file(MapperPaths.cache() + "/autosave.json"))
		7: choose_export_folder()

func edit_action(index: int) -> void:
	match index:
		0: undo()
		1: redo()
		2: select_all()
		3: duplicate_selection()
		4: delete_selection()
		5, 6, 7: align_selection(index - 5)
		8: array_dialog()

func view_action(index: int) -> void:
	match index:
		0: focus_selection()
		1: top_view()
		2: perspective()
		3: test_zone()
		4: overview()
		5: teleport_dialog()
		6: add_bookmark()
		7: bookmarks_dialog()
		8: shell.toggle_panels()

func tools_action(index: int) -> void:
	match index:
		0: load_example()
		1: prepare_world()
		2: settings_dialog()
		3: diagnostics_dialog()
		4:
			measure_mode = false
			start_measure()
		5: help_dialog()
		6: prepare_region()
		7: open_sixng()

func open_sixng() -> void:
	if not is_instance_valid(sixng):
		sixng = SixNGPanel.new(self)
		add_child(sixng)
	sixng.open()

func new_project() -> void:
	doc.checkpoint()
	doc.objects.clear()
	doc.world_edits.clear()
	doc.world_layers.clear()
	doc.plots.clear()
	doc.terrain = MapperTerrain.empty()
	doc.project_id = MapperDocument.new_project_id()
	doc.selection.clear()
	world_tools.reset_selection()
	world_tools.sync()
	doc.path = ""
	doc.dirty = false
	refresh_objects()

func confirm_discard(action: Callable) -> void:
	if not doc.dirty: action.call(); return
	var d := make_dialog(MapperI18n.text("Modifications non enregistrées"))
	d.dialog_text = MapperI18n.text("Le projet actuel contient des modifications non enregistrées.\nLa dernière sauvegarde automatique reste disponible à l’accueil.")
	d.get_ok_button().text = MapperI18n.text("Enregistrer")
	d.add_cancel_button(MapperI18n.text("Annuler"))
	d.add_button(MapperI18n.text("Continuer sans enregistrer"), false, "discard")
	d.custom_action.connect(func(_name): d.hide(); d.queue_free(); action.call())
	d.canceled.connect(d.queue_free)
	# Without a file yet, saving opens the file dialog and the action is left to the user.
	d.confirmed.connect(func():
		save_project()
		if not doc.dirty: action.call())
	d.popup_centered()

func load_example() -> void:
	doc.checkpoint()
	doc.selection.clear()
	var defs = [["prop_barrier_windsock_01a", [-1120.6, -1730.6, 4.0]], ["prop_am_25cent_01a", [-1117.6, -1730.6, 4.0]], ["comet7", [-1110.6, -1730.6, 4.0]]]
	for d in defs:
		var o = doc.add(cat.by_name[d[0]], d[1])
		doc.selection.append(o.id)
	refresh_objects()
	test_zone()
	chosen = "comet7"
	assets.request(chosen)
	show_preview()
	place_button.disabled = false
	status(MapperI18n.text("Exemple ajouté · trois modèles précédemment validés en jeu"))

func make_dialog(title: String) -> AcceptDialog:
	cam.stop()
	var d = AcceptDialog.new()
	d.title = title
	d.min_size = Vector2i(460, 160)
	ui.add_child(d)
	d.get_ok_button().theme_type_variation = "Primary"
	d.get_ok_button().custom_minimum_size = Vector2(96, 34)
	d.close_requested.connect(d.queue_free)
	d.confirmed.connect(d.queue_free)
	d.about_to_popup.connect(gather_buttons.bind(d))
	return d

# AcceptDialog spreads its buttons across the window: keep them together on the right.
func gather_buttons(dialog: AcceptDialog) -> void:
	var line := dialog.get_ok_button().get_parent()
	for i in line.get_child_count(true):
		var item: Control = line.get_child(i, true)
		if item is BaseButton: item.custom_minimum_size.y = 34
		elif i == 0: item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else: item.size_flags_horizontal = Control.SIZE_FILL

func teleport_dialog() -> void:
	var d = make_dialog(MapperI18n.text("Aller aux coordonnées du jeu"))
	var v = VBoxContainer.new()
	d.add_child(v)
	label(MapperI18n.text("Position de la caméra en mètres"), v)
	var gp = v2g(cam.position)
	var inputs = []
	for i in 3:
		var r = row(v)
		label(["X", "Y", MapperI18n.text("Z · hauteur")][i], r).custom_minimum_size.x = 90
		inputs.append(spin(r, gp[i]))
	d.get_ok_button().text = MapperI18n.text("Aller")
	d.confirmed.connect(func():
		var p = Vector3(inputs[0].value, inputs[2].value, -inputs[1].value)
		cam.position = p
		cam.target = p - cam.global_basis.z * 50
		cam.orbit_distance = 50
		world.radius = 1800
		world.refresh()
		canvas.grab_focus()
	)
	d.popup_centered()

func array_dialog() -> void:
	var selected = selected_editable()
	if selected.is_empty(): status(MapperI18n.text("Sélectionnez un objet")); return
	var d = make_dialog(MapperI18n.text("Créer une rangée"))
	var v = VBoxContainer.new()
	d.add_child(v)
	label(MapperI18n.text("Nombre de copies"), v)
	var count = spin(v, 5, 1, 500, 1)
	label(MapperI18n.text("Décalage entre copies · coordonnées du jeu"), v)
	var inputs = []
	for i in 3:
		var r = row(v)
		label(["X", "Y", "Z"][i], r)
		inputs.append(spin(r, 2 if i == 0 else 0))
	d.confirmed.connect(func():
		doc.checkpoint()
		for n in range(1, int(count.value) + 1):
			for o in selected:
				var copy = o.duplicate(true)
				copy.id = unique_id()
				for i in 3: copy.pos[i] = float(o.pos[i]) + inputs[i].value * n
				doc.objects.append(copy)
		refresh_objects()
	)
	d.popup_centered()

func prepare_world() -> void:
	if map_process >= 0: status(MapperI18n.text("Préparation carte déjà en cours")); return
	map_result_path = MapperPaths.cache() + "/preparation-carte-%d.json" % OS.get_process_id()
	if FileAccess.file_exists(map_result_path): DirAccess.remove_absolute(map_result_path)
	map_process = OS.create_process(MapperPaths.python(), [MapperPaths.root() + "/tools/mapper_assets.py", "world", MapperPaths.game(), map_result_path], false)
	shell.home.sync()
	status(MapperI18n.text("Préparation du fond de carte en arrière-plan…") if map_process >= 0 else MapperI18n.text("Python 3 introuvable. Vérifie son chemin dans les Paramètres."))

func language_dialog() -> void:
	var dialog = make_dialog(MapperI18n.text("Langue / Language"))
	var column := VBoxContainer.new()
	dialog.add_child(column)
	label(MapperI18n.text("Choisis la langue. Le changement s’applique au prochain lancement."), column)
	var language := OptionButton.new()
	language.add_item("Français")
	language.add_item("English")
	var selected := MapperI18n.saved_locale()
	language.select(1 if (selected if not selected.is_empty() else MapperI18n.locale) == "en" else 0)
	column.add_child(language)
	dialog.get_ok_button().text = MapperI18n.text("Enregistrer")
	dialog.add_cancel_button(MapperI18n.text("Annuler"))
	dialog.confirmed.connect(func():
		if MapperI18n.save_locale("en" if language.selected == 1 else "fr") != OK:
			status(MapperI18n.text("Impossible d’enregistrer la langue."))
		else:
			status(MapperI18n.text("Langue enregistrée. Ferme et rouvre le Mapper pour l’appliquer.")))
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func settings_dialog() -> void:
	var d = make_dialog(MapperI18n.text("Paramètres"))
	d.get_ok_button().text = MapperI18n.text("Enregistrer")
	d.add_cancel_button(MapperI18n.text("Annuler"))
	d.canceled.connect(d.queue_free)
	var body := row(d)
	body.add_theme_constant_override("separation", 20)
	var tabs := VBoxContainer.new()
	tabs.custom_minimum_size.x = 190
	tabs.add_theme_constant_override("separation", 2)
	body.add_child(tabs)
	var group := ButtonGroup.new()
	var pages := []
	var add_page := func(title: String, icon: String) -> VBoxContainer:
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(500, 400)
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.visible = pages.is_empty()
		body.add_child(scroll)
		var content := VBoxContainer.new()
		content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.add_theme_constant_override("separation", 16)
		scroll.add_child(content)
		var tab := button(title, tabs, func():
			for other in pages: other.visible = other == scroll, "", icon, "Segment")
		tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
		tab.custom_minimum_size.y = 36
		tab.toggle_mode = true
		tab.button_group = group
		tab.set_pressed_no_signal(pages.is_empty())
		pages.append(scroll)
		return content
	var folders: VBoxContainer = add_page.call(MapperI18n.text("Jeu et dossiers"), "folder")
	var game := path_setting(folders, MapperI18n.text("Installation du jeu"), MapperI18n.text("Lecture seule : le Mapper ne modifie jamais ce dossier."), MapperPaths.game())
	var server := path_setting(folders, MapperI18n.text("Ressources du serveur VI MP · facultatif"), MapperI18n.text("L’export reprend les fichiers du jeu déjà modifiés par tes autres ressources, pour que deux mappings d’un même quartier s’additionnent."), MapperPaths.server())
	server.placeholder_text = MapperI18n.text("Exemple : D:\\Serveur\\resources")
	var python := path_setting(folders, MapperI18n.text("Python 3"), MapperI18n.text("Sert à préparer les modèles et la carte."), MapperPaths.python(), true)

	var display: VBoxContainer = add_page.call(MapperI18n.text("Affichage"), "eye")
	var aa = OptionButton.new()
	for option in [MapperI18n.text("Désactivé"), "MSAA 2×", "MSAA 4×"]: aa.add_item(option)
	aa.select(antialiasing)
	setting(display, MapperI18n.text("Anticrénelage de la vue 3D"), "").add_child(aa)
	var fps = OptionButton.new()
	fps.add_item(MapperI18n.text("Synchronisée à l’écran"), 0)
	for rate in [60, 120, 144]: fps.add_item(MapperI18n.text("%d i/s maximum") % rate, rate)
	fps.select(fps.get_item_index(fps_limit))
	setting(display, MapperI18n.text("Fréquence de la vue 3D"), "").add_child(fps)
	var use_shadows = CheckButton.new()
	use_shadows.text = MapperI18n.text("Ombres près de la caméra")
	use_shadows.button_pressed = shadows
	display.add_child(use_shadows)

	var moving: VBoxContainer = add_page.call(MapperI18n.text("Navigation"), "move")
	var wheel = spin(setting(moving, MapperI18n.text("Sensibilité de la molette"), MapperI18n.text("Maintiens Ctrl pour les petits déplacements.")), cam.wheel_sensitivity * 100.0, 25, 200, 5)
	wheel.suffix = "%"
	var ground = spin(setting(moving, MapperI18n.text("Hauteur du plan de travail"), MapperI18n.text("Utilisée quand aucune surface n’est disponible sous la souris.")), plane_height, -1000, 10000, 0.1)
	ground.suffix = "m"

	var loading: VBoxContainer = add_page.call(MapperI18n.text("Carte et mémoire"), "map")
	var auto_detail = CheckButton.new()
	auto_detail.text = MapperI18n.text("Charger automatiquement les détails autour de la caméra")
	auto_detail.button_pressed = live_world != null and live_world.enabled
	loading.add_child(auto_detail)
	var detail_radius = spin(setting(loading, MapperI18n.text("Rayon des objets détaillés autour de la caméra"), ""), live_world.radius if live_world != null else MapperLiveWorld.DEFAULT_RADIUS, 18, 100, 2)
	detail_radius.suffix = "m"
	var model_limit = spin(setting(loading, MapperI18n.text("Nombre maximum de modèles détaillés"), MapperI18n.text("Les plus proches sont chargés en premier.")), live_world.model_limit if live_world != null else 512, 128, 2048, 64)
	var radius = spin(setting(loading, MapperI18n.text("Rayon de chargement de la carte"), ""), world.radius, 256, 20000, 256)
	radius.suffix = "m"
	var budget = spin(setting(loading, MapperI18n.text("Cache de la carte lointaine"), ""), world.budget_mb, 64, 2048, 64)
	budget.suffix = MapperI18n.text("Mio")
	d.confirmed.connect(func():
		var cfg = ConfigFile.new()
		cfg.load("user://settings.cfg")
		antialiasing = aa.selected
		shadows = use_shadows.button_pressed
		fps_limit = fps.get_selected_id()
		cam.wheel_sensitivity = wheel.value / 100.0
		cfg.set_value("navigation", "wheel_sensitivity", cam.wheel_sensitivity)
		cfg.set_value("render", "msaa", antialiasing)
		cfg.set_value("render", "shadows", shadows)
		cfg.set_value("render", "fps", fps_limit)
		apply_graphics()
		cfg.set_value("paths", "game", game.text.strip_edges())
		cfg.set_value("paths", "python", python.text.strip_edges())
		var resources: String = server.text.strip_edges()
		cfg.set_value("paths", "server", resources)
		if not resources.is_empty() and not DirAccess.dir_exists_absolute(resources):
			show_export_result(MapperI18n.text("Paramètres"), MapperI18n.text("Le dossier des ressources du serveur n’existe pas : ") + resources)
		cfg.set_value("live", "enabled", auto_detail.button_pressed)
		cfg.set_value("live", "radius", detail_radius.value)
		cfg.set_value("live", "radius_profile", 1)
		cfg.set_value("live", "model_limit", int(model_limit.value))
		cfg.set_value("world", "radius", radius.value)
		cfg.set_value("world", "budget", budget.value)
		cfg.set_value("world", "ground", ground.value)
		cfg.save("user://settings.cfg")
		if live_world != null:
			live_world.radius = detail_radius.value
			live_world.model_limit = int(model_limit.value)
			live_world.enabled = auto_detail.button_pressed
			if live_world.enabled: live_world.start_provider()
			if live_world.enabled: live_world.request_at(live_world.focal_point(), true)
			else:
				world.live_radius = 0
				world.live_footprints.clear()
				world.update_lod()
		world.radius = radius.value
		world.budget_mb = budget.value
		plane_height = ground.value
		grid_origin = Vector3.INF
		assets.failures.clear()
		assets.reload_index()
		refresh_catalogue()
		world.refresh()
		shell.home.sync()
	)
	d.popup_centered()

func add_bookmark() -> void:
	var bookmarks = []
	var file = MapperPaths.cache() + "/bookmarks.json"
	if FileAccess.file_exists(file):
		var data = JSON.parse_string(FileAccess.get_file_as_string(file))
		if data is Array: bookmarks = data
	bookmarks.append({"name": MapperI18n.text("Repère %d") % (bookmarks.size() + 1), "camera": camera_data()})
	Doc.write_atomic(file, JSON.stringify(bookmarks, "\t"))
	status(MapperI18n.text("Repère enregistré : ") + bookmarks.back().name)

func bookmarks_dialog() -> void:
	var d = make_dialog(MapperI18n.text("Repères de navigation"))
	d.get_ok_button().text = MapperI18n.text("Fermer")
	var v = VBoxContainer.new()
	v.custom_minimum_size.x = 400
	d.add_child(v)
	var file = MapperPaths.cache() + "/bookmarks.json"
	var bookmarks = JSON.parse_string(FileAccess.get_file_as_string(file)) if FileAccess.file_exists(file) else []
	if not bookmarks is Array or bookmarks.is_empty(): label(MapperI18n.text("Aucun repère pour l’instant."), v, true)
	else:
		for b in bookmarks:
			button(str(b.name), v, func(): cam.jump(g2v(b.camera.pos), g2v(b.camera.target)); world.refresh(); d.hide(); d.queue_free(), "", "bookmark").alignment = HORIZONTAL_ALIGNMENT_LEFT
	button(MapperI18n.text("Ajouter la vue actuelle"), v, func(): d.hide(); d.queue_free(); add_bookmark(), "", "add")
	d.popup_centered()

func diagnostics_dialog() -> void:
	var d = make_dialog("Diagnostics")
	var v = VBoxContainer.new()
	v.custom_minimum_size = Vector2(700, 400)
	d.add_child(v)
	var text = TextEdit.new()
	text.editable = false
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(text)
	var lines = PackedStringArray([MapperI18n.text("Carte : ") + world.status(), MapperI18n.text("Aperçus locaux : %d / %d") % [assets.index.size(), cat.total_models], MapperI18n.text("Modèles chargés : %d · conversions actives : %d") % [assets.scenes.size(), assets.jobs.size()], MapperI18n.text("Cache : ") + MapperPaths.cache(), ""])
	lines.append(MapperI18n.text("Journaux locaux des tests en jeu"))
	var has_game_logs := false
	for file in [MapperPaths.root() + "/mods/CustomMap/MapLoader.log", MapperPaths.root() + "/mods/CustomMap/spawn.log", MapperPaths.root() + "/mods/ViceHook.log"]:
		if not FileAccess.file_exists(file): continue
		has_game_logs = true
		lines.append(file)
		var log = FileAccess.get_file_as_string(file)
		var ok = log.count("-> 1")
		var fail = log.count("-> 0") + log.count("not done")
		lines.append(MapperI18n.text("%d succès · %d échecs\n") % [ok, fail])
		lines.append(log.right(6000))
	if not has_game_logs: lines.append(MapperI18n.text("Aucun journal dans ce dossier. La préparation de la carte dans l’éditeur ne produit pas ces journaux."))
	text.text = "\n".join(lines)
	d.popup_centered()

func help_dialog() -> void:
	var d = make_dialog(MapperI18n.text("Aide et raccourcis"))
	d.get_ok_button().text = MapperI18n.text("Fermer")
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(940, 620)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	d.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	scroll.add_child(body)
	var columns := row(body)
	columns.add_theme_constant_override("separation", 32)
	for side in HELP_KEYS:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.add_theme_constant_override("separation", 7)
		columns.add_child(column)
		for entry in side:
			if entry is String:
				if column.get_child_count() > 0:
					var gap := Control.new()
					gap.custom_minimum_size.y = 6
					column.add_child(gap)
				shell.section(column, MapperI18n.text(entry))
				continue
			var line := row(column)
			var cell := row(line)
			cell.custom_minimum_size.x = 150
			var key := label(MapperI18n.text(entry[0]), cell)
			key.theme_type_variation = "KeyCap"
			shell.wrapped(line, MapperI18n.text(entry[1])).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(HSeparator.new())
	shell.section(body, MapperI18n.text("À savoir"))
	for note in HELP_NOTES: shell.wrapped(body, MapperI18n.text(note))
	d.popup_centered()

func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and model_dragged:
		model_dragged = false
		if placing:
			placing = false
			ghost.visible = false
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and cam != null: cam.stop()
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if initial_language_screen != null:
			get_tree().quit()
		else:
			confirm_discard(safe_quit)


var region_process := -1
var region_job := ""

func prepare_region() -> void:
	if region_process >= 0: status(MapperI18n.text("Une zone détaillée est déjà en préparation")); return
	if map_process >= 0: status(MapperI18n.text("Attends la fin de la préparation de la carte")); return
	var focus := live_world.focal_point() if live_world != null else cam.position
	var gp = v2g(focus)
	DirAccess.make_dir_recursive_absolute(MapperPaths.cache() + "/jobs")
	region_job = MapperPaths.cache() + "/jobs/region_%d_%d.json" % [OS.get_process_id(), Time.get_ticks_msec()]
	region_process = OS.create_process(MapperPaths.python(), [MapperPaths.root() + "/tools/mapper_assets.py", "region", MapperPaths.game(), str(gp[0]), str(gp[1]), region_job], false)
	status(MapperI18n.text("Préparation du quartier en arrière-plan · vous pouvez continuer à mapper") if region_process >= 0 else MapperI18n.text("Python introuvable : vérifiez Paramètres"))

func poll_region() -> void:
	if region_process < 0: return
	if FileAccess.file_exists(region_job):
		var result = JSON.parse_string(FileAccess.get_file_as_string(region_job))
		region_process = -1
		if result is Dictionary and result.get("ok", false):
			world._ready()
			world.refresh()
			status(MapperI18n.text("Quartier détaillé prêt · chargement automatique à proximité"))
		else: status(MapperI18n.text("Échec du quartier détaillé : ") + str(result.get("error", MapperI18n.text("Réponse invalide"))) if result is Dictionary else MapperI18n.text("Réponse invalide"))
	elif not OS.is_process_running(region_process):
		region_process = -1
		status(MapperI18n.text("Le préparateur de zone s’est arrêté sans résultat"))

func save_thumbnail(model: String) -> void:
	if DisplayServer.get_name() == "headless" or not assets.scenes.has(model): return
	var file := assets.thumbnail_path(model)
	if FileAccess.file_exists(file): return
	await RenderingServer.frame_post_draw
	if chosen != model: return
	if FileAccess.file_exists(file): return
	DirAccess.make_dir_recursive_absolute(file.get_base_dir())
	if Studio.save_thumbnail(preview_view.get_texture().get_image(), file) == OK: refresh_catalogue_icons()


func safe_quit() -> void:
	await shutdown()
	get_tree().quit()

func shutdown() -> void:
	shutting_down = true
	if sixng != null: sixng.stop_for_exit()
	cam.stop()
	world.stopping = true
	assets.stopping = true
	assets.stop_catalogue()
	assets.stop_thumbnail_fill()
	terrain_tools.finish_jobs()
	if live_world != null: live_world.begin_shutdown()
	while facade_worker != null or plot_tools.worker != null or world.worker != null or assets.worker != null or (live_world != null and live_world.importing()):
		await get_tree().process_frame
	if live_world != null: live_world.release_graphics()
	for item in world.loaded.values(): item.node.queue_free()
	world.loaded.clear()
	world.lod_materials.clear()
	world.lod_shader = null
	world.collision_cache.clear()
	assets.scenes.clear()
	objects_root.queue_free()
	ghost.queue_free()
	world_root.queue_free()
	preview_view.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw

func verify_build() -> void:
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process_input(false)
	load_example()
	var started = Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 45000:
		if assets.scenes.has("comet7") and assets.scenes.has("prop_am_25cent_01a") and assets.scenes.has("prop_barrier_windsock_01a") and not world.loaded.is_empty(): break
		await get_tree().process_frame
	var ok = cat.total_models >= 14863 and assets.scenes.size() >= 3 and not world.loaded.is_empty()
	print("BUILD VERIFIED=", ok, " catalogue=", cat.total_models, " models=", assets.scenes.size(), " sectors=", world.loaded.size())
	await shutdown()
	get_tree().quit(0 if ok else 1)

func verify_detail_build() -> void:
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process_input(false)
	load_example()
	var point = Vector3(-1138, 4, -223)
	cam.jump(point + Vector3(10, 25, 40), point)
	world.refresh()
	live_world.request_at(point, true)
	var started = Time.get_ticks_msec()
	var complete := false
	while Time.get_ticks_msec() - started < 120000:
		complete = live_world.native_ready and not live_world.importing() and not live_world.groups.is_empty() and live_world.groups.size() == live_world.wanted.size()
		if complete and assets.scenes.size() >= 3 and not world.loaded.is_empty(): break
		await get_tree().process_frame
	await get_tree().physics_frame
	var hit = world.pick_surface(point + Vector3(0, 200, 0), Vector3.DOWN)
	var ok = complete and hit != null and cat.total_models >= 14863 and assets.scenes.size() >= 3 and live_world.failures.is_empty()
	print("DETAIL BUILD VERIFIED=", ok, " catalogue=", cat.total_models, " models=", assets.scenes.size(), " detailed=", live_world.groups.size(), "/", live_world.wanted.size(), " terrain=", hit, " ready_ms=", Time.get_ticks_msec() - started)
	await shutdown()
	get_tree().quit(0 if ok else 1)

func verify_initial_language() -> void:
	var ok := preload("res://scripts/portable_smoke.gd").check_first_run(self)
	if not ok or "--expect-chooser" in OS.get_cmdline_user_args():
		get_tree().quit(0 if ok else 1)

func verify_portable(portable_error: Error) -> void:
	var ok := await preload("res://scripts/portable_smoke.gd").run(self, portable_error)
	await shutdown()
	get_tree().quit(0 if ok else 1)
func save_setting(section: String, key: String, value) -> void:
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value(section, key, value)
	cfg.save("user://settings.cfg")

func set_filter(mode: int) -> void:
	filter_mode = mode
	shell.filter_buttons[mode].set_pressed_no_signal(true)
	page = 0
	refresh_catalogue()

func turn_page(step: int) -> void:
	page = clampi(page + step, 0, maxi(0, (results.size() - 1) / PAGE_SIZE))
	render_catalogue()

static func thousands(value: int) -> String:
	var digits := str(value)
	var text := ""
	while digits.length() > 3:
		text = "\u00a0" + digits.right(3) + text
		digits = digits.left(-3)
	return digits + text

func placeholder(model: Dictionary) -> Texture2D:
	return MapperIcons.tile({"vehicle": "car", "ped": "person"}.get(model.type, "cube"), Color("#242429"), MapperTheme.FAINT)

func begin_place() -> void:
	plot_tools.cancel()
	placing_block = Vector3.ZERO
	if world_tools.mode != 0: world_tools.set_mode(0)
	placing = true
	set_mode("move")
	measure_mode = false
	refresh_ghost()
	status(MapperI18n.text("Placement : clic sur la carte · Échap pour terminer · Maj+clic pour répéter"), true)

# --- Drag a model from the catalogue onto the map

func catalogue_drag(at: Vector2):
	var index := catalogue.get_item_at_position(at, true)
	if index < 0 or shell.pick_action.is_valid(): return null
	if str(catalogue.get_item_metadata(index)) != chosen:
		catalogue.select(index)
		catalogue_selected(index)
	begin_place()
	ghost.visible = false
	model_dragged = true
	return {"mapper_model": chosen}

func can_drop_model(at: Vector2, data) -> bool:
	if not data is Dictionary or not data.has("mapper_model") or not placing: return false
	ghost.visible = true
	ghost.position = placement_point(at)
	return true

func drop_model(at: Vector2, data) -> void:
	if not can_drop_model(at, data): return
	place_at(at, false)
	canvas.grab_focus()

func placement_point(mouse: Vector2) -> Vector3:
	var p = surface_point(mouse)
	if snap_check.button_pressed:
		p.x = snappedf(p.x, snap_size.value)
		p.z = snappedf(p.z, snap_size.value)
	if placing_block == Vector3.ZERO:
		var model_bounds: AABB = assets.bounds.get(chosen, AABB())
		p.y -= model_bounds.position.y
	return p

func place_at(mouse: Vector2, again: bool) -> void:
	var p := placement_point(mouse)
	doc.checkpoint()
	var o: Dictionary
	if placing_block != Vector3.ZERO: o = doc.add_block(placing_block, v2g(p), block_caption)
	else: o = doc.add(cat.by_name[chosen], v2g(p))
	doc.selection = [o.id]
	refresh_objects()
	if not again:
		placing = false
		ghost.visible = false
	status(MapperI18n.text("Placé : ") + str(o.model), true)

func start_measure() -> void:
	plot_tools.cancel()
	measure_mode = not measure_mode
	measure_first = null
	placing = false
	ghost.visible = false
	if measure_mode: status(MapperI18n.text("Mesure : cliquez deux points sur la carte"), true)

# --- Objects of the project, grouped by layer as soon as there are several

func build_scene_rows(shown: Array) -> void:
	scene_rows.clear()
	scene_list.clear()
	var top := scene_list.create_item()
	var groups := {}
	for o in shown: groups[o.layer] = int(groups.get(o.layer, 0)) + 1
	var parents := {}
	for layer in groups:
		if groups.size() < 2 and bool(doc.world_layers.get(layer, true)):
			parents[layer] = top
			continue
		var visible := bool(doc.world_layers.get(layer, true))
		var line := scene_list.create_item(top)
		line.set_text(0, "%s (%d)" % [layer, groups[layer]])
		line.set_selectable(0, false)
		line.set_custom_color(0, MapperTheme.MUTED)
		line.set_metadata(0, {"layer": layer})
		line.add_button(0, MapperIcons.make("eye" if visible else "eye_off", 16, MapperTheme.MUTED if visible else MapperTheme.WARN), 2, false, MapperI18n.text("Afficher ou masquer le calque"))
		parents[layer] = line
	for o in shown:
		var meta: Dictionary = cat.by_name.get(o.model, {})
		var line := scene_list.create_item(parents[o.layer])
		var caption := str(meta.label if meta.get("custom", false) else o.model)
		line.set_text(0, caption)
		line.set_icon(0, MapperIcons.make("cube" if o.has("block_size") else {"vehicle": "car", "ped": "person"}.get(o.type, "cube"), 16, MapperTheme.MUTED))
		line.set_metadata(0, {"id": o.id})
		line.set_tooltip_text(0, "%s · %s%s" % [caption, o.layer, "" if o.enabled else " · " + MapperI18n.text("hors export")])
		if o.hidden or not o.enabled: line.set_custom_color(0, MapperTheme.FAINT)
		line.add_button(0, MapperIcons.make("lock" if o.locked else "lock_open", 16, MapperTheme.WARN if o.locked else MapperTheme.FAINT), 1, false, MapperI18n.text("Verrouiller ou déverrouiller"))
		line.add_button(0, MapperIcons.make("eye_off" if o.hidden else "eye", 16, MapperTheme.WARN if o.hidden else MapperTheme.FAINT), 0, false, MapperI18n.text("Masquer ou réafficher"))
		scene_rows[o.id] = line
	shell.scene_empty.visible = doc.objects.is_empty()
	scene_list.visible = not doc.objects.is_empty()
	scene_filter.visible = not doc.objects.is_empty()

func select_scene_rows() -> void:
	scene_sync = true
	scene_list.deselect_all()
	var last: TreeItem = null
	for id in doc.selection:
		if not scene_rows.has(id): continue
		last = scene_rows[id]
		last.select(0)
	if last != null and doc.selection.size() == 1: scene_list.scroll_to_item(last)
	scene_sync = false

func read_scene_selection() -> void:
	scene_waiting = false
	doc.selection.clear()
	var item := scene_list.get_next_selected(null)
	while item != null:
		var data = item.get_metadata(0)
		if data is Dictionary and data.has("id"): doc.selection.append(str(data.id))
		item = scene_list.get_next_selected(item)
	refresh_selection()

func scene_button(item: TreeItem, _column: int, id: int, _mouse: int) -> void:
	var data: Dictionary = item.get_metadata(0)
	doc.checkpoint()
	if id == 2:
		doc.world_layers[data.layer] = not bool(doc.world_layers.get(data.layer, true))
		world_tools.sync()
	else:
		var o := doc.get_object(str(data.id))
		var key := "hidden" if id == 0 else "locked"
		o[key] = not o[key]
	# The clicked row is rebuilt: let the tree finish its own click first.
	refresh_objects.call_deferred()

func pick_folder(title: String, current: String, action: Callable) -> void:
	cam.stop()
	var dialog := FileDialog.new()
	dialog.title = title
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	dialog.use_native_dialog = true
	if DirAccess.dir_exists_absolute(current): dialog.current_dir = current
	dialog.dir_selected.connect(func(folder: String):
		dialog.queue_free()
		action.call(folder))
	dialog.canceled.connect(dialog.queue_free)
	ui.add_child(dialog)
	dialog.popup_centered_ratio(0.7)

func choose_game_folder() -> void:
	pick_folder(MapperI18n.text("Choisir le dossier GTA VI"), MapperPaths.game(), func(folder: String):
		if not FileAccess.file_exists(folder.path_join("levels.rpf")):
			status(MapperI18n.text("Ce dossier ne contient pas levels.rpf. Choisis l’installation GTA VI."))
			return
		save_setting("paths", "game", folder)
		assets.failures.clear()
		assets.reload_index()
		if live_world != null and live_world.enabled: live_world.start_provider()
		refresh_catalogue()
		shell.home.sync()
		status(MapperI18n.text("Dossier du jeu enregistré.")))

func setting(parent: Node, caption: String, note: String) -> VBoxContainer:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 5)
	parent.add_child(block)
	shell.section(block, caption)
	if not note.is_empty(): shell.wrapped(block, note, "Small")
	return block

func path_setting(parent: Node, caption: String, note: String, value: String, file := false) -> LineEdit:
	var line := row(setting(parent, caption, note))
	var field := LineEdit.new()
	field.text = value
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(field)
	if not file:
		button(MapperI18n.text("Parcourir…"), line, func(): pick_folder(caption, field.text, func(folder: String): field.text = folder))
	return field
