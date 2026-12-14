extends SceneTree

const Props = preload("res://scripts/custom_props.gd")
var error := ""
var atlas: Image
var models := []
var collision_groups := []
var grid_used := false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		quit(2)
		return
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var output := args[0].get_base_dir()
	var grid := int(plan.get("grid", 0))
	for item in plan.props:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(item.path, state) != OK:
			error = "%s · GLB illisible" % item.label
			break
		var node := doc.generate_scene(state)
		if not node is Node3D:
			if node != null: node.free()
			error = "%s · scène 3D introuvable" % item.label
			break
		var geometry := {"positions": PackedVector3Array(), "uvs": PackedVector2Array(), "indices": PackedInt32Array()}
		collect(node, Transform3D.IDENTITY, geometry)
		node.free()
		if not error.is_empty() or geometry.indices.is_empty():
			error = "%s · %s" % [item.label, error if not error.is_empty() else "aucun triangle"]
			break
		var size := float(item.scale)
		var angle := deg_to_rad(float(item.heading))
		var rotation := Basis(Vector3.UP, angle)
		var delta := point(item.position) - point(plan.anchor)
		var local_positions: PackedVector3Array = geometry.positions
		var unique := topology(local_positions, geometry.indices)
		for i in local_positions.size(): local_positions[i] = rotation * (local_positions[i] * size) + delta
		geometry.positions = local_positions
		collision_groups.append(component_boxes(unique, geometry.positions))
		var mesh := weld(geometry)
		var importer := ImporterMesh.new()
		importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, mesh)
		importer.generate_lods(25.0, 60.0, [])
		var levels := [mesh[Mesh.ARRAY_INDEX]]
		for i in importer.get_surface_lod_count(0): levels.append(importer.get_surface_lod_indices(0, i))
		levels.sort_custom(func(a, b): return a.size() > b.size())
		print("%s · triangles %s" % [item.label, str(levels.map(func(i): return i.size() / 3))])
		var fallback := []
		if plan.has("grid_levels"):
			for level in 3:
				var detail := int(plan.grid_levels[level])
				fallback.append(cluster_mesh(geometry, detail, false) if detail > 0 else mesh)
		elif grid > 0:
			for level in 3:
				fallback.append(cluster_mesh(geometry, maxi(2, grid - mini(level, 1)), level > 0 and plan.get("distant_palette", false)))
		models.append({"mesh": importer.get_surface_arrays(0), "levels": levels, "fallback": fallback})
	if error.is_empty():
		for i in 3:
			var path := output.path_join("lod%d.glb" % i)
			var triangles := write_lod(path, i, int(plan.get("lod_shift", 0)), int(plan.get("small_lod", -1)))
			if triangles < 1:
				error = "Impossible d’écrire le LOD %d." % i
				break
			print("LOD %d · %d triangles" % [i, triangles])
	if error.is_empty() and (atlas == null or atlas.save_png(output.path_join("props-albedo.png")) != OK):
		error = "Impossible d’écrire la texture diffuse."
	var requested := 0
	var lines := PackedStringArray()
	if error.is_empty():
		for group in collision_groups: requested += group.size()
		var slots := int(plan.get("collision_slots", 12))
		if collision_groups.size() > slots:
			error = "Impossible de réserver une collision par prop dans la ressource."
		else:
			lines = collision_rows(collision_groups, requested, slots)
	if error.is_empty():
		if MapperDocument.write_atomic(output.path_join("collisions.txt"), "\n".join(lines)) != OK:
			error = "Impossible d’écrire les volumes de collision."
	var result := {"error": error, "requested_collisions": requested, "collision_count": lines.size(), "grid_used": grid_used}
	var saved := MapperDocument.write_atomic(output.path_join("mesh-result.json"), JSON.stringify(result))
	quit(0 if error.is_empty() and saved == OK else 1)

func point(p: Array) -> Vector3:
	return Vector3(p[0], p[2], -p[1])

