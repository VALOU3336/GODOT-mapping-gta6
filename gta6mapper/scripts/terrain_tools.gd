class_name MapperTerrainTools
extends RefCounted

# The terrain workspace: brushes and grounds in the dock, their settings in the strip above it.
const TOOLS := [
	["Élever", "hill_up", "Ajoute de la hauteur sous le pinceau"],
	["Abaisser", "hill_down", "Retire la hauteur ajoutée, jusqu’au sol de départ"],
	["Aplanir", "flatten", "Amène le relief à une hauteur choisie"],
	["Lisser", "smooth", "Adoucit les bosses et les raccords"],
	["Peindre", "brush", "Étale le sol choisi à droite"],
	["Gommer", "eraser", "Retire le relief et la peinture sous le pinceau"],
]
const GROUNDS := ["Herbe", "Sable", "Roche", "Terre"]
var app
var active := false
var tool := MapperTerrain.Tool.RAISE
var channel := 0
var picking := false
var tool_buttons: Array[Button] = []
var ground_buttons: Array[Button] = []
var compare_button: Button
var radius: HSlider
var strength: HSlider
var level: SpinBox
var level_box: HBoxContainer
var level_pick: Button
var ground_box: HBoxContainer
var sample_button: Button
var restore_button: Button
var usage: Button
var collision := false
var cursor: MeshInstance3D
var tiles := {}
var jobs := {} # Tiles being meshed in the background: key → {task, tile, z, mesh}
var material := ShaderMaterial.new()
var loaded_layers := []
var missing := false
var drawing := false
var last := Vector2.INF
var baseline := 0.0
var sampling := false

func _init(editor):
	app = editor

func text(value: String) -> String:
	return MapperI18n.text(value)

func build_dock(bar: HBoxContainer) -> void:
	var shell: MapperShell = app.shell
	for i in TOOLS.size():
		var b := shell.dock_button(bar, text(TOOLS[i][0]), TOOLS[i][1], choose_tool.bind(i), text(TOOLS[i][2]) + " · " + str(i + 1))
		b.toggle_mode = true
		tool_buttons.append(b)
	bar.add_child(VSeparator.new())
	for i in 4:
		var b := shell.dock_button(bar, text(GROUNDS[i]), "tiles", choose_ground.bind(i), text("Peindre avec ce sol"))
		b.toggle_mode = true
		for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
			b.add_theme_color_override(key, Color.WHITE)
		ground_buttons.append(b)
	bar.add_child(VSeparator.new())
	compare_button = shell.dock_button(bar, text("Voir l’original"), "eye", func(): app.world_tools.set_compare(not app.world_tools.original))
	compare_button.toggle_mode = true
	compare_button.custom_minimum_size.x = 96

func build_strip(line: HBoxContainer) -> void:
	var shell: MapperShell = app.shell
	line.add_theme_constant_override("separation", 14)
	radius = slider(line, "Taille", 2, 1, 10, 0.25, "%.1f m", text("Rayon du pinceau") + " · " + text("Ctrl + molette"))
	strength = slider(line, "Force", 0.35, 0.05, 1, 0.05, "", text("Effet d’un passage"))
	level_box = app.row(line)
	shell.styled(app.label(text("Hauteur visée"), level_box), "Muted")
	level = app.spin(level_box, 0, -2000, 2000, 0.05)
	level.suffix = "m"
	level.custom_minimum_size.x = 104
	level_pick = shell.icon_button("pipette", level_box, start_picking, text("Prélever la hauteur sur la carte") + " · " + text("Ctrl + clic"), "Tool")
	level_pick.toggle_mode = true
	ground_box = app.row(line)
	sample_button = app.button(text("Prendre un sol du jeu"), ground_box, start_sample, text("Remplace le sol sélectionné par une vraie texture, dans tout le projet"), "pipette", "Ghost")
	sample_button.toggle_mode = true
	restore_button = shell.icon_button("restore", ground_box, func(): assign_layer(MapperTerrain.DEFAULTS[channel]), text("Remettre le sol d’origine du Mapper"))
	line.add_child(VSeparator.new())
	usage = app.button("", line, frame, text("Carrés de 4 × 4 m utilisés · clique pour cadrer le terrain"), "focus", "Ghost")
	var more: MenuButton = app.menu(line, "", [
		[0, text("Afficher les collisions"), "eye"],
		[1, text("Retirer tout le terrain"), "trash"]], func(id: int):
			if id == 0: show_collision(not collision)
			else: clear_all())
	more.icon = MapperIcons.make("more", 18)
	more.tooltip_text = text("Autres actions du terrain")
	refresh_tools()

