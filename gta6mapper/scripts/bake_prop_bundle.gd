extends SceneTree

const Props = preload("res://scripts/custom_props.gd")
const PropAtlas = preload("res://scripts/prop_texture_atlas.gd")
const SMALL_MESH_TRIANGLES := 128
const COLLISION_MARGIN := 0.005
var error := ""
var atlas: Image
var models := []
var collision_groups := []
var terrain_bake := false
var grid_used := false
var preserved_small_meshes := false
var local_materials := false
var emission_omitted := false
var solid_surfaces: Array[Dictionary] = []
var pack_textures := false
var texture_tiles: Array[Image] = []
var texture_ids := {}
var texture_surfaces: Array[Dictionary] = []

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
	var collision_budget := clampi(int(plan.get("collision_boxes_per_prop", 3)), 1, 32)
	local_materials = plan.get("local_texture", false) and plan.props.size() == 1
	pack_textures = local_materials and plan.get("pack_textures", false)
	for item in plan.props:
		if item.get("wind_grass", false):
			var tuft := []
			tuft.resize(Mesh.ARRAY_MAX)
			tuft[Mesh.ARRAY_VERTEX] = PackedVector3Array()
			tuft[Mesh.ARRAY_NORMAL] = PackedVector3Array()
			tuft[Mesh.ARRAY_TEX_UV] = PackedVector2Array()
			tuft[Mesh.ARRAY_COLOR] = PackedColorArray()
			tuft[Mesh.ARRAY_INDEX] = PackedInt32Array()
			var levels := MapperTerrainMesh.vegetate(tuft, {"origin":[0,0]}, true)
			atlas = Image.create(64, 64, false, Image.FORMAT_RGB8)
			for y in 64:
				var leaf := Color("20321a").lerp(Color("b4c66b"), smoothstep(2, 60, y))
				for x in 64: atlas.set_pixel(x, y, leaf*(0.32+x/80.0))
			models.append({"mesh": tuft, "levels": levels, "fallback": []})
			# Streamed props require a bound even when collision is disabled.
			var bounds := AABB()
			for p: Vector3 in tuft[Mesh.ARRAY_VERTEX]: bounds = bounds.expand(p)
			collision_groups.append([bounds])
			continue
		if item.has("terrain"):
			terrain_bake = true
			var t: Dictionary = item.terrain
			var surface := MapperTerrainMesh.arrays(t)
			var slot := 1 if item.get("beach", false) else 2 if item.get("rock", false) else 0 if item.get("meadow", false) else -1
			atlas = MapperTerrainMesh.layer_image(t.layers[slot], slot) if slot >= 0 else MapperTerrainMesh.bake(t, surface[Mesh.ARRAY_COLOR])
			if atlas == null:
				error = "Texture locale de terrain absente ou corrompue."
				break
			var details := []
			if slot >= 0:
				# Reference effects repeat internally. Use shared world coordinates
				# across tile edges and avoid sampling the origin on every tile.
				atlas.resize(512, 512, Image.INTERPOLATE_LANCZOS)
				if slot == 1 or slot == 0:
					# The native layered effects brighten their four colour inputs.
					# Match their exposure to the mixed shore without altering the source atlas.
					var tint := Color(0.82, 0.80, 0.79) if slot == 1 else Color(0.86, 0.92, 0.94)
					for y in atlas.get_height():
						for x in atlas.get_width():
							atlas.set_pixel(x, y, atlas.get_pixel(x, y) * tint)
				var uv: PackedVector2Array = surface[Mesh.ARRAY_TEX_UV]
				var scale := 64.0 if slot == 1 else 16.0
				var period := int(scale) * MapperTerrain.SIZE
				var phase := Vector2(posmod(int(t.origin[0]), period), posmod(int(t.origin[1]), period)) / MapperTerrain.SIZE
				for i in uv.size(): uv[i] = (uv[i] + phase + Vector2(0.37, 0.61)) / scale
				surface[Mesh.ARRAY_TEX_UV] = uv
				details = MapperTerrainMesh.vegetate(surface, t) if slot == 0 else [surface[Mesh.ARRAY_INDEX]]
			else:
				details = MapperTerrainMesh.vegetate(surface, t)
				MapperTerrainMesh.export_uv(surface)
			models.append({"mesh": surface, "levels": details, "fallback": []})
			continue
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(item.path, state) != OK:
			error = MapperI18n.text("%s · GLB illisible") % item.label
			break
		var node := doc.generate_scene(state)
		if not node is Node3D:
			if node != null: node.free()
			error = MapperI18n.text("%s · scène 3D introuvable") % item.label
			break
		var geometry := {"positions": PackedVector3Array(), "normals": PackedVector3Array(), "uvs": PackedVector2Array(), "indices": PackedInt32Array()}
		collect(node, Transform3D.IDENTITY, geometry)
		node.free()
		if not error.is_empty() or geometry.indices.is_empty():
			error = "%s · %s" % [item.label, error if not error.is_empty() else "aucun triangle"]
			break
		if local_materials:
			if texture_tiles.size() > 1:
				var packed := PropAtlas.pack(texture_tiles, texture_surfaces, solid_surfaces, geometry.uvs)
				error = packed.error
				if not error.is_empty(): break
				atlas = packed.image
				geometry.uvs = packed.uvs
			elif solid_surfaces.is_empty():
				crop_texture(geometry)
			else:
				append_solid_texels(geometry)
				if not error.is_empty(): break
		var size := float(item.scale)
		var angle := deg_to_rad(float(item.heading))
		var rotation := Basis(Vector3.UP, angle)
		var delta := point(item.position) - point(plan.anchor)
		var local_positions: PackedVector3Array = geometry.positions
		var unique := topology(local_positions, geometry.indices)
		for i in local_positions.size(): local_positions[i] = rotation * (local_positions[i] * size) + delta
		geometry.positions = local_positions
		var local_normals: PackedVector3Array = geometry.normals
		for i in local_normals.size(): local_normals[i] = rotation * local_normals[i]
		geometry.normals = local_normals
		var bounds_by_component := component_bounds(unique, geometry.positions)
		var mesh := weld(geometry)
		var full: PackedInt32Array = mesh[Mesh.ARRAY_INDEX]
		if full.is_empty():
			error = MapperI18n.text("%s · aucun triangle de surface valide") % item.label
			break
		var boxes: Array
		if plan.get("refine_collisions", false):
			boxes = refined_collision_boxes(mesh[Mesh.ARRAY_VERTEX], full, collision_budget)
		else:
			boxes = component_boxes(bounds_by_component, collision_budget)
			if collision_budget > 3 and boxes.size() == 1:
				boxes = collision_bands(geometry.positions, geometry.indices, boxes[0], mini(collision_budget, 6))
		collision_groups.append(boxes)
		if plan.get("preserve_small_meshes", false) and full.size() <= SMALL_MESH_TRIANGLES * 3:
			preserved_small_meshes = true
			models.append({"mesh": mesh, "levels": [full], "fallback": []})
			continue
		var levels := [full]
		var render_mesh := mesh
		if not plan.get("deterministic_lods", false):
			var importer := ImporterMesh.new()
			importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, mesh)
			importer.generate_lods(25.0, 60.0, [])
			for i in importer.get_surface_lod_count(0): levels.append(importer.get_surface_lod_indices(0, i))
			levels.sort_custom(func(a, b): return a.size() > b.size())
			render_mesh = importer.get_surface_arrays(0)
		print("%s · triangles %s" % [item.label, str(levels.map(func(i): return i.size() / 3))])
		var fallback := []
		if plan.has("grid_levels"):
			for level in 3:
				var detail := int(plan.grid_levels[level])
				fallback.append(cluster_mesh(geometry, unique, bounds_by_component, detail, false) if detail > 0 else mesh)
		elif grid > 0:
			for level in 3:
				fallback.append(cluster_mesh(geometry, unique, bounds_by_component, maxi(2, grid - mini(level, 1)), level > 0 and plan.get("distant_palette", false)))
		models.append({"mesh": render_mesh, "levels": levels, "fallback": fallback})
	if error.is_empty():
		for i in 3:
			var path := output.path_join("lod%d.glb" % i)
			var triangles := write_lod(path, i, int(plan.get("lod_shift", 0)), int(plan.get("small_lod", -1)), str(plan.get("vertex_color", "")))
			if triangles < 1:
				error = MapperI18n.text("Impossible d’écrire le LOD %d.") % i
				break
			print("LOD %d · %d triangles" % [i, triangles])
	if error.is_empty() and (atlas == null or atlas.save_png(output.path_join("props-albedo.png")) != OK):
		error = MapperI18n.text("Impossible d’écrire la texture diffuse.")
	var requested := 0
	var lines := PackedStringArray()
	if error.is_empty() and terrain_bake:
		requested = 1
		lines.append(MapperTerrainMesh.collision_materials(models[0].mesh))
	elif error.is_empty():
		for group in collision_groups: requested += group.size()
		var slots := int(plan.get("collision_slots", 12))
		if collision_groups.size() > slots:
			error = MapperI18n.text("Impossible de réserver une collision par prop dans la ressource.")
		else:
			lines = collision_rows(collision_groups, requested, slots)
	if error.is_empty():
		if MapperDocument.write_atomic(output.path_join("collisions.txt"), "\n".join(lines)) != OK:
			error = MapperI18n.text("Impossible d’écrire les volumes de collision.")
	var result := {"error": error, "requested_collisions": requested, "collision_count": lines.size(), "grid_used": grid_used,
		"preserved_small_meshes": preserved_small_meshes, "emission_omitted": emission_omitted, "packed_textures": texture_tiles.size()}
	var saved := MapperDocument.write_atomic(output.path_join("mesh-result.json"), JSON.stringify(result))
	quit(0 if error.is_empty() and saved == OK else 1)

