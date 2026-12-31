class_name MapperTerrain
extends RefCounted

# Project coordinates are game metres, Z up. A vertex shared by several
# tiles has only one record: initial ground Z, added height, four weights.
const SIZE := 4
const STRIDE := SIZE + 1
const MAX_TILES := 252 # 256 files minus three registries and one shared wind mesh.
const MAX_RISE := 16.0
const DEFAULTS := ["grass", "sand", "rock", "earth"]
enum Tool { RAISE, LOWER, FLATTEN, SMOOTH, PAINT, ERASE }

static func empty() -> Dictionary:
	return {"version": 1, "tiles": {}, "points": {}, "layers": DEFAULTS.duplicate()}

static func key(p: Vector2i) -> String:
	return "%d,%d" % [p.x, p.y]

static func coord(k: String) -> Vector2i:
	var xy := k.split(",")
	return Vector2i(int(xy[0]), int(xy[1]))

static func valid_layer(id: Variant, slot: int) -> bool:
	if not id is String: return false
	if id == DEFAULTS[slot]: return true
	return id.length() == 66 and id[64] == "/" and id[65] in ["0","1","2","3"] and id.left(64).is_valid_hex_number(false) and id == id.to_lower()

static func valid(data: Variant) -> bool:
	if not data is Dictionary or data.get("version") != 1 or not data.get("tiles") is Dictionary or not data.get("points") is Dictionary: return false
	if data.tiles.size() > MAX_TILES or data.points.size() > data.tiles.size() * STRIDE * STRIDE: return false
	if not data.get("layers") is Array or data.layers.size() != 4: return false
	for i in 4:
		if not valid_layer(data.layers[i], i): return false
	var seen := {}
	for k in data.tiles:
		if not k is String or k.length() > 13 or k.count(",") != 1 or not data.tiles[k] is bool or not data.tiles[k]: return false
		var origin := coord(k)
		if key(origin) != k or origin.x % SIZE or origin.y % SIZE: return false
		if absi(origin.x) > 19996 or absi(origin.y) > 19996: return false
		for y in STRIDE:
			for x in STRIDE:
				var id := key(origin + Vector2i(x, y))
				var p = data.points.get(id)
				if not MapperWorldEdit.numbers(p, 6, 2000.0) or p[1] < 0 or p[1] > MAX_RISE: return false
				var sum := 0.0
				for i in range(2, 6):
					if p[i] < 0 or p[i] > 1: return false
					sum += p[i]
				if absf(sum - 1.0) > 0.0001: return false
				seen[id] = true
	return seen.size() == data.points.size()

static func height(p: Array) -> float:
	return float(p[0]) + float(p[1]) + 0.025

static func tile_base(pos: Vector2) -> Vector2i:
	return Vector2i((pos / SIZE).floor()) * SIZE

static func add_tiles(data: Dictionary, centre: Vector2, radius: float, ground: Callable) -> String:
	var start := tile_base(centre - Vector2.ONE * radius)
	var end := tile_base(centre + Vector2.ONE * radius)
	var tiles := {}
	var additions := {}
	for j in range(start.y, end.y + 1, SIZE):
		for i in range(start.x, end.x + 1, SIZE):
			var origin := Vector2i(i, j)
			var k := key(origin)
			if data.tiles.has(k): continue
			if centre.distance_to(centre.clamp(Vector2(origin), Vector2(origin + Vector2i.ONE * SIZE))) >= radius: continue
			if absi(i) > 19996 or absi(j) > 19996 or data.tiles.size() + tiles.size() >= MAX_TILES:
				return "Zone hors limites ou budget de 252 carrés dépassé."
			tiles[k] = true
			for y in STRIDE:
				for x in STRIDE:
					var pos := origin + Vector2i(x, y)
					var id := key(pos)
					if data.points.has(id) or additions.has(id): continue
					var z = ground.call(pos)
					if not MapperWorldEdit.numeric(z) or absf(z) > 2000.0:
						return "Sol discontinu ou hors champ. Réduis le rayon ou charge la zone."
					additions[id] = [float(z), 0.0, 1.0, 0.0, 0.0, 0.0]
	data.tiles.merge(tiles)
	data.points.merge(additions)
	return ""

