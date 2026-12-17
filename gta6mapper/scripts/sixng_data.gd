extends RefCounted

const LABELS := {
	"placements": "Placements", "paths": "Réseau routier", "lights": "Lumières",
	"interiors": "Intérieurs", "collision": "Collisions", "navmesh": "Navmesh",
}
const COLORS := {
	"placements": Color("#ffc46a"), "paths": Color("#6addff"), "lights": Color("#fff47b"),
	"interiors": Color("#dc9aff"), "collision": Color("#ff8c70"), "navmesh": Color("#7dffbd"),
}
const SOURCES := {
	"placements": ["placements", "index.jsonl"], "paths": ["paths", "graph.json"],
	"lights": ["lights", "world.jsonl"], "interiors": ["placements", "interiors.jsonl"],
	"collision": ["collision", "index.jsonl"], "navmesh": ["navmesh", "index.jsonl"],
}
const MAX_RECORDS := 12000
const MAX_ROAD_SEGMENTS := 32000
const MAX_JSON := 96 * 1024 * 1024
const MAX_GLB := 64 * 1024 * 1024

var region: Rect2
var records: Dictionary = {}
var sources: Array[String] = []
var notices: Array[String] = []
var roads := PackedVector3Array()
var truncated: Dictionary = {}
var catalogue_by_hash: Dictionary = {}

static func load_folder(folder: String, area: Rect2, model_names: PackedStringArray,
		shared := "", types := PackedStringArray()) -> Dictionary:
	return new().read_folder(folder, area, model_names, shared, types)

func read_folder(folder: String, area: Rect2, model_names := PackedStringArray(),
		shared := "", types := PackedStringArray()) -> Dictionary:
	region = area
	for model in model_names:
		var hash := "%08x" % joaat(model)
		catalogue_by_hash[hash] = "" if catalogue_by_hash.has(hash) else model
	for kind in LABELS:
		records[kind] = []
		if not types.is_empty() and kind not in types:
			continue
		var source: Array = SOURCES[kind]
		var parent := shared if not shared.is_empty() and kind in ["paths", "interiors"] else folder
		for path in find_sources(parent.path_join(source[0]), source[1], 0):
			if kind not in sources:
				sources.append(kind)
			if kind == "paths":
				read_roads(path)
			else:
				read_lines(path, read_record.bind(kind, path.get_base_dir()))
		if truncated.has(kind):
			notices.append(MapperI18n.text("Limite d’affichage atteinte · ") + LABELS[kind])
	return {"records": records, "sources": sources, "roads": roads, "notices": notices, "area": region}

static func find_sources(folder: String, name: String, depth: int) -> Array[String]:
	var found: Array[String] = []
	if FileAccess.file_exists(folder.path_join(name)):
		found.append(folder.path_join(name))
	if depth >= 5:
		return found
	var directory := DirAccess.open(folder)
	if directory == null:
		return found
	var names := directory.get_directories()
	names.sort()
	for child in names:
		if not child.begins_with(".") and not directory.is_link(child):
			found.append_array(find_sources(folder.path_join(child), name, depth + 1))
	return found

func read_lines(path: String, receive: Callable) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		notices.append(MapperI18n.text("Fichier illisible · ") + path.get_file())
		return
	var bad := 0
	var parser := JSON.new()
	while file.get_position() < file.get_length():
		var line := file.get_line()
		if line.strip_edges().is_empty():
			continue
		if parser.parse(line) != OK or not parser.data is Dictionary:
			bad += 1
			continue
		if not receive.call(parser.data):
			break
	if bad:
		notices.append(MapperI18n.text("%d lignes illisibles · %s") % [bad, path.get_file()])

func read_record(row: Dictionary, kind: String, dir: String) -> bool:
	match kind:
		"placements":
			read_placements(row, dir)
		"lights":
			if row.get("space", "world") == "world":
				add_point(kind, row, point(row.get("p")), ["archetype", "map", "light"])
		"interiors":
			add_point(kind, row, point(row.get("position")), ["name", "archetype", "map", "instance"], bounds(row.get("bbox_world")))
		"collision", "navmesh":
			var box := bounds(row.get("bbox"))
			var mesh_file := indexed_file(dir, row.get("file"), "glb")
			if not box.is_empty() and intersects_box(box) and not mesh_file.is_empty():
				var center: Vector3 = (box[0] + box[1]) * 0.5
				add_record(kind, row, center, ["id"], box, mesh_file)
	return not truncated.has(kind)