func point(p: Array) -> Vector3:
	return Vector3(p[0], p[2], -p[1])

func crop_texture(geometry: Dictionary) -> void:
	var size := Vector2(atlas.get_size())
	var low := Vector2.ONE
	var high := Vector2.ZERO
	for uv: Vector2 in geometry.uvs:
		if not uv.is_finite() or uv.x < 0.0 or uv.y < 0.0 or uv.x > 1.0 or uv.y > 1.0: return
		low = low.min(uv)
		high = high.max(uv)
	var margin := Vector2i(2, 2)
	var start := (Vector2i((low * size).floor()) - margin).max(Vector2i.ZERO)
	var finish := (Vector2i((high * size).ceil()) + margin).min(atlas.get_size())
	var measure := (finish - start).max(Vector2i.ONE)
	atlas = atlas.get_region(Rect2i(start, measure))
	for i in geometry.uvs.size():
		geometry.uvs[i] = (geometry.uvs[i] * size - Vector2(start)) / Vector2(measure)

func append_solid_texels(geometry: Dictionary) -> void:
	const SWATCH := 16
	const GUTTER := 4
	var palette := {}
	for surface in solid_surfaces:
		if not palette.has(surface.color): palette[surface.color] = palette.size()
	var previous := atlas.get_size() if atlas != null else Vector2i.ZERO
	var size := Vector2i(maxi(previous.x, palette.size() * SWATCH), previous.y + SWATCH)
	if size.x > 4096 or size.y > 4096:
		error = MapperI18n.text("Les matériaux opaques du modèle dépassent la taille de texture prise en charge.")
		return
	var viewed := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	viewed.fill(Color.WHITE)
	if atlas != null:
		viewed.blit_rect(atlas, Rect2i(Vector2i.ZERO, previous), Vector2i.ZERO)
		var factors := Vector2(previous) / Vector2(size)
		for i in geometry.uvs.size():
			var uv: Vector2 = geometry.uvs[i]
			if not uv.is_finite() or uv.x < 0.0 or uv.y < 0.0 or uv.x > 1.0 or uv.y > 1.0:
				error = MapperI18n.text("les coordonnées répétées ne peuvent pas être combinées à une couleur unie")
				return
			geometry.uvs[i] = uv * factors
		for y in range(previous.y, previous.y + GUTTER):
			viewed.blit_rect(atlas, Rect2i(0, previous.y - 1, previous.x, 1), Vector2i(0, y))
		for x in range(previous.x, mini(size.x, previous.x + GUTTER)):
			viewed.blit_rect(atlas, Rect2i(previous.x - 1, 0, 1, previous.y), Vector2i(x, 0))
	for color: Color in palette:
		var x: int = palette[color] * SWATCH
		viewed.fill_rect(Rect2i(x, previous.y + GUTTER, SWATCH, SWATCH - GUTTER), color)
	for surface in solid_surfaces:
		var center := Vector2((palette[surface.color] + 0.5) * SWATCH, previous.y + SWATCH * 0.65) / Vector2(size)
		for i in range(surface.start, surface.start + surface.count): geometry.uvs[i] = center
	atlas = viewed