func slider(parent: Node, caption: String, value: float, low: float, high: float, step: float, format: String, tip: String) -> HSlider:
	var line: HBoxContainer = app.row(parent)
	app.shell.styled(app.label(text(caption), line), "Muted")
	var s := HSlider.new()
	s.min_value = low
	s.max_value = high
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(108, 24)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.focus_mode = Control.FOCUS_NONE
	s.tooltip_text = tip
	line.add_child(s)
	var number: Label = app.label("", line)
	number.custom_minimum_size.x = 44
	var show := func(v: float): number.text = "%d %%" % roundi(v * 100.0) if format.is_empty() else MapperI18n.text(format) % v
	s.value_changed.connect(show)
	show.call(s.value)
	return s

func attach():
	material.shader = preload("res://scripts/terrain.gdshader")
	# A flat ring, one metre in radius, drawn over the ground.
	var ring := PackedVector3Array()
	for i in 64:
		var a := Vector3(cos(TAU * i / 64.0), 0.0, sin(TAU * i / 64.0))
		var b := Vector3(cos(TAU * (i + 1) / 64.0), 0.0, sin(TAU * (i + 1) / 64.0))
		ring.append_array([a * 0.95, a, b, a * 0.95, b, b * 0.95])
	cursor = MeshInstance3D.new()
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = ring
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var ink: StandardMaterial3D = app.line_material(MapperTheme.ACCENT)
	ink.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, ink)
	cursor.mesh = mesh
	cursor.hide()
	app.world_root.add_child(cursor)

func set_active(on: bool):
	active = on
	drawing = false
	stop_picking()
	cursor.hide()
	if on: sync()
	elif collision: show_collision(false)

func choose_tool(index: int) -> void:
	tool = index
	stop_picking()
	refresh_tools()

func choose_ground(index: int) -> void:
	channel = index
	choose_tool(MapperTerrain.Tool.PAINT)

func stop_picking() -> void:
	sampling = false
	picking = false
	refresh_tools()

func start_picking() -> void:
	picking = not picking
	refresh_tools()

func resize_brush(direction: float) -> void:
	radius.value += direction * (0.25 if radius.value < 3.0 else 0.5)
	cursor.scale = Vector3.ONE * radius.value

func refresh_tools() -> void:
	if usage == null: return
	var painting: bool = tool == MapperTerrain.Tool.PAINT
	for i in tool_buttons.size(): tool_buttons[i].set_pressed_no_signal(i == tool)
	for i in 4: ground_buttons[i].set_pressed_no_signal(painting and i == channel)
	level_box.visible = tool == MapperTerrain.Tool.FLATTEN
	ground_box.visible = painting
	level_pick.set_pressed_no_signal(picking)
	sample_button.set_pressed_no_signal(sampling)
	restore_button.disabled = app.doc.terrain.layers[channel] == MapperTerrain.DEFAULTS[channel]
	strength.get_parent().visible = tool != MapperTerrain.Tool.ERASE
	compare_button.set_pressed_no_signal(app.world_tools.original)
	if app.shell.brush != null: app.shell.settle(app.shell.brush)

func refresh_palette():
	var layers: Array = app.doc.terrain.layers
	if loaded_layers == layers and not missing: return
	loaded_layers = layers.duplicate()
	missing = false
	var lost := []
	for i in 4:
		var img := MapperTerrainMesh.layer_image(layers[i], i)
		var title := text(GROUNDS[i])
		if img == null:
			title = text("Sol absent")
			img = MapperTerrainMesh.default_image(i)
			missing = true
			lost.append(str(layers[i]).left(64))
		elif layers[i] != MapperTerrain.DEFAULTS[i]:
			title = text("Sol du jeu")
		var small := img.duplicate() as Image
		img.generate_mipmaps()
		material.set_shader_parameter("layer" + str(i), ImageTexture.create_from_image(img))
		ground_buttons[i].text = title
		ground_buttons[i].icon = MapperIcons.swatch(small)
	if app.live_world != null: app.live_world.lost_grounds = lost

func sync(force := false):
	if cursor == null: return
	drawing = false
	cursor.hide()
	if active or not app.doc.terrain.tiles.is_empty(): refresh_palette()
	for k in tiles.keys():
		if not app.doc.terrain.tiles.has(k) or force: unmount(k)
	mount_all()
	update_stats()

func update_stats():
	var used: int = app.doc.terrain.tiles.size()
	usage.text = "%d / %d" % [used, MapperTerrain.MAX_TILES]
	usage.disabled = used == 0
	refresh_tools()

func show_collision(on: bool) -> void:
	if collision == on: return
	collision = on
	sync(true)