static func stamp(data: Dictionary, centre: Vector2, radius: float, strength: float, tool: int, target: float, layer: int, ground: Callable) -> String:
	if tool in [Tool.RAISE, Tool.PAINT, Tool.FLATTEN]:
		var problem := add_tiles(data, centre, radius, ground)
		if problem != "": return problem
	var changed := {}
	for j in range(floori(centre.y - radius), ceili(centre.y + radius) + 1):
		for i in range(floori(centre.x - radius), ceili(centre.x + radius) + 1):
			var pos := Vector2i(i, j)
			var id := key(pos)
			var dist := centre.distance_to(Vector2(pos))
			if dist >= radius or not data.points.has(id): continue
			var f := strength * (1.0 - smoothstep(0.0, radius, dist))
			var p: Array = data.points[id].duplicate()
			match tool:
				Tool.RAISE: p[1] += f
				Tool.LOWER: p[1] -= f
				Tool.FLATTEN: p[1] = lerpf(p[1], target - p[0] - 0.025, f)
				Tool.SMOOTH:
					var sum := 0.0
					for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
						sum += height(data.points.get(key(pos + direction), p))
					p[1] += (sum * 0.25 - height(p)) * f
				Tool.PAINT:
					for n in 4: p[n + 2] = lerpf(p[n + 2], float(n == layer), f)
				Tool.ERASE: p = [p[0], 0.0, 1.0, 0.0, 0.0, 0.0]
			p[1] = clampf(p[1], 0.0, MAX_RISE)
			changed[id] = p
	data.points.merge(changed, true)
	if tool == Tool.ERASE or tool == Tool.LOWER:
		prune(data, centre, radius)
	return ""

static func prune(data: Dictionary, centre: Vector2, radius: float) -> void:
	var keep := {}
	for k in data.tiles.keys():
		var origin := coord(k)
		var keys := {}
		var untouched := true
		var touched := false
		for y in STRIDE:
			for x in STRIDE:
				var pos := origin + Vector2i(x, y)
				var id := key(pos)
				var p: Array = data.points[id]
				keys[id] = true
				touched = touched or centre.distance_to(Vector2(pos)) < radius
				untouched = untouched and p[1] == 0 and p[2] == 1
		if untouched and touched: data.tiles.erase(k)
		else: keep.merge(keys)
	for id in data.points.keys():
		if not keep.has(id): data.points.erase(id)

static func tile(data: Dictionary, k: String) -> Dictionary:
	var origin := coord(k)
	var points := []
	var slopes := []
	var z := float(data.points[k][0])
	for y in STRIDE:
		for x in STRIDE:
			var at := origin + Vector2i(x, y)
			var p: Array = data.points[key(at)].duplicate()
			# Central differences on the global lattice keep border normals identical.
			for axis in [Vector2i.RIGHT, Vector2i.DOWN]:
				var before = data.points.get(key(at - axis))
				var after = data.points.get(key(at + axis))
				var delta := height(p if after == null else after) - height(p if before == null else before)
				slopes.append(delta * (0.5 if before != null and after != null else 1.0))
			p[0] -= z
			points.append(p)
	return {"points": points, "slopes": slopes, "layers": data.layers.duplicate(), "origin": [origin.x,origin.y], "version": 2}

static func placement(data: Dictionary, k: String) -> Dictionary:
	var origin := coord(k)
	return {"model": "terrain_" + k.sha256_text().left(16), "label": "Terrain " + k,
		"id": "terrain/" + k, "position": [origin.x, origin.y, data.points[k][0]],
		"scale": 1.0, "heading": 0.0, "collision": true, "damageable": false, "terrain": tile(data, k)}