func collect(node: Node, xf: Transform3D, geometry: Dictionary) -> void:
	if not error.is_empty(): return
	if node is Node3D: xf *= node.transform
	if node is MeshInstance3D and node.mesh != null:
		var mesh: Mesh = node.mesh
		for i in mesh.get_surface_count():
			var material := mesh.surface_get_material(i) as StandardMaterial3D
			if material == null or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				error = MapperI18n.text("un matériau opaque est requis")
				return
			var solid := material.albedo_texture == null
			if (solid and not local_materials) or (not solid and not pack_textures and not material.albedo_color.is_equal_approx(Color.WHITE)):
				error = MapperI18n.text("un matériau avec texture diffuse sans teinte est requis pour cette ressource")
				return
			if local_materials and material.emission_enabled: emission_omitted = true
			var image: Image
			var tile := -1
			if not solid:
				var key := [material.albedo_texture.get_instance_id(), material.albedo_color]
				if pack_textures: tile = texture_ids.get(key, -1)
				if tile >= 0:
					image = texture_tiles[tile]
				else:
					image = read_texture(material.albedo_texture)
					if image == null: return
					if pack_textures:
						PropAtlas.apply_tint(image, material.albedo_color)
						tile = texture_tiles.size()
						texture_ids[key] = tile
						texture_tiles.append(image)
					elif atlas != null and (atlas.get_size() != image.get_size() or atlas.get_data() != image.get_data()):
						error = MapperI18n.text("les surfaces texturées doivent partager la même texture diffuse")
						return
				if atlas == null: atlas = image
			var arrays := mesh.surface_get_arrays(i)
			var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var source_normals = arrays[Mesh.ARRAY_NORMAL]
			var texcoords = arrays[Mesh.ARRAY_TEX_UV]
			var indices = arrays[Mesh.ARRAY_INDEX]
			if mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES or (not solid and (texcoords == null or texcoords.size() != positions.size())):
				error = MapperI18n.text("les triangles doivent avoir des coordonnées de texture")
				return
			if indices == null or indices.is_empty(): indices = range(positions.size())
			if indices.size() % 3 != 0:
				error = "indices de triangles invalides"
				return
			for index: int in indices:
				if index < 0 or index >= positions.size():
					error = "indices de triangles invalides"
					return
			var base: int = geometry.positions.size()
			var addition := PackedVector3Array()
			addition.resize(positions.size())
			for j in positions.size():
				addition[j] = xf * positions[j]
				if not addition[j].is_finite():
					error = "un sommet du GLB a une position invalide"
					return
			geometry.positions.append_array(addition)
			var determinant := xf.basis.determinant()
			var transformed_normals := PackedVector3Array()
			transformed_normals.resize(positions.size())
			if source_normals != null and source_normals.size() == positions.size() and determinant != 0.0:
				var normal_basis := xf.basis.inverse().transposed()
				for j in positions.size():
					var normal: Vector3 = normal_basis * source_normals[j]
					if normal.is_finite(): transformed_normals[j] = normal.normalized()
			geometry.normals.append_array(transformed_normals)
			if solid:
				solid_surfaces.append({"start": base, "count": positions.size(), "color": material.albedo_color})
				geometry.uvs.resize(base + positions.size())
			else:
				if pack_textures:
					texture_surfaces.append({"start": base, "count": positions.size(), "tile": tile})
				var uv_scale := Vector2(material.uv1_scale.x, material.uv1_scale.y) if pack_textures else Vector2.ONE
				var uv_offset := Vector2(material.uv1_offset.x, material.uv1_offset.y) if pack_textures else Vector2.ZERO
				for uv in texcoords:
					var mapped: Vector2 = uv * uv_scale + uv_offset
					if not mapped.is_finite():
						error = MapperI18n.text("une coordonnée de texture du GLB est invalide")
						return
					geometry.uvs.append(Vector2(mapped.x, 0.5) if image.get_height() == 1 else mapped)
			for j in range(0, indices.size(), 3):
				geometry.indices.append(indices[j] + base)
				geometry.indices.append(indices[j + (2 if determinant < 0 else 1)] + base)
				geometry.indices.append(indices[j + (1 if determinant < 0 else 2)] + base)
	for child in node.get_children(): collect(child, xf, geometry)