func collect(node: Node, xf: Transform3D, geometry: Dictionary) -> void:
	if not error.is_empty(): return
	if node is Node3D: xf *= node.transform
	if node is MeshInstance3D and node.mesh != null:
		var mesh: Mesh = node.mesh
		for i in mesh.get_surface_count():
			var material := mesh.surface_get_material(i) as StandardMaterial3D
			if material == null or material.albedo_texture == null or not material.albedo_color.is_equal_approx(Color.WHITE) or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				error = "un matériau opaque avec texture diffuse est requis"
				return
			var image := material.albedo_texture.get_image()
			if image == null or image.is_empty() or image.get_width() > 4096 or image.get_height() > 4096:
				error = "texture diffuse illisible ou trop grande"
				return
			if image.is_compressed() and image.decompress() != OK:
				error = "texture diffuse illisible"
				return
			image.convert(Image.FORMAT_RGBA8)
			image.clear_mipmaps()
			if atlas == null: atlas = image
			elif atlas.get_size() != image.get_size() or atlas.get_data() != image.get_data():
				error = "les props du lot doivent partager la même texture diffuse"
				return
			var arrays := mesh.surface_get_arrays(i)
			var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var texcoords = arrays[Mesh.ARRAY_TEX_UV]
			var indices = arrays[Mesh.ARRAY_INDEX]
			if mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES or texcoords == null or texcoords.size() != positions.size():
				error = "les triangles doivent avoir des coordonnées de texture"
				return
			if indices == null or indices.is_empty(): indices = range(positions.size())
			if indices.size() % 3 != 0:
				error = "indices de triangles invalides"
				return
			var base: int = geometry.positions.size()
			var addition := PackedVector3Array()
			addition.resize(positions.size())
			for j in positions.size(): addition[j] = xf * positions[j]
			geometry.positions.append_array(addition)
			for uv in texcoords:
				geometry.uvs.append(Vector2(uv.x, 0.5) if image.get_height() == 1 else uv)
			for j in range(0, indices.size(), 3):
				geometry.indices.append(indices[j] + base)
				geometry.indices.append(indices[j + (2 if xf.basis.determinant() < 0 else 1)] + base)
				geometry.indices.append(indices[j + (1 if xf.basis.determinant() < 0 else 2)] + base)
	for child in node.get_children(): collect(child, xf, geometry)

func parent(parents: PackedInt32Array, id: int) -> int:
	while parents[id] != id: id = parents[id]
	return id

func topology(positions: PackedVector3Array, indices: PackedInt32Array) -> PackedInt32Array:
	var by_point := {}
	var parents := PackedInt32Array()
	parents.resize(positions.size())
	for i in positions.size():
		var key := positions[i].snapped(Vector3.ONE * 0.0001)
		if not by_point.has(key): by_point[key] = i
		parents[i] = by_point[key]
	for i in range(0, indices.size(), 3):
		var root_id := parent(parents, indices[i])
		parents[parent(parents, indices[i + 1])] = root_id
		parents[parent(parents, indices[i + 2])] = root_id
	for i in parents.size(): parents[i] = parent(parents, i)
	return parents

func component_boxes(parents: PackedInt32Array, positions: PackedVector3Array) -> Array:
	var components := {}
	for i in positions.size():
		var p := positions[i]
		components[parents[i]] = components[parents[i]].expand(p) if components.has(parents[i]) else AABB(p, Vector3.ZERO)
	var boxes := components.values()
	boxes.sort_custom(func(a, b): return a.get_volume() > b.get_volume())
	# Keep small isolated parts inside the nearest volume if all slots are used.
	while boxes.size() > 3:
		var small: AABB = boxes.pop_back()
		var nearest := 0
		for i in range(1, boxes.size()):
			if boxes[i].get_center().distance_squared_to(small.get_center()) < boxes[nearest].get_center().distance_squared_to(small.get_center()): nearest = i
		boxes[nearest] = boxes[nearest].merge(small)
	return boxes

