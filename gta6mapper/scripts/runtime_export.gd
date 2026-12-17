class_name MapperRuntimeExport
extends RefCounted

const HEADER = "MAPLOADER_WORLD 1"
const FILE = "mapping.rmp"
const MAX_ENTRIES = 8192
const DEFAULT_RADIUS = 0.9
const MIN_RADIUS = 0.2
const EDIT = preload("res://scripts/world_edit.gd")

static func point_to_game(v: Vector3) -> Array:
	return [v.x, -v.z, v.y]

static func safe_token(value: String, size_limit := 96) -> bool:
	if value.is_empty() or value.length() > size_limit: return false
	for i in value.length():
		var c := value.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 or c == 45):
			return false
	return true

static func stock_name(label: String) -> String:
	var name := label.strip_edges().to_lower()
	for extension in [".#ft", ".#dr", ".zft", ".zdr", ".ift", ".idr"]:
		if name.ends_with(extension):
			name = name.trim_suffix(extension)
			break
	if not safe_token(name) or (name.length() == 8 and name.is_valid_hex_number()): return ""
	return name

static func key_valid(key: String) -> bool:
	if key.is_empty() or key.length() > 20: return false
	var nonzero := false
	for i in key.length():
		var c := key.unicode_at(i)
		if c < 48 or c > 57: return false
		if c != 48: nonzero = true
	return nonzero and (key.length() < 20 or key <= "18446744073709551615")

static func spawn_text(key: String, position: Array, heading: float, type_id: int, name: String) -> String:
	return "%s %.6f %.6f %.6f %.6f %d %s" % [key, position[0], position[1], position[2], fposmod(heading, 360.0), type_id, name]

static func nearby_mask_radius(id: String, edit: Dictionary, nearby: Dictionary, edits: Dictionary) -> float:
	var at := EDIT.unpack_transform(edit.origin).origin
	var radius := DEFAULT_RADIUS
	for other in nearby.get(edit.model, []):
		if other.id == id: continue
		var distance := at.distance_to(other.at)
		if distance > DEFAULT_RADIUS: continue
		if edits.has(other.id):
			var other_edit: Dictionary = edits[other.id]
			# Coincident edits of the same model are still ambiguous when only one
			# is active. The caller passes only active masks in this table.
			if other_edit.get("solid_mask", false) and distance < 0.01: continue
		radius = minf(radius, distance - 0.05)
	return radius