# Shows all the terrain of the project.
func frame() -> void:
	if tiles.is_empty(): return
	var box := AABB(tiles.values()[0].position, Vector3.ZERO)
	for body: Node3D in tiles.values(): box = box.expand(body.position).expand(body.position + Vector3(MapperTerrain.SIZE, 2, -MapperTerrain.SIZE))
	app.cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	app.cam.focus_point(box.get_center(), maxf(box.size.length() * 1.2, 14))
	app.world.refresh()
	app.canvas.grab_focus()

func unmount(k: String):
	var body: StaticBody3D = tiles[k]
	body.collision_layer = 0
	body.hide()
	body.queue_free()
	tiles.erase(k)

# Meshing a tile takes a few milliseconds: a stroke leaves it to the worker threads and tick() shows the results.
func describe(k: String) -> Dictionary:
	return {"tile": MapperTerrain.tile(app.doc.terrain, k), "z": float(app.doc.terrain.points[k][0])}

func shown(k: String, wanted: Dictionary) -> bool:
	return tiles.has(k) and tiles[k].get_meta("tile") == wanted.tile and is_equal_approx(tiles[k].position.y, wanted.z)

static func work(job: Dictionary) -> void:
	var surface := MapperTerrainMesh.arrays(job.tile)
	var faces := PackedVector3Array()
	for index in surface[Mesh.ARRAY_INDEX]: faces.append(surface[Mesh.ARRAY_VERTEX][index])
	MapperTerrainMesh.vegetate(surface, job.tile)
	job.mesh = {"surface": surface, "faces": faces}

func request(k: String) -> void:
	if jobs.has(k): return # tick() compares it with the project again when it ends.
	var job := describe(k)
	if shown(k, job): return
	job.mesh = {}
	job.task = WorkerThreadPool.add_task(work.bind(job), true)
	jobs[k] = job

func finish_jobs() -> void:
	for job in jobs.values(): WorkerThreadPool.wait_for_task_completion(job.task)
	jobs.clear()

func tick() -> void:
	for k in jobs.keys():
		var job: Dictionary = jobs[k]
		if not WorkerThreadPool.is_task_completed(job.task): continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		jobs.erase(k)
		if not app.doc.terrain.tiles.has(k): continue
		mount(k, job)
		request(k)

func mount_all() -> void:
	finish_jobs()
	var wanted := []
	for k in app.doc.terrain.tiles:
		var job := describe(k)
		if shown(k, job): continue
		job.key = k
		wanted.append(job)
	if wanted.is_empty(): return
	var group := WorkerThreadPool.add_group_task(func(i: int): work(wanted[i]), wanted.size(), -1, true)
	WorkerThreadPool.wait_for_group_task_completion(group)
	for job in wanted: mount(job.key, job)

func mount(k: String, job: Dictionary) -> void:
	if tiles.has(k): unmount(k)
	var origin := MapperTerrain.coord(k)
	var body := StaticBody3D.new()
	body.set_meta("tile", job.tile)
	body.set_meta("map_kind", "terrain")
	body.position = Vector3(origin.x, job.z, -origin.y)
	body.collision_layer = 2
	body.collision_mask = 0
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, job.mesh.surface)
	mesh.surface_set_material(0, material)
	var view := MeshInstance3D.new()
	view.mesh = mesh
	body.add_child(view)
	var shape := CollisionShape3D.new()
	shape.shape = ConcavePolygonShape3D.new()
	shape.shape.set_faces(job.mesh.faces)
	body.add_child(shape)
	if collision:
		var line := MeshInstance3D.new()
		line.mesh = shape.shape.get_debug_mesh()
		line.material_override = app.line_material(MapperTheme.WARN)
		body.add_child(line)
	tiles[k] = body
	app.objects_root.add_child(body)

func ground(pos: Vector2i):
	var ignore: Array[RID] = []
	for b in tiles.values(): ignore.append(b.get_rid())
	var hit = app.world.pick_surface(Vector3(pos.x, baseline + 3.0, -pos.y), Vector3.DOWN, 6.0, ignore)
	if hit != null: return hit.y
	if not app.world.ready_manifest: return app.plane_height
	return null

func begin(mouse: Vector2, pick: bool):
	if app.world_tools.original:
		app.status(text("La carte d’origine est affichée. Reviens à ta version pour sculpter."))
		return
	if sampling:
		sample(mouse)
		return
	var point: Vector3 = app.surface_point(mouse)
	if pick or picking:
		level.value = point.y
		choose_tool(MapperTerrain.Tool.FLATTEN)
		return
	var current: Dictionary = app.doc.terrain
	var p: Array = current.points.get(MapperTerrain.key(Vector2i(roundi(point.x), roundi(-point.z))), [])
	baseline = point.y if p.is_empty() else p[0]
	drawing = true
	last = Vector2.INF
	hover(mouse)

