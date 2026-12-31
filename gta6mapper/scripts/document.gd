class_name MapperDocument
extends RefCounted

const MIN_SIZE_FACTOR := 0.25
const MAX_SIZE_FACTOR := 4.0

var objects: Array = []
var selection: Array = []
var world_edits: Dictionary = {}
var world_layers: Dictionary = {}
var plots: Array = []
var terrain := MapperTerrain.empty()
var undo_stack: Array = []
var redo_stack: Array = []
var seq := 1
var dirty := false
var path := ""
var error := ""
# Names the project whatever its file is called, so that an export knows its own earlier version.
var project_id := new_project_id()

static func new_project_id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()

static func valid_project_id(value: Variant) -> bool:
	if not value is String or value.length() != 32: return false
	for i in value.length():
		if not value[i] in "0123456789abcdef": return false
	return true

func snapshot() -> String:
	return JSON.stringify({"objects": objects, "selection": selection, "seq": seq, "world_edits": world_edits, "world_layers": world_layers, "plots": plots, "terrain": terrain, "project_id": project_id})

func checkpoint() -> void:
	undo_stack.append(snapshot())
	if undo_stack.size() > 100: undo_stack.pop_front()
	redo_stack.clear()
	dirty = true

func restore(s: String) -> void:
	var j = JSON.parse_string(s)
	objects = j.objects
	selection = j.selection
	seq = int(j.seq)
	world_edits = j.get("world_edits", {})
	world_layers = j.get("world_layers", {})
	plots = j.get("plots", [])
	terrain = j.get("terrain", MapperTerrain.empty())
	project_id = j.get("project_id", project_id)
	dirty = true

func undo() -> bool:
	if undo_stack.is_empty(): return false
	redo_stack.append(snapshot())
	restore(undo_stack.pop_back())
	return true

func redo() -> bool:
	if redo_stack.is_empty(): return false
	undo_stack.append(snapshot())
	restore(redo_stack.pop_back())
	return true

func get_object(id: String) -> Dictionary:
	for o in objects:
		if o.id == id: return o
	return {}

func add(model: Dictionary, pos: Array) -> Dictionary:
	while not get_object("o" + str(seq)).is_empty(): seq += 1
	var o = {"id": "o" + str(seq), "model": model.name, "pos": pos.duplicate(), "rot": 0.0,
		"type": model.get("type", "object"), "key": model.key, "dec": model.dec,
		"locked": false, "hidden": false, "enabled": true, "layer": "Mapping"}
	if model.get("custom", false): o.custom = true
	seq += 1
	objects.append(o)
	return o

func get_plot(id: String) -> Dictionary:
	for plot in plots:
		if plot.id == id: return plot
	return {}

func enabled_plots() -> Array:
	return plots.filter(func(plot): return plot.enabled)

func free_plot_id() -> String:
	var number := 1
	while not get_plot("p%d" % number).is_empty(): number += 1
	return "p%d" % number

func add_block(size: Vector3, pos: Array, label: String) -> Dictionary:
	var item := add({"name": label, "type": "editor_block", "key": "", "dec": ""}, pos)
	item.block_size = MapperWorldEdit.pack_vector(size)
	item.enabled = false
	item.layer = "Intérieur"
	return item