func read_texture(texture: Texture2D) -> Image:
	var image := texture.get_image()
	if image == null or image.is_empty() or image.get_width() > 4096 or image.get_height() > 4096:
		error = "texture diffuse illisible ou trop grande"
		return null
	if image.is_compressed() and image.decompress() != OK:
		error = "texture diffuse illisible"
		return null
	image.convert(Image.FORMAT_RGBA8)
	image.clear_mipmaps()
	return image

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

func component_bounds(parents: PackedInt32Array, positions: PackedVector3Array) -> Dictionary:
	var components := {}
	for i in positions.size():
		var p := positions[i]
		components[parents[i]] = components[parents[i]].expand(p) if components.has(parents[i]) else AABB(p, Vector3.ZERO)
	return components

func component_boxes(bounds_by_component: Dictionary, limit: int) -> Array:
	var boxes := bounds_by_component.values()
	boxes.sort_custom(func(a, b): return a.get_volume() > b.get_volume())
	# Keep small isolated parts inside the nearest volume if all slots are used.
	while boxes.size() > limit:
		var small: AABB = boxes.pop_back()
		var nearest := 0
		for i in range(1, boxes.size()):
			if boxes[i].get_center().distance_squared_to(small.get_center()) < boxes[nearest].get_center().distance_squared_to(small.get_center()): nearest = i
		boxes[nearest] = boxes[nearest].merge(small)
	return boxes