static func build(doc: MapperDocument, catalogue: Dictionary, world_records := {}, native_edits := {}, include_props := false) -> Dictionary:
	var lines := PackedStringArray([HEADER])
	var legacy := PackedStringArray()
	var placements := []
	var skipped := PackedStringArray()
	var props := []
	var prop_errors := PackedStringArray()
	var stock_dependencies := {}
	var masks := 0
	var swaps := 0
	for o in doc.objects:
		if o.has("block_size"):
			skipped.append(MapperI18n.text("%s · bloc intérieur") % o.model)
			continue
		if not o.get("enabled", true): continue
		var model := str(o.model)
		var meta: Dictionary = catalogue.get(model, {})
		if include_props and meta.get("custom", false):
			if o.has("visual_basis") or not EDIT.numbers(o.pos, 3, 20000.0) or not EDIT.numeric(o.rot) or not MapperDocument.valid_size_factor(MapperDocument.size_factor(o)):
				prop_errors.append(MapperI18n.text("%s · position, inclinaison ou taille non exportable") % meta.label)
			else:
				props.append({"id": o.id, "model": model, "label": meta.label, "position": o.pos,
					"heading": fposmod(float(o.rot), 360.0), "scale": MapperDocument.size_factor(o),
					"collision": o.get("prop_collision", true), "damageable": o.get("prop_damageable", false)})
			continue
		if o.has("visual_basis"):
			skipped.append(MapperI18n.text("%s · échelle ou inclinaison conservée dans le projet") % o.model)
			continue
		if meta.get("custom", false):
			var reason := MapperI18n.text("utilise Tester en jeu dans l’inspecteur") if model == MapperCustomProps.SAMPLE else MapperI18n.text("ressource de jeu à préparer")
			skipped.append("%s · %s" % [meta.label, reason])
			continue
		var key := str(o.dec)
		if o.type not in ["object", "vehicle"] or not key_valid(key) or not safe_token(model):
			skipped.append(MapperI18n.text("%s · modèle ou type incompatible") % model)
			continue
		if not EDIT.numbers(o.pos, 3, 20000.0) or not EDIT.numeric(o.rot):
			skipped.append(MapperI18n.text("%s · position ou cap hors limites") % model)
			continue
		var heading := fposmod(float(o.rot), 360.0)
		var row := spawn_text(key, o.pos, heading, 1 if o.type == "vehicle" else 0, model)
		lines.append("A a%s %s" % [str(o.id).sha256_text().left(24), row])
		stock_dependencies[model.to_lower()] = true
		stock_dependencies[key] = true
		legacy.append(row)
		placements.append({"id": placements.size() + 1, "model": model, "pos": o.pos, "rot": heading})

	var nearby := {}
	for record in world_records.values():
		var base: Dictionary = record.base
		if not nearby.has(base.model): nearby[base.model] = []
		nearby[base.model].append({"id": record.id, "at": EDIT.unpack_transform(base.origin).origin})
	var active_masks := {}
	for id in doc.world_edits:
		var action: Dictionary = doc.world_edits[id]
		if EDIT.active(action, doc.world_layers) and (action.removed or action.hidden):
			active_masks[id] = {"solid_mask": true}
	var emitted_masks := {}
	var world_ids := doc.world_edits.keys()
	world_ids.sort()
	for id in world_ids:
		var edit: Dictionary = doc.world_edits[id]
		if not EDIT.active(edit, doc.world_layers): continue
		var mask_only: bool = edit.removed or edit.hidden
		var base := EDIT.unpack_transform(edit.origin)
		var pose := EDIT.effective_transform(edit)
		var edited_geometry: bool = not edit.cuts.is_empty() or not EDIT.vector(edit.scale).is_equal_approx(Vector3.ONE)
		var changed: bool = edit.replacement != "" or not EDIT.vector(edit.offset).is_zero_approx() or not is_zero_approx(fposmod(float(edit.yaw), 360.0))
		if not mask_only and not edited_geometry and not changed: continue
		var model := stock_name(str(edit.label))
		var original := point_to_game(base.origin)
		if model == "" or not EDIT.numbers(original, 3, 20000.0):
			skipped.append(MapperI18n.text("%s · modèle d’origine non identifiable") % edit.label)
			continue
		var radius := nearby_mask_radius(str(id), edit, nearby, active_masks)
		if radius < MIN_RADIUS:
			skipped.append(MapperI18n.text("%s · deux instances trop proches pour être distinguées") % edit.label)
			continue
		var runtime_id := "w" + str(id).sha256_text().left(24)
		var origin_text := "%s %.6f %.6f %.6f %.6f" % [model, original[0], original[1], original[2], radius]
		if mask_only:
			if emitted_masks.has(origin_text): continue
			lines.append("H %s %s" % [runtime_id, origin_text])
			stock_dependencies[model] = true
			emitted_masks[origin_text] = true
			masks += 1
			continue
		if edited_geometry:
			if not native_edits.has(id): skipped.append(MapperI18n.text("%s · découpe ou changement de dimensions") % edit.label)
			continue
		var destination := point_to_game(pose.origin)
		if not EDIT.numbers(destination, 3, 20000.0) or not upright(pose.basis):
			skipped.append(MapperI18n.text("%s · seuls la position et le cap horizontal sont exportables") % edit.label)
			continue
		if edit.replacement == "" and not (model.begins_with("prop_") or model.begins_with("veg_") or model.begins_with("prefab_")):
			skipped.append(MapperI18n.text("%s · le modèle statique ne peut pas être recréé comme prop") % edit.label)
			continue
		var replacement := str(edit.replacement)
		var new_model: Dictionary = catalogue.get(replacement, {})
		var key := "0"
		if replacement != "":
			key = str(new_model.get("dec", ""))
			if new_model.get("type") != "object" or not safe_token(replacement) or not key_valid(key):
				skipped.append(MapperI18n.text("%s · remplacement incompatible") % edit.label)
				continue
		var new_name := model if replacement == "" else replacement
		var cap := rad_to_deg(pose.basis.get_euler().y)
		lines.append("R %s %s %s" % [runtime_id, origin_text, spawn_text(key, destination, cap, 0, new_name)])
		stock_dependencies[model] = true
		stock_dependencies[new_name.to_lower()] = true
		if key != "0": stock_dependencies[key] = true
		swaps += 1
	var error := "" if lines.size() + int(not props.is_empty()) <= MAX_ENTRIES + 1 else MapperI18n.text("Le chargeur accepte 8 192 opérations par export.")
	if not prop_errors.is_empty(): error = "\n".join(prop_errors)
	return {"package": "\n".join(lines) + "\n", "placements": placements, "legacy": "\n".join(legacy) + ("\n" if not legacy.is_empty() else ""),
		"masks": masks, "swaps": swaps, "skipped": skipped, "props": props, "stock_dependencies": stock_dependencies,
		"error": error, "count": lines.size() - 1}

static func upright(basis: Basis) -> bool:
	return basis.y.distance_to(Vector3.UP) < 0.015 and absf(basis.x.y) < 0.015 and absf(basis.z.y) < 0.015 		and absf(basis.x.length() - 1.0) < 0.015 and absf(basis.z.length() - 1.0) < 0.015 		and absf(basis.determinant() - 1.0) < 0.035

static func save_package(folder: String, data: Dictionary, name: String) -> Dictionary:
	if not str(data.error).is_empty(): return {"error": ERR_INVALID_DATA, "mirrors": OK}
	# The running loader consumes this one atomic file. The two legacy exports
	# remain available for other tools without splitting the live transaction.
	var error := MapperDocument.write_atomic(folder + "/" + FILE, str(data.package))
	if error != OK: return {"error": error, "mirrors": OK}
	var mirrors := MapperDocument.write_atomic(folder + "/placements.txt", str(data.legacy))
	var other := MapperDocument.write_atomic(folder + "/placements.json", JSON.stringify({"version": 1, "name": name, "placements": data.placements}, "\t"))
	return {"error": OK, "mirrors": mirrors if mirrors != OK else other}