func collision_rows(groups: Array, count: int, slots: int) -> PackedStringArray:
	# Merge within a placement so an empty passage between two props stays empty.
	while count > slots:
		var best_cost := INF
		var best: Array = []
		var first := 0
		var second := 0
		for group in groups:
			for i in group.size():
				for j in range(i + 1, group.size()):
					var a: AABB = group[i]
					var b: AABB = group[j]
					var cost := a.merge(b).get_volume() - a.get_volume() - b.get_volume()
					if cost < best_cost:
						best = group
						best_cost = cost
						first = i
						second = j
		best[first] = best[first].merge(best[second])
		best.remove_at(second)
		count -= 1
	var lines := PackedStringArray()
	for group in groups:
		for box in group:
			var b: AABB = box.grow(0.005)
			lines.append("%.6f %.6f %.6f %.6f %.6f %.6f" % [b.position.x, -b.end.z, b.position.y, b.end.x, -b.position.z, b.end.y])
	return lines

func cluster_mesh(geometry: Dictionary, detail: int, distant_palette: bool) -> Array:
	var source: PackedVector3Array = geometry.positions
	var box := AABB(source[0], Vector3.ZERO)
	for p in source: box = box.expand(p)
	var step := (box.size / float(detail)).max(Vector3.ONE * 0.0001)
	var cells := {}
	var sums := PackedVector3Array()
	var counts := PackedInt32Array()
	var remap := PackedInt32Array()
	remap.resize(source.size())
	for i in source.size():
		var point_in_grid := (source[i] - box.position) / step
		var key := Vector3i(point_in_grid.floor()).clamp(Vector3i.ZERO, Vector3i.ONE * (detail - 1))
		if not cells.has(key):
			cells[key] = sums.size()
			sums.append(Vector3.ZERO)
			counts.append(0)
		var cell: int = cells[key]
		remap[i] = cell
		sums[cell] += source[i]
		counts[cell] += 1
	for i in sums.size(): sums[i] /= counts[i]
	var faces := {}
	var palette := {}
	var is_palette := distant_palette
	for i in range(0, geometry.indices.size(), 3):
		var source_a: int = geometry.indices[i]
		var source_b: int = geometry.indices[i + 1]
		var source_c: int = geometry.indices[i + 2]
		var a := remap[source_a]
		var b := remap[source_b]
		var c := remap[source_c]
		var area := (source[source_b] - source[source_a]).cross(source[source_c] - source[source_a]).length_squared()
		if is_palette:
			var uv: Vector2 = geometry.uvs[source_a]
			is_palette = uv == geometry.uvs[source_b] and uv == geometry.uvs[source_c]
			if is_palette: palette[uv] = palette.get(uv, 0.0) + sqrt(area)
		if a == b or a == c or b == c: continue
		var key := Vector3i(a, b, c)
		if b < a and b < c: key = Vector3i(b, c, a)
		elif c < a and c < b: key = Vector3i(c, a, b)
		if not faces.has(key) or area > faces[key].area:
			faces[key] = {"area": area, "corners": [source_a, source_b, source_c]}
	var dominant := Vector2.ZERO
	var dominant_area := 0.0
	if is_palette:
		for uv in palette:
			if palette[uv] > dominant_area:
				dominant_area = palette[uv]
				dominant = uv
	# Preserve source UV seams. A palette asset can share its dominant colour at a distance.
	var result := {"positions": PackedVector3Array(), "uvs": PackedVector2Array(), "indices": PackedInt32Array()}
	for face in faces.values():
		for corner in face.corners:
			result.indices.append(result.positions.size())
			result.positions.append(sums[remap[corner]])
			result.uvs.append(dominant if is_palette else geometry.uvs[corner])
	if not result.positions.is_empty():
		var low: float = result.positions[0].y
		var high := low
		for point in result.positions:
			low = minf(low, point.y)
			high = maxf(high, point.y)
		# Keep the GLB's contact height and top when the grid averages boundary vertices.
		if high - low > 0.0001:
			for i in result.positions.size():
				var point: Vector3 = result.positions[i]
				point.y = lerpf(box.position.y, box.end.y, inverse_lerp(low, high, point.y))
				result.positions[i] = point
	return weld(result)