func load_text(text: String, catalogue: Dictionary) -> bool:
	error = ""
	var j = null
	if text.strip_edges().begins_with("{") or text.strip_edges().begins_with("["):
		var parser = JSON.new()
		if parser.parse(text) != OK:
			error = MapperI18n.text("JSON invalide : ") + parser.get_error_message()
			return false
		j = parser.data
	var rows = []
	if j is Dictionary:
		rows = j.get("objects", j.get("objs", j.get("placements", [])))
	elif j is Array: rows = j
	else:
		for line in text.split("\n"):
			var s = line.strip_edges()
			if s.is_empty() or s.begins_with("#"): continue
			var parts = s.split(" ", false)
			if parts.size() != 7:
				error = MapperI18n.text("Ligne placements.txt invalide")
				return false
			for i in range(1, 5):
				if not parts[i].is_valid_float():
					error = MapperI18n.text("Coordonnée ou cap invalide")
					return false
			rows.append({"dec": parts[0], "pos": [float(parts[1]), float(parts[2]), float(parts[3])],
				"rot": float(parts[4]), "type": "vehicle" if parts[5] == "1" else "object", "model": parts[6]})
	if not rows is Array:
		error = MapperI18n.text("Liste de placements invalide")
		return false
	var edits = j.get("world_edits", {}) if j is Dictionary else {}
	var layers = j.get("world_layers", {}) if j is Dictionary else {}
	if not edits is Dictionary or edits.size() > 10000 or not layers is Dictionary or layers.size() > 256:
		error = MapperI18n.text("Données d’édition du monde invalides")
		return false
	for id in edits:
		if not MapperWorldEdit.valid_record(str(id), edits[id], catalogue):
			error = MapperI18n.text("Modification du monde invalide : ") + str(id)
			return false
	for layer in layers:
		if str(layer).is_empty() or str(layer).length() > 80 or not layers[layer] is bool:
			error = MapperI18n.text("Calque du monde invalide")
			return false
	var areas = j.get("plots", []) if j is Dictionary else []
	var relief = j.get("terrain", MapperTerrain.empty()) if j is Dictionary else MapperTerrain.empty()
	if not MapperTerrain.valid(relief):
		error = MapperI18n.text("Données de terrain invalides")
		return false
	if not MapperPlot.valid_list(areas):
		error = MapperI18n.text("Parcelles à vider invalides")
		return false
	if rows.size() > 50000:
		error = MapperI18n.text("Limite du projet : 50 000 placements")
		return false
	var cleaned = []
	var ids = {}
	var next = 1
	for row in rows:
		if not row is Dictionary or not row.get("pos") is Array or row.pos.size() != 3:
			error = MapperI18n.text("Placement invalide : position XYZ requise")
			return false
		var model = str(row.get("model", ""))
		var block = row.get("block_size")
		if block != null:
			if not MapperWorldEdit.numbers(block, 3, 100.0):
				error = MapperI18n.text("Dimensions invalides pour un bloc intérieur")
				return false
			if minf(float(block[0]), minf(float(block[1]), float(block[2]))) < 0.02:
				error = MapperI18n.text("Dimensions invalides pour un bloc intérieur")
				return false
		if model.is_empty() or (block == null and not catalogue.has(model)):
			error = MapperI18n.text("Modèle inconnu : ") + model
			return false
		var p = []
		for v in row.pos:
			if not (v is float or v is int) or not is_finite(float(v)):
				error = MapperI18n.text("Coordonnées non finies")
				return false
			p.append(float(v))
		if not (row.get("rot", 0) is float or row.get("rot", 0) is int) or not is_finite(float(row.get("rot", 0))):
			error = MapperI18n.text("Cap invalide")
			return false
		var meta = catalogue[model] if block == null else {"type": "editor_block", "key": "", "dec": ""}
		# Catalogue's string keys remain exact above signed 64-bit / JS precision limits.
		var id = str(row.get("id", "o" + str(next)))
		while ids.has(id): id = "import_" + str(next) + "_" + str(ids.size())
		ids[id] = true
		cleaned.append({"id": id, "model": model, "pos": p, "rot": float(row.get("rot", 0)),
			"type": str(row.get("type", meta.get("type", "object"))), "key": meta.key, "dec": meta.dec,
			"locked": bool(row.get("locked", false)), "hidden": bool(row.get("hidden", false)),
			"enabled": bool(row.get("enabled", true)), "layer": str(row.get("layer", "Mapping"))})
		if meta.get("custom", false): cleaned.back().custom = true
		if block != null:
			cleaned.back().block_size = block
			cleaned.back().type = "editor_block"
			cleaned.back().enabled = false
		if row.has("size_factor"):
			var factor = row.size_factor
			if not meta.get("custom", false) or not valid_size_factor(factor):
				error = MapperI18n.text("Taille de prop personnalisé invalide : ") + model
				return false
			cleaned.back().size_factor = float(factor)
		for flag in ["prop_collision", "prop_damageable"]:
			if not row.has(flag): continue
			if not meta.get("custom", false) or not row[flag] is bool:
				error = MapperI18n.text("Réglage de prop personnalisé invalide : ") + model
				return false
			cleaned.back()[flag] = row[flag]
		var visual_basis = row.get("visual_basis")
		if visual_basis != null:
			if not visual_basis is Array or not MapperWorldEdit.valid_transform(visual_basis + [0.0, 0.0, 0.0]):
				error = MapperI18n.text("Orientation de placement invalide")
				return false
			cleaned.back().visual_basis = visual_basis
		next += 1
	objects = cleaned
	world_edits = edits
	world_layers = layers
	plots = areas
	terrain = relief
	for plot in plots:
		for item in plot.keep: item.model = item.model.to_lower()
	# A project saved before it had an identifier gets one from its content: the same each time it is opened.
	var known = j.get("project_id") if j is Dictionary else null
	project_id = known if valid_project_id(known) else text.sha256_text().left(32)
	selection.clear()
	seq = next + 1
	while not get_object("o" + str(seq)).is_empty(): seq += 1
	return true

