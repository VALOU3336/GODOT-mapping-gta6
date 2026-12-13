class_name MapperCatalogue
extends RefCounted

var groups: Array = []
var total_models := 0
var by_name: Dictionary = {}
var favourites: Array = []
const ALIASES = {"barriere": "barrier", "beton": "concrete", "voiture": "car", "poubelle": "bin", "arbre": "tree", "chaise": "chair", "banc": "bench", "lampe": "light", "porte": "door", "cone": "cone"}

static func pretty_label(n: String) -> String:
	return n.replace("prop_am_", "").replace("prop_", "").replace("_", " ").capitalize()

func load_from(path: String) -> int:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary: return -1
	groups.clear()
	by_name.clear()
	total_models = 0
	var group_index := 0
	for g in data.get("groups", []):
		var items: Array = []
		for m in g.get("m", []):
			var nm = str(m.get("n", ""))
			var typ = "vehicle" if group_index < 45 else ("ped" if group_index >= 197 else "object")
			var e = {"name": nm, "key": str(m.get("k", "")), "dec": str(m.get("d", "")),
				"group": str(g.get("t", "")), "group_id": group_index, "type": typ,
				"label": pretty_label(nm), "verified": nm in ["prop_barrier_windsock_01a", "prop_am_25cent_01a", "comet7"]}
			items.append(e)
			by_name[nm] = e
			total_models += 1
		groups.append({"title": str(g.get("t", "")), "models": items})
		group_index += 1
	if FileAccess.file_exists("user://favourites.json"):
		var f = JSON.parse_string(FileAccess.get_file_as_string("user://favourites.json"))
		if f is Array: favourites = f
	return total_models

func search(q: String, group_id := -1, mode := 0, cached := {}) -> Array:
	var words = q.strip_edges().to_lower().replace("é", "e").replace("è", "e").split(" ", false)
	for i in words.size():
		if ALIASES.has(words[i]): words[i] = ALIASES[words[i]]
	var out = []
	for g in groups:
		for m in g.models:
			if group_id >= 0 and int(m.group_id) != group_id: continue
			if mode == 1 and not cached.has(m.name): continue
			if mode == 2 and m.name not in favourites: continue
			if mode == 3 and not m.verified: continue
			var hay = str(m.name) + " " + str(m.label).to_lower() + " " + str(m.group).to_lower()
			var matches = true
			for w in words:
				if not hay.contains(w): matches = false; break
			if matches: out.append(m)
	return out

func add_custom_models(models: Dictionary) -> void:
	if models.is_empty(): return
	if groups.is_empty() or groups.back().title != MapperCustomProps.GROUP:
		groups.append({"title": MapperCustomProps.GROUP, "models": []})
	for model in models:
		if by_name.has(model): continue
		var entry := {"name": model, "label": models[model].label, "type": "object", "group_id": groups.size() - 1,
			"group": MapperCustomProps.GROUP, "key": "", "dec": "", "custom": true, "verified": model == MapperCustomProps.SAMPLE}
		by_name[model] = entry
		groups.back().models.append(entry)
		total_models += 1

func toggle_favourite(model: String) -> void:
	if model in favourites: favourites.erase(model)
	else: favourites.append(model)
	var f = FileAccess.open("user://favourites.json", FileAccess.WRITE)
	if f != null: f.store_string(JSON.stringify(favourites))