func weld(geometry: Dictionary) -> Array:
	var indices := PackedInt32Array()
	var positions := PackedVector3Array()
	var uvs := PackedVector2Array()
	var table := {}
	for source in geometry.indices:
		var p: Vector3 = geometry.positions[source]
		var uv: Vector2 = geometry.uvs[source]
		var key := [p.snapped(Vector3.ONE * 0.0001), uv.snapped(Vector2.ONE * 0.00001)]
		if not table.has(key):
			table[key] = positions.size()
			positions.append(p)
			uvs.append(uv)
		indices.append(table[key])
	var clean := PackedInt32Array()
	var normals := PackedVector3Array()
	normals.resize(positions.size())
	for i in range(0, indices.size(), 3):
		var a := indices[i]
		var b := indices[i + 1]
		var c := indices[i + 2]
		var normal := (positions[c] - positions[a]).cross(positions[b] - positions[a])
		if normal.length_squared() < 0.000000000001: continue
		clean.append_array(PackedInt32Array([a, b, c]))
		for id in [a, b, c]: normals[id] += normal
	for i in normals.size(): normals[i] = normals[i].normalized() if not normals[i].is_zero_approx() else Vector3.UP
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = clean
	return arrays

func write_lod(path: String, level: int, reduction: int, small_lod: int) -> int:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for model in models:
		var levels: Array = model.levels
		var offset := level + reduction
		if levels[0].size() <= 384:
			if level == 0 and small_lod >= 0: offset = small_lod
			if level == 1 and small_lod == 0: offset += 1
		var best := mini(levels.size() - 1, offset)
		var selected: PackedInt32Array = levels[best]
		var mesh: Array = model.mesh
		if not model.fallback.is_empty():
			var proxy: Array = model.fallback[level]
			var reduced: PackedInt32Array = proxy[Mesh.ARRAY_INDEX]
			if not reduced.is_empty() and reduced.size() < selected.size():
				mesh = proxy
				selected = reduced
				grid_used = true
		var map := {}
		for id in selected:
			if not map.has(id):
				map[id] = positions.size()
				positions.append(mesh[Mesh.ARRAY_VERTEX][id])
				normals.append(mesh[Mesh.ARRAY_NORMAL][id])
				uvs.append(mesh[Mesh.ARRAY_TEX_UV][id])
			indices.append(map[id])
	if positions.size() > 65535: return 0
	var binary := StreamPeerBuffer.new()
	var minimum := positions[0]
	var maximum := positions[0]
	for i in positions.size():
		var p := positions[i]
		minimum = minimum.min(p)
		maximum = maximum.max(p)
		for v in [p.x, p.y, p.z, normals[i].x, normals[i].y, normals[i].z, uvs[i].x, uvs[i].y]: binary.put_float(v)
	var index_start := binary.get_size()
	for i in range(0, indices.size(), 3):
		binary.put_u16(indices[i])
		binary.put_u16(indices[i + 2])
		binary.put_u16(indices[i + 1])
	var gltf := {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
		"meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3, "material": 0}]}],
		"materials": [{"pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 1], "metallicFactor": 0, "roughnessFactor": 1}}],
		"buffers": [{"byteLength": binary.get_size()}], "bufferViews": [
			{"buffer": 0, "byteLength": index_start, "byteStride": 32}, {"buffer": 0, "byteOffset": index_start, "byteLength": indices.size() * 2}],
		"accessors": [
			{"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": positions.size(), "type": "VEC3", "min": [minimum.x, minimum.y, minimum.z], "max": [maximum.x, maximum.y, maximum.z]},
			{"bufferView": 0, "byteOffset": 12, "componentType": 5126, "count": positions.size(), "type": "VEC3"},
			{"bufferView": 0, "byteOffset": 24, "componentType": 5126, "count": positions.size(), "type": "VEC2"},
			{"bufferView": 1, "componentType": 5123, "count": indices.size(), "type": "SCALAR"}]}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return 0
	file.store_buffer(Props.pack_glb(JSON.stringify(gltf).to_utf8_buffer(), binary.data_array, []))
	return indices.size() / 3 if file.get_error() == OK else 0