func read_placements(index: Dictionary, dir: String) -> void:
	var space = index.get("space", "world")
	if space not in ["world", "world+interior", ""]:
		return
	var box := bounds(index.get("bbox"))
	if not box.is_empty() and not intersects_box(box):
		return
	var file := indexed_file(dir, index.get("file"), "json")
	var doc = read_json(file, 32 * 1024 * 1024)
	if not doc is Dictionary or not doc.get("entities") is Array:
		notices.append(MapperI18n.text("Placements illisibles · ") + text(index.get("id")))
		return
	if doc.get("space", "world") not in ["world", "world+interior", ""]:
		return
	for entity in doc.entities:
		if not entity is Dictionary or entity.get("interior") != null:
			continue
		if entity.get("render", true) == false and entity.get("render_reason") != "placeholder":
			continue
		var position := point(entity.get("position"))
		if in_area(position):
			var metadata := {"map": doc.get("id", index.get("id"))}
			for key in ["name", "model_id", "archetype", "hash64", "guid", "rotation_world", "scale_xy", "scale_z", "lod", "tint_row", "render_reason"]:
				if entity.has(key):
					metadata[key] = entity[key]
			var hash := archetype_key(entity.get("archetype"))
			if not hash.is_empty():
				metadata["archetype_hex"] = hash
				if not catalogue_by_hash.get(hash, "").is_empty():
					metadata["catalogue_name"] = catalogue_by_hash[hash]
			add_record("placements", metadata, position,
				["name", "catalogue_name", "model_id", "archetype_hex", "archetype", "hash64", "map", "guid"])
		if truncated.has("placements"):
			break

func read_roads(path: String) -> void:
	var graph = read_json(path)
	if not graph is Dictionary or not graph.get("nodes") is Array or not graph.get("links") is Array:
		notices.append(MapperI18n.text("Graphe routier illisible · ") + path.get_base_dir().get_file())
		return
	var points := PackedVector3Array()
	points.resize(graph.nodes.size())
	for i in graph.nodes.size():
		var node = graph.nodes[i]
		var position := point(node.get("p")) if node is Dictionary else Vector3.INF
		points[i] = position
		if in_area(position):
			var metadata := {"nœud": i}
			for key in ["street_text", "street_label", "street", "road_class_name", "speed", "num_links", "address"]:
				if node.has(key):
					metadata[key] = node[key]
			add_record("paths", metadata, position, ["street_text", "street_label", "road_class_name", "street", "nœud"])
	var unique := {}
	var prism := AABB(Vector3(region.position.x, region.position.y, -1000001),
		Vector3(region.size.x, region.size.y, 2000002))
	for link in graph.links:
		if not link is Dictionary:
			continue
		var a := array_index(link.get("from"), points.size())
		var b := array_index(link.get("to"), points.size())
		if a < 0 or b < 0 or a == b:
			continue
		var p := points[a]
		var q := points[b]
		if not p.is_finite() or not q.is_finite():
			continue
		var clipped_start = p if in_area(p) else prism.intersects_segment(p, q)
		var clipped_end = q if in_area(q) else prism.intersects_segment(q, p)
		if clipped_start == null or clipped_end == null or clipped_start == clipped_end:
			continue
		var edge := Vector2i(mini(a, b), maxi(a, b))
		if unique.has(edge):
			continue
		if roads.size() >= MAX_ROAD_SEGMENTS * 2:
			truncated["paths"] = true
			break
		unique[edge] = true
		roads.append(to_godot(clipped_start) + Vector3.UP * 0.2)
		roads.append(to_godot(clipped_end) + Vector3.UP * 0.2)