func hover(mouse: Vector2):
	if app.world_tools.original or sampling:
		cursor.hide()
		return
	var point: Vector3 = app.surface_point(mouse)
	cursor.position = point + Vector3.UP * 0.06
	cursor.scale = Vector3.ONE * radius.value
	cursor.show()
	var pos := Vector2(point.x, -point.z)
	if not drawing or last.distance_to(pos) < 0.45: return
	var terrain: Dictionary = app.doc.terrain
	var working := terrain.duplicate(true)
	var start := pos if last == Vector2.INF else last
	var distance := start.distance_to(pos)
	if distance > 8.0:
		drawing = false
		app.status(MapperI18n.text("Le tracé est interrompu. Clique à nouveau pour continuer."))
		return
	var steps := maxi(1, roundi(distance / 0.55))
	for step in range(1, steps + 1):
		var dab := start.lerp(pos, float(step) / steps)
		var error := MapperTerrain.stamp(working, dab, radius.value, strength.value, tool, level.value, channel, ground)
		if not error.is_empty():
			drawing = false
			app.status(MapperI18n.text(error))
			return
	if working == terrain: return
	if last == Vector2.INF: app.doc.checkpoint()
	last = pos
	app.doc.terrain = working
	for k in tiles.keys():
		if not working.tiles.has(k): unmount(k)
	for k in working.tiles:
		# Half a diagonal, plus the neighbour whose slope follows the border.
		if (Vector2(MapperTerrain.coord(k)) + Vector2.ONE * 2.0).distance_to(pos) <= radius.value + distance + 4.0: request(k)
	update_stats()

func clear_all():
	if app.doc.terrain.tiles.is_empty(): return
	app.doc.checkpoint()
	app.doc.terrain = MapperTerrain.empty()
	sync()
	app.status(text("Terrain retiré · Ctrl+Z pour annuler"))

func start_sample():
	if sampling:
		stop_picking()
		return
	if app.live_world == null or not app.live_world.enabled:
		app.status(MapperI18n.text("Active le détail automatique pour prélever une texture."))
		refresh_tools()
		return
	sampling = true
	refresh_tools()
	cursor.hide()
	app.status(MapperI18n.text("Clique un sol détaillé de la ville, puis choisis sa texture."))

func sample(mouse: Vector2):
	stop_picking()
	var live = app.live_world
	var hit: Dictionary = live.pick_instance(app.cam.project_ray_origin(mouse), app.cam.project_ray_normal(mouse))
	var sources := {}
	var grounds := {}
	if not hit.is_empty():
		var model: String = live.world_records[hit.world_id].base.model
		for part in live.definitions.get(model, {}).get("parts", []):
			var mesh: Mesh = part.mesh
			for i in mesh.get_surface_count():
				var m := mesh.surface_get_material(i)
				if m == null or not m.has_meta("terrain_atlas"): continue
				grounds[str(m.get_meta("terrain_atlas"))] = true
		for digest in live.ground_digests(grounds.keys()):
			if MapperTerrain.valid_layer(digest + "/0", 0): sources[digest] = true
	if sources.is_empty():
		app.status(MapperI18n.text("Pas de texture de sol à cet endroit. Attends le détail ou vise un autre sol."))
		return
	var dialog: AcceptDialog = app.make_dialog(MapperI18n.text("Choisir le sol"))
	var list := ItemList.new()
	list.custom_minimum_size = Vector2(392, 330)
	list.max_columns = 4
	list.fixed_icon_size = Vector2i(84, 84)
	list.icon_mode = ItemList.ICON_MODE_TOP
	dialog.add_child(list)
	for digest in sources:
		for i in 4:
			var id := str(digest) + "/" + str(i)
			var img := MapperTerrainMesh.original(id)
			if img == null: continue
			img.resize(96, 96)
			var n := list.add_item(str(list.item_count+1), ImageTexture.create_from_image(img))
			list.set_item_metadata(n, id)
	if list.item_count == 0:
		dialog.queue_free()
		app.status(MapperI18n.text("Texture locale de terrain absente ou corrompue."))
		return
	list.select(0)
	dialog.confirmed.connect(func():
		if not list.get_selected_items().is_empty(): assign_layer(list.get_item_metadata(list.get_selected_items()[0]))
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func assign_layer(id: String):
	if app.doc.terrain.layers[channel] == id: return
	app.doc.checkpoint()
	app.doc.terrain.layers[channel] = id
	choose_tool(MapperTerrain.Tool.PAINT)
	sync()