func project_json(camera := {}) -> String:
	return JSON.stringify({"app": "gta6-mapper", "version": 3, "project_id": project_id, "objects": objects, "camera": camera, "world_edits": world_edits, "world_layers": world_layers, "plots": plots, "terrain": terrain}, "\t")

static func object_basis(item: Dictionary) -> Basis:
	var heading := Basis(Vector3.UP, deg_to_rad(float(item.rot)))
	if item.has("visual_basis"):
		heading *= MapperWorldEdit.unpack_transform(item.visual_basis + [0.0, 0.0, 0.0]).basis
	return heading.scaled(Vector3.ONE * size_factor(item))

static func valid_size_factor(value: Variant) -> bool:
	return (value is float or value is int) and float(value) >= MIN_SIZE_FACTOR and float(value) <= MAX_SIZE_FACTOR

static func size_factor(item: Dictionary) -> float:
	return float(item.get("size_factor", 1.0))

func placements_text() -> String:
	error = ""
	var lines = PackedStringArray()
	for o in objects:
		if o.has("block_size") or o.has("visual_basis") or o.get("custom", false) or not o.get("enabled", true): continue
		if o.type not in ["object", "vehicle"]:
			error = MapperI18n.text("Type non pris en charge par MapLoader : ") + str(o.type)
			return ""
		var dec = str(o.dec)
		if not _digits(dec) or dec.length() > 20 or (dec.length() == 20 and dec > "18446744073709551615"):
			error = MapperI18n.text("Clé décimale absente : ") + str(o.model)
			return ""
		lines.append("%s %.6f %.6f %.6f %.6f %s %s" % [dec, o.pos[0], o.pos[1], o.pos[2], o.rot, "1" if o.type == "vehicle" else "0", o.model])
	return "\n".join(lines) + ("\n" if not lines.is_empty() else "")

func _digits(s: String) -> bool:
	for c in s:
		if c < "0" or c > "9": return false
	return not s.is_empty()

static func write_atomic(file: String, text: String) -> Error:
	var err = DirAccess.make_dir_recursive_absolute(file.get_base_dir())
	if err != OK: return err
	var f = FileAccess.open(file + ".tmp", FileAccess.WRITE)
	if f == null: return FileAccess.get_open_error()
	f.store_string(text)
	f.close()
	return DirAccess.rename_absolute(file + ".tmp", file)