func add_point(kind: String, row: Dictionary, position: Vector3, labels: Array, box: Array = []) -> void:
	if not in_area(position) and (box.is_empty() or not intersects_box(box)):
		return
	if not position.is_finite():
		position = (box[0] + box[1]) * 0.5
	var keys: Array = ["map", "archetype", "instance", "interior_file", "collision_id", "light", "type",
		"intensity", "range", "colour", "interior_map", "dir", "time_flags", "night_only", "rooms"]
	var metadata := {}
	for key in keys:
		if row.has(key):
			metadata[key] = row[key] if key != "rooms" or not row[key] is Array else row[key].size()
	add_record(kind, metadata, position, labels, box)

func add_record(kind: String, row: Dictionary, position: Vector3, labels: Array, box: Array = [], file := "") -> void:
	if records[kind].size() >= MAX_RECORDS:
		truncated[kind] = true
		return
	var tokens := PackedStringArray()
	for key in labels:
		var value := text(row.get(key))
		if not value.is_empty():
			tokens.append(value)
	var name: String = tokens[0] if not tokens.is_empty() else LABELS[kind]
	records[kind].append({"kind": kind, "name": name, "search": " ".join(tokens).to_lower(),
		"position": position, "details": row, "bounds": box, "file": file})

func in_area(position: Vector3) -> bool:
	return position.is_finite() and position.x >= region.position.x and position.x <= region.end.x \
		and position.y >= region.position.y and position.y <= region.end.y

func intersects_box(box: Array) -> bool:
	var a: Vector3 = box[0]
	var b: Vector3 = box[1]
	return a.x <= region.end.x and b.x >= region.position.x and a.y <= region.end.y and b.y >= region.position.y

static func to_godot(position: Vector3) -> Vector3:
	return Vector3(position.x, position.z, -position.y)

static func point(value: Variant) -> Vector3:
	if not value is Array or value.size() != 3:
		return Vector3.INF
	for v in value:
		if not (v is float or v is int) or not is_finite(float(v)) or absf(float(v)) > 1000000.0:
			return Vector3.INF
	return Vector3(value[0], value[1], value[2])

static func bounds(value: Variant) -> Array:
	if not value is Array or value.size() != 2:
		return []
	var a := point(value[0])
	var b := point(value[1])
	return [a.min(b), a.max(b)] if a.is_finite() and b.is_finite() else []

static func indexed_file(dir: String, value: Variant, extension: String) -> String:
	if not value is String:
		return ""
	# SixNG writes a path relative to the export root. The entry is beside its index.
	var leaf: String = value.replace("\\", "/").get_file()
	if leaf.contains(":") or leaf.get_extension().to_lower() != extension:
		return ""
	return dir.path_join(leaf)

static func read_json(path: String, byte_limit := MAX_JSON) -> Variant:
	if path.is_empty():
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > byte_limit:
		return null
	return JSON.parse_string(file.get_as_text())

static func array_index(value: Variant, count: int) -> int:
	if not (value is int or value is float) or not is_finite(float(value)):
		return -1
	return int(value) if value >= 0 and value < count and value == floorf(value) else -1

static func text(value: Variant) -> String:
	if value is String:
		return value
	return str(value) if value is int or value is float else ""

static func archetype_key(value: Variant) -> String:
	if value is String:
		var key: String = value.to_lower().trim_prefix("0x")
		return key if key.length() == 8 and key.is_valid_hex_number(false) else ""
	var number := array_index(value, 0x100000000)
	return "%08x" % number if number >= 0 else ""

static func joaat(name: String) -> int:
	const UINT32_MASK := 0xffffffff
	var hash := 0
	for byte in name.to_lower().to_utf8_buffer():
		hash += byte
		hash = (hash + (hash << 10)) & UINT32_MASK
		hash ^= hash >> 6
	hash = (hash + (hash << 3)) & UINT32_MASK
	hash ^= hash >> 11
	return (hash + (hash << 15)) & UINT32_MASK

static func bbox_arg(area: Rect2) -> String:
	return "--bbox=%.0f,%.0f,%.0f,%.0f" % [floorf(area.position.x), floorf(area.position.y), ceilf(area.end.x), ceilf(area.end.y)]