func refined_collision_boxes(positions: PackedVector3Array, indices: PackedInt32Array, budget: int) -> Array:
	var components := topology(positions, indices)
	var triangles := {}
	var bounds := {}
	for index in indices:
		var component := components[index]
		var point := positions[index]
		if not triangles.has(component):
			triangles[component] = PackedInt32Array()
			bounds[component] = AABB(point, Vector3.ZERO)
		triangles[component].append(index)
		bounds[component] = bounds[component].expand(point)
	if bounds.size() >= budget: return component_boxes(bounds, budget)
	var options: Array[Dictionary] = []
	var available := budget - bounds.size()
	var bands := mini(available + 1, 6)
	for component: int in bounds:
		var box: AABB = bounds[component]
		var baseline := box.grow(COLLISION_MARGIN).get_volume()
		var best_volume := baseline
		var best: Array = []
		for axis in [1, 0, 2]:
			var candidate := collision_bands(positions, triangles[component], box, bands, axis, COLLISION_MARGIN)
			if candidate.size() == 1: continue
			var volume := collision_volume(candidate, COLLISION_MARGIN)
			if volume < best_volume:
				best = candidate
				best_volume = volume
		if not best.is_empty():
			options.append({"component": component, "boxes": best, "gain": (baseline - best_volume) / (best.size() - 1)})
	options.sort_custom(func(a, b): return a.gain > b.gain)
	var refinements := {}
	for option in options:
		var cost: int = option.boxes.size() - 1
		if cost > available: continue
		available -= cost
		refinements[option.component] = option.boxes
	var boxes := []
	for component: int in bounds:
		boxes.append_array(refinements.get(component, [bounds[component]]))
	return boxes

