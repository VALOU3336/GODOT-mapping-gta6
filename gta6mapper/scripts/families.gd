class_name MapperFamilies
extends RefCounted

# The two hundred groups of the game catalogue, gathered in the families shown by the dock.
const LIST := [
	{"id": "vehicles", "name": "Véhicules", "icon": "car", "ranges": [[0, 44]]},
	{"id": "street", "name": "Rue", "icon": "sign", "ranges": [[102, 108], [150, 153], [155, 155], [162, 162], [165, 167], [170, 174]]},
	{"id": "fences", "name": "Clôtures", "icon": "fence", "ranges": [[84, 87], [149, 149], [156, 161], [163, 163]]},
	{"id": "building", "name": "Bâtiment", "icon": "building", "ranges": [[45, 53], [154, 154]]},
	{"id": "furniture", "name": "Mobilier", "icon": "sofa", "ranges": [[88, 100]]},
	{"id": "shops", "name": "Commerces", "icon": "shop", "ranges": [[54, 83], [196, 196]]},
	{"id": "leisure", "name": "Loisirs", "icon": "palm", "ranges": [[101, 101], [141, 148], [168, 168], [175, 176]], "titles": ["Végétation du littoral"]},
	{"id": "lights", "name": "Lumières", "icon": "lamp", "ranges": [[131, 140]]},
	{"id": "storage", "name": "Caisses", "icon": "crate", "ranges": [[109, 109], [164, 164], [177, 187], [193, 193]]},
	{"id": "story", "name": "Missions", "icon": "star", "ranges": [[110, 130], [188, 192], [194, 195]]},
	{"id": "people", "name": "Personnages", "icon": "person", "ranges": [[169, 169], [197, 203]]},
	{"id": "custom", "name": "Mes props", "icon": "cube", "ranges": []},
]

static func groups(index: int, titles: Array) -> Dictionary:
	var result := {}
	if index < 0: return result
	if LIST[index].id == "custom":
		for i in titles.size():
			if titles[i].title == MapperCustomProps.GROUP: result[i] = true
		return result
	for span in LIST[index].ranges:
		for i in range(span[0], span[1] + 1): result[i] = true
	# Groups added by the Mapper after those of the game catalogue.
	for title in LIST[index].get("titles", []):
		for i in titles.size():
			if titles[i].title == MapperI18n.text(title): result[i] = true
	return result

static func of_group(group: int, titles: Array) -> int:
	for i in LIST.size():
		if groups(i, titles).has(group): return i
	return -1
