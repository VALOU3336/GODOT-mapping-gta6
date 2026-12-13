class_name MapperModels
extends RefCounted

const CACHE_DIR := "/mapping_app/previews"

static func glb_candidates(model: String) -> Array:
	var directory := MapperPaths.root() + CACHE_DIR
	return [
		directory + "/windsock/levels.rpf/levels/americas/props/industrial/am_airport.rpf/" + model + ".zdr.glb",
		directory + "/p25cent/levels.rpf/levels/americas/props/level_design/am_ld_ped.rpf/" + model + ".zft.glb",
		directory + "/comet7/levels.rpf/levels/americas/vehicles/vehicles_cars_sport.rpf/" + model + ".zft.glb",
	]

static func find_glb(model: String) -> String:
	var directory := MapperPaths.root() + CACHE_DIR
	var flat: String = directory + "/ondemand/" + model + ".glb"
	if FileAccess.file_exists(flat):
		return flat
	for sub in ["windsock", "p25cent", "comet7", "rb01a", "rb02a", "rb03a", "rope", "conc"]:
		var hits: Array = _scan_glb(directory + "/" + sub, model)
		for h in hits:
			return h
	return ""
static func _scan_glb(dir: String, model: String) -> Array:
	var out: Array = []
	var da := DirAccess.open(dir)
	if da == null:
		return out
	for f in da.get_files():
		if f.ends_with(model + ".zdr.glb") or f.ends_with(model + ".zft.glb"):
			out.append(dir + "/" + f)
	for d in da.get_directories():
		out.append_array(_scan_glb(dir + "/" + d, model))
	return out

static func import_glb(path: String) -> Node:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err: Error = doc.append_from_file(path, state)
	if err != OK:
		return null
	return doc.generate_scene(state)

static func find_entry(model: String) -> String:
	return ""