func collision_volume(boxes: Array, margin: float) -> float:
	var volume := 0.0
	for box: AABB in boxes: volume += box.grow(margin).get_volume()
	return volume

func collision_bands(positions: PackedVector3Array, indices: PackedInt32Array, bounds: AABB, count: int, axis := 1, margin := 0.0) -> Array:
	if bounds.size[axis] < 0.1: return [bounds]
	var slices: Array[AABB] = []
	var low := bounds.position[axis]
	for i in count:
		var high := bounds.position[axis] + bounds.size[axis] * float(i + 1) / count
		var planes: Array[float] = [low, high]
		var section := AABB()
		var has_points := false
		for t in range(0, indices.size(), 3):
			for edge in 3:
				var a := positions[indices[t + edge]]
				var b := positions[indices[t + (edge + 1) % 3]]
				if a[axis] >= low and a[axis] <= high:
					section = section.expand(a) if has_points else AABB(a, Vector3.ZERO)
					has_points = true
				var edge_low := minf(a[axis], b[axis])
				var edge_high := maxf(a[axis], b[axis])
				for plane in planes:
					if plane <= edge_low or plane >= edge_high: continue
					var crossing := a.lerp(b, (plane - a[axis]) / (b[axis] - a[axis]))
					section = section.expand(crossing) if has_points else AABB(crossing, Vector3.ZERO)
					has_points = true
		if has_points: slices.append(section)
		low = high
	return slices if slices.size() > 1 and collision_volume(slices, margin) < bounds.grow(margin).get_volume() * 0.9 else [bounds]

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
			var b: AABB = box.grow(COLLISION_MARGIN)
			lines.append("%.6f %.6f %.6f %.6f %.6f %.6f" % [b.position.x, -b.end.z, b.position.y, b.end.x, -b.position.z, b.end.y])
	return lines

func preserve_grid_extents(source: PackedVector3Array, means: PackedVector3Array, remap: PackedInt32Array, box: AABB) -> void:
	# Anchor silhouette cells at the authored edge without adding vertices to the LOD.
	for axis in [0, 2]:
		if box.size[axis] < 0.0001: continue
		for i in source.size():
			var coordinate: float = source[i][axis]
			var cell := remap[i]
			var mean := means[cell]
			if is_equal_approx(coordinate, box.position[axis]) or is_equal_approx(coordinate, box.end[axis]):
				mean[axis] = coordinate
				means[cell] = mean

func protect_grid_tips(source: PackedVector3Array, indices: PackedInt32Array, means: PackedVector3Array, remap: PackedInt32Array, box: AABB, step: Vector3, components: PackedInt32Array, bounds_by_component: Dictionary, protected_cells: PackedByteArray) -> void:
	var retained_bounds := AABB()
	var found := false
	for i in range(0, indices.size(), 3):
		var a := means[remap[indices[i]]]
		var b := means[remap[indices[i + 1]]]
		var c := means[remap[indices[i + 2]]]
		if (b - a).cross(c - a).length_squared() < 0.000000000001: continue
		retained_bounds = retained_bounds.expand(a) if found else AABB(a, Vector3.ZERO)
		retained_bounds = retained_bounds.expand(b).expand(c)
		found = true
	if not found: return
	for axis in [0, 2]:
		# Ignore small shifts from clustering. Restore source faces when a tip has disappeared.
		var tolerance := maxf(0.055, step[axis] * 0.45)
		var lower := retained_bounds.position[axis] > box.position[axis] + tolerance
		var upper := retained_bounds.end[axis] < box.end[axis] - tolerance
		if not lower and not upper: continue
		for i in range(0, indices.size(), 3):
			var a := indices[i]
			var b := indices[i + 1]
			var c := indices[i + 2]
			var minimum := minf(source[a][axis], minf(source[b][axis], source[c][axis]))
			var maximum := maxf(source[a][axis], maxf(source[b][axis], source[c][axis]))
			if (lower and is_equal_approx(minimum, box.position[axis])) or (upper and is_equal_approx(maximum, box.end[axis])):
				var authored_bounds: AABB = bounds_by_component[components[a]]
				var extent_in_cells := authored_bounds.size / step
				if maxf(extent_in_cells.x, maxf(extent_in_cells.y, extent_in_cells.z)) < 1.0: continue
				protected_cells[remap[a]] = 1
				protected_cells[remap[b]] = 1
				protected_cells[remap[c]] = 1

func preserve_grid_winding(source: PackedVector3Array, indices: PackedInt32Array, means: PackedVector3Array, remap: PackedInt32Array, box: AABB, step: Vector3, components: PackedInt32Array, bounds_by_component: Dictionary) -> bool:
	var protected_cells := PackedByteArray()
	protected_cells.resize(means.size())
	protect_grid_tips(source, indices, means, remap, box, step, components, bounds_by_component, protected_cells)
	# Restoring one cell can expose an inversion in an adjacent face. Keep the search bounded.
	for attempt in 5:
		var changed := false
		for i in range(0, indices.size(), 3):
			var a := indices[i]
			var b := indices[i + 1]
			var c := indices[i + 2]
			var cell_a := remap[a]
			var cell_b := remap[b]
			var cell_c := remap[c]
			var pa := source[a] if protected_cells[cell_a] else means[cell_a]
			var pb := source[b] if protected_cells[cell_b] else means[cell_b]
			var pc := source[c] if protected_cells[cell_c] else means[cell_c]
			var simplified := (pb - pa).cross(pc - pa)
			if simplified.length_squared() < 0.000000000001: continue
			var original := (source[b] - source[a]).cross(source[c] - source[a])
			if original.length_squared() < 0.000000000001 or simplified.dot(original) >= 0.0: continue
			if attempt == 4: return false
			protected_cells[cell_a] = 1
			protected_cells[cell_b] = 1
			protected_cells[cell_c] = 1
			changed = true
		if not changed: break
	var exact := {}
	for i in source.size():
		if not protected_cells[remap[i]]: continue
		var point := source[i]
		if not exact.has(point):
			exact[point] = means.size()
			means.append(point)
		remap[i] = exact[point]
	return true

func cluster_mesh(geometry: Dictionary, components: PackedInt32Array, bounds_by_component: Dictionary, detail: int, distant_palette: bool) -> Array:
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
		var cell_coords := Vector3i(point_in_grid.floor()).clamp(Vector3i.ZERO, Vector3i.ONE * (detail - 1))
		var key := Vector4i(cell_coords.x, cell_coords.y, cell_coords.z, components[i])
		if not cells.has(key):
			cells[key] = sums.size()
			sums.append(Vector3.ZERO)
			counts.append(0)
		var cell: int = cells[key]
		remap[i] = cell
		sums[cell] += source[i]
		counts[cell] += 1
	for i in sums.size(): sums[i] /= counts[i]
	preserve_grid_extents(source, sums, remap, box)
	if not preserve_grid_winding(source, geometry.indices, sums, remap, box, step, components, bounds_by_component): return weld(geometry)
	var faces := {}
	var surviving_components := {}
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
		surviving_components[components[source_a]] = true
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
	var result := {"positions": PackedVector3Array(), "normals": PackedVector3Array(), "uvs": PackedVector2Array(), "indices": PackedInt32Array()}
	for face in faces.values():
		for corner in face.corners:
			result.indices.append(result.positions.size())
			result.positions.append(sums[remap[corner]])
			result.normals.append(geometry.normals[corner])
			result.uvs.append(dominant if is_palette else geometry.uvs[corner])
	# A long, narrow support can collapse along its entire length when its cross-section fits in one cell.
	var restored_components := {}
	for component in bounds_by_component:
		if surviving_components.has(component): continue
		var bounds: AABB = bounds_by_component[component]
		var extent_in_cells := bounds.size / step
		if maxf(extent_in_cells.x, maxf(extent_in_cells.y, extent_in_cells.z)) >= 1.0:
			restored_components[component] = true
	if not restored_components.is_empty():
		for corner in geometry.indices:
			if not restored_components.has(components[corner]): continue
			result.indices.append(result.positions.size())
			result.positions.append(source[corner])
			result.normals.append(geometry.normals[corner])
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
	var normals := PackedVector3Array()
	var source_normals: PackedVector3Array = geometry.get("normals", PackedVector3Array())
	var table := {}
	for source in geometry.indices:
		var p: Vector3 = geometry.positions[source]
		var uv: Vector2 = geometry.uvs[source]
		var normal := source_normals[source] if not source_normals.is_empty() else Vector3.ZERO
		var key := [p.snapped(Vector3.ONE * 0.0001), uv.snapped(Vector2.ONE * 0.00001), normal.snapped(Vector3.ONE * 0.00001)]
		if not table.has(key):
			table[key] = positions.size()
			positions.append(p)
			uvs.append(uv)
			normals.append(normal)
		indices.append(table[key])
	var clean := PackedInt32Array()
	var face_normals := PackedVector3Array()
	face_normals.resize(positions.size())
	for i in range(0, indices.size(), 3):
		var a := indices[i]
		var b := indices[i + 1]
		var c := indices[i + 2]
		var normal := (positions[c] - positions[a]).cross(positions[b] - positions[a])
		if normal.length_squared() < 0.000000000001: continue
		clean.append_array(PackedInt32Array([a, b, c]))
		for id in [a, b, c]: face_normals[id] += normal
	for i in normals.size():
		if normals[i].is_zero_approx():
			normals[i] = face_normals[i].normalized() if not face_normals[i].is_zero_approx() else Vector3.UP
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = clean
	return arrays

func write_lod(path: String, level: int, reduction: int, small_lod: int, vertex_color: String) -> int:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for model in models:
		var levels: Array = model.levels
		var offset := level if terrain_bake else level + reduction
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
	if positions.is_empty() or positions.size() > 65535: return 0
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
	if not vertex_color.is_empty():
		var rgba := vertex_color.hex_decode()
		if rgba.size() != 4: return 0
		while binary.get_size() % 4 != 0: binary.put_u8(0)
		gltf.meshes[0].primitives[0].attributes.COLOR_0 = gltf.accessors.size()
		gltf.accessors.append({"bufferView": gltf.bufferViews.size(), "componentType": 5121,
			"normalized": true, "count": positions.size(), "type": "VEC4"})
		gltf.bufferViews.append({"buffer": 0, "byteOffset": binary.get_size(), "byteLength": positions.size() * 4})
		for i in positions.size(): binary.put_data(rgba)
		gltf.buffers[0].byteLength = binary.get_size()
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return 0
	file.store_buffer(Props.pack_glb(JSON.stringify(gltf).to_utf8_buffer(), binary.data_array, []))
	return indices.size() / 3 if file.get_error() == OK else 0
