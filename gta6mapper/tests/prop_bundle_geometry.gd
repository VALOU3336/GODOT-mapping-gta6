extends SceneTree

const Props = preload("res://scripts/custom_props.gd")

func _initialize() -> void:
	run.call_deferred()

func fixture(path: String, vertices: Array[Vector3], grid_fixture := false, mixed_materials := false, second_texture := false) -> void:
	var bytes := StreamPeerBuffer.new()
	for i in vertices.size():
		var vertex: Vector3 = vertices[i]
		var normal := Vector3.BACK if i < 3 else Vector3.UP
		if grid_fixture and i < 3: normal = Vector3(0.6, 0.0, 0.8)
		for value in [vertex.x, vertex.y, vertex.z, normal.x, normal.y, normal.z, 0.5, 0.5]:
			bytes.put_float(value)
	var texture_offset := bytes.get_size()
	var atlas := Image.create_empty(2, 2, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.WHITE)
	var png := atlas.save_png_to_buffer()
	bytes.put_data(png)
	var doc := {
		"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
		"meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "material": 0}]}],
		"materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}}],
		"textures": [{"source": 0}], "images": [{"bufferView": 1, "mimeType": "image/png"}],
		"buffers": [{"byteLength": bytes.get_size()}], "bufferViews": [
			{"buffer": 0, "byteLength": texture_offset, "byteStride": 32},
			{"buffer": 0, "byteOffset": texture_offset, "byteLength": png.size()}],
		"accessors": [
			{"bufferView": 0, "componentType": 5126, "count": vertices.size(), "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 1]},
			{"bufferView": 0, "byteOffset": 12, "componentType": 5126, "count": vertices.size(), "type": "VEC3"},
			{"bufferView": 0, "byteOffset": 24, "componentType": 5126, "count": vertices.size(), "type": "VEC2"}],
	}
	if mixed_materials:
		for accessor in doc.accessors: accessor.count = 3
		doc.accessors.append({"bufferView": 0, "byteOffset": 96, "componentType": 5126, "count": 3,
			"type": "VEC3", "min": [0, 0, 0], "max": [1, 0, 1]})
		doc.accessors.append({"bufferView": 0, "byteOffset": 108, "componentType": 5126, "count": 3, "type": "VEC3"})
		doc.meshes[0].primitives.append({"attributes": {"POSITION": 3, "NORMAL": 4}, "material": 1})
		doc.materials.append({"pbrMetallicRoughness": {"baseColorFactor": [0.55, 0.22, 0.05, 1.0]},
			"emissiveFactor": [0.4, 0.1, 0.05]})
	if second_texture:
		var image := Image.create_empty(4, 8, false, Image.FORMAT_RGBA8)
		image.fill(Color(0.8, 0.5, 0.25))
		var other := image.save_png_to_buffer()
		while bytes.get_size() % 4 != 0: bytes.put_u8(0)
		doc.bufferViews.append({"buffer": 0, "byteOffset": bytes.get_size(), "byteLength": other.size()})
		bytes.put_data(other)
		doc.buffers[0].byteLength = bytes.get_size()
		doc.images.append({"bufferView": 2, "mimeType": "image/png"})
		doc.textures.append({"source": 1})
		doc.materials[1].pbrMetallicRoughness.baseColorTexture = {"index": 1}
		doc.accessors.append({"bufferView": 0, "byteOffset": 120, "componentType": 5126, "count": 3, "type": "VEC2"})
		doc.meshes[0].primitives[1].attributes.TEXCOORD_0 = 5
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(Props.pack_glb(JSON.stringify(doc).to_utf8_buffer(), bytes.data_array, []))

func hard_edge_fixture(path: String, grid_fixture := false) -> void:
	var vertices: Array[Vector3] = [Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.ZERO, Vector3.BACK, Vector3.RIGHT]
	if grid_fixture:
		vertices.append_array([Vector3(0.10, 0.10, 0.0), Vector3(0.11, 0.10, 0.0), Vector3(0.10, 0.11, 0.0)])
	fixture(path, vertices, grid_fixture)

func run_baker(plan: String, settings: Dictionary) -> bool:
	if MapperDocument.write_atomic(plan, JSON.stringify(settings)) != OK: return false
	var output := []
	var exit := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://scripts/bake_prop_bundle.gd", "--", plan], output, true)
	print("".join(output))
	return exit == 0

func check_grid_normals(work: String) -> bool:
	var source := work.path_join("grid.glb")
	hard_edge_fixture(source, true)
	var settings := {"anchor": [0, 0, 0], "grid_levels": [4, 0, 0], "props": [
		{"path": source, "label": "grid normals", "scale": 2.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), settings): return false
	var result: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json")))
	var raw := FileAccess.get_file_as_bytes(work.path_join("lod0.glb"))
	var mesh_json_size := raw.decode_u32(12)
	var doc: Dictionary = JSON.parse_string(raw.slice(20, 20 + mesh_json_size).get_string_from_utf8())
	var preserved := 0
	for i in int(doc.accessors[0].count):
		var offset := 28 + mesh_json_size + i * 32 + 12
		var normal := Vector3(raw.decode_float(offset), raw.decode_float(offset + 4), raw.decode_float(offset + 8))
		if normal.distance_to(Vector3(0.6, 0.0, 0.8)) < 0.0001: preserved += 1
	return result.grid_used and int(doc.accessors[3].count) == 6 and preserved == 3

func check_grid_separation(work: String) -> bool:
	work = work.path_join("separated")
	if DirAccess.make_dir_recursive_absolute(work) != OK: return false
	var source := work.path_join("separated.glb")
	var back := Vector3(0, 0, 0.02)
	fixture(source, [Vector3.ZERO, Vector3.RIGHT, Vector3.UP, back, back + Vector3.RIGHT, back + Vector3.UP,
		Vector3(0.45, 0.15, 0.65), Vector3(0.47, 0.15, 0.65), Vector3(0.45, 0.90, 0.65),
		Vector3(0.10, 0.10, 1.0), Vector3(0.11, 0.10, 1.0), Vector3(0.10, 0.11, 1.0)])
	var settings := {"anchor": [0, 0, 0], "grid_levels": [4, 0, 0], "props": [
		{"path": source, "label": "separated faces", "scale": 1.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), settings): return false
	var result: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json")))
	var raw := FileAccess.get_file_as_bytes(work.path_join("lod0.glb"))
	var json_size := raw.decode_u32(12)
	var doc: Dictionary = JSON.parse_string(raw.slice(20, 20 + json_size).get_string_from_utf8())
	var front_corners := 0
	var back_corners := 0
	var support_corners := 0
	for i in int(doc.accessors[0].count):
		var z := raw.decode_float(28 + json_size + i * 32 + 8)
		if is_zero_approx(z): front_corners += 1
		if absf(z - back.z) < 0.0001: back_corners += 1
		if absf(z - 0.65) < 0.0001: support_corners += 1
	return result.grid_used and int(doc.accessors[3].count) == 9 and front_corners == 3 and back_corners == 3 and support_corners == 3

func check_grid_winding(work: String) -> bool:
	work = work.path_join("winding")
	if DirAccess.make_dir_recursive_absolute(work) != OK: return false
	var source := work.path_join("winding.glb")
	var a := Vector3(0.45, 0.45, 0.0)
	var b := Vector3(0.55, 0.05, 0.0)
	var c := Vector3(0.05, 0.55, 0.0)
	fixture(source, [a, b, c, a, Vector3.ZERO, b, b, Vector3.RIGHT, c, c, Vector3.UP, a,
		Vector3(0.1, 0.1, 1.0), Vector3(0.11, 0.1, 1.0), Vector3(0.1, 0.11, 1.0)])
	var settings := {"anchor": [0, 0, 0], "grid_levels": [2, 0, 0], "props": [
		{"path": source, "label": "triangle inversion", "scale": 1.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), settings): return false
	var result: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json")))
	var raw := FileAccess.get_file_as_bytes(work.path_join("lod0.glb"))
	var json_size := raw.decode_u32(12)
	var doc: Dictionary = JSON.parse_string(raw.slice(20, 20 + json_size).get_string_from_utf8())
	var data_start := 28 + json_size
	var index_start := data_start + int(doc.bufferViews[1].byteOffset)
	var original_normal := (b - a).cross(c - a)
	var found := false
	for i in range(0, int(doc.accessors[3].count), 3):
		var points: Array[Vector3] = []
		for vertex in 3:
			var offset := data_start + raw.decode_u16(index_start + (i + vertex) * 2) * 32
			points.append(Vector3(raw.decode_float(offset), raw.decode_float(offset + 4), raw.decode_float(offset + 8)))
		if points.all(func(point): return point.x > 0.01 and point.x < 0.99 and point.y > 0.01 and point.y < 0.99):
			found = (points[1] - points[0]).cross(points[2] - points[0]).dot(original_normal) > 0.0
	return result.grid_used and int(doc.accessors[3].count) == 12 and found

func check_tapered_collision(work: String) -> bool:
	var source := work.path_join("pyramid.glb")
	var a := Vector3.ZERO
	var b := Vector3.RIGHT
	var c := Vector3(1, 0, 1)
	var d := Vector3.BACK
	var top := Vector3(0.5, 1, 0.5)
	fixture(source, [a, b, top, b, c, top, c, d, top, d, a, top, a, d, b, b, d, c])
	var plan := {"anchor": [0, 0, 0], "collision_slots": 6, "collision_boxes_per_prop": 6, "props": [
		{"path": source, "label": "pyramid", "scale": 1.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), plan): return false
	var lines := FileAccess.get_file_as_string(work.path_join("collisions.txt")).split("\n", false)
	if lines.size() != 6: return false
	var base := lines[0].split_floats(" ", false)
	var peak := lines[5].split_floats(" ", false)
	return is_equal_approx(base[3] - base[0], 1.01) and absf(peak[3] - peak[0] - (1.0 / 6.0 + 0.01)) < 0.00001 \
		and peak[3] < 0.6 and is_equal_approx(peak[5], 1.005)

func check_bent_collision(work: String) -> bool:
	work = work.path_join("bent-collision")
	if DirAccess.make_dir_recursive_absolute(work) != OK: return false
	var outline := PackedVector2Array([Vector2(0, 0), Vector2(4, 0), Vector2(4, 1), Vector2(1, 1), Vector2(1, 4), Vector2(0, 4)])
	var vertices: Array[Vector3] = []
	var cap := Geometry2D.triangulate_polygon(outline)
	for height in [0.0, 1.0]:
		for i in cap: vertices.append(Vector3(outline[i].x, height, outline[i].y))
	for i in outline.size():
		var a := Vector3(outline[i].x, 0.0, outline[i].y)
		var next := outline[(i + 1) % outline.size()]
		var b := Vector3(next.x, 0.0, next.y)
		vertices.append_array([a, b, b + Vector3.UP, a, b + Vector3.UP, a + Vector3.UP])
	# A degenerate face distant from the mesh must never produce a collision box.
	vertices.append_array([Vector3(10, 0, 10), Vector3(10, 0, 10), Vector3(10, 0, 10)])
	var source := work.path_join("bent.glb")
	fixture(source, vertices)
	var plan := {"anchor": [0, 0, 0], "collision_slots": 16, "collision_boxes_per_prop": 16, "refine_collisions": true, "props": [
		{"path": source, "label": "bent barrier", "scale": 1.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), plan): return false
	var boxes := []
	for line in FileAccess.get_file_as_string(work.path_join("collisions.txt")).split("\n", false):
		var coordinates := line.split_floats(" ", false)
		if coordinates.size() != 6: return false
		var low := Vector3(coordinates[0], coordinates[1], coordinates[2])
		var high := Vector3(coordinates[3], coordinates[4], coordinates[5])
		boxes.append(AABB(low, high - low))
	return boxes.size() > 1 and boxes.size() <= 16 \
		and boxes.any(func(box): return box.has_point(Vector3(3.0, -0.5, 0.5))) \
		and boxes.any(func(box): return box.has_point(Vector3(0.5, -3.0, 0.5))) \
		and not boxes.any(func(box): return box.has_point(Vector3(3.0, -3.0, 0.5))) \
		and not boxes.any(func(box): return box.has_point(Vector3(10.0, -10.0, 0.0)))

func check_mixed_materials(work: String) -> bool:
	var source := work.path_join("mixed.glb")
	fixture(source, [Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.ZERO, Vector3.BACK, Vector3.RIGHT], false, true)
	var plan := {"anchor": [0, 0, 0], "local_texture": true, "props": [
		{"path": source, "label": "mixed materials", "scale": 1.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), plan): return false
	var report: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json")))
	var atlas := Image.load_from_file(work.path_join("props-albedo.png"))
	if atlas == null or atlas.get_size() != Vector2i(16, 18): return false
	var swatch := atlas.get_pixel(8, 12)
	return report.emission_omitted and atlas.get_pixel(0, 0).is_equal_approx(Color.WHITE) and swatch.r > swatch.g and swatch.g > swatch.b

func check_multiple_textures(work: String) -> bool:
	work = work.path_join("atlas")
	if DirAccess.make_dir_recursive_absolute(work) != OK: return false
	var source := work.path_join("sign.glb")
	fixture(source, [Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.ZERO, Vector3.BACK, Vector3.RIGHT], false, true, true)
	var plan := {"anchor": [0, 0, 0], "local_texture": true, "pack_textures": true, "deterministic_lods": true, "props": [
		{"path": source, "label": "two diffuse textures", "scale": 1.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), plan): return false
	var image := Image.load_from_file(work.path_join("props-albedo.png"))
	if image == null or image.get_size() != Vector2i(64, 128): return false
	var near := work.path_join("lod0.glb")
	var digest := FileAccess.get_sha256(near)
	if digest != FileAccess.get_sha256(work.path_join("lod1.glb")) or digest != FileAccess.get_sha256(work.path_join("lod2.glb")): return false
	var raw := FileAccess.get_file_as_bytes(near)
	var json_size := raw.decode_u32(12)
	var doc: Dictionary = JSON.parse_string(raw.slice(20, 20 + json_size).get_string_from_utf8())
	if int(doc.accessors[0].count) != 6 or int(doc.accessors[3].count) != 6: return false
	var count_white := 0
	var count_tinted := 0
	for i in int(doc.accessors[0].count):
		var offset := 28 + json_size + i * 32
		var normal := Vector3(raw.decode_float(offset + 12), raw.decode_float(offset + 16), raw.decode_float(offset + 20))
		var uv := Vector2(raw.decode_float(offset + 24), raw.decode_float(offset + 28))
		var pixel := Vector2i(uv * Vector2(image.get_size()))
		var color := image.get_pixelv(pixel)
		if not image.get_pixelv(pixel + Vector2i(8, 8)).is_equal_approx(color): return false
		if normal.distance_to(Vector3.BACK) < 0.0001 and color.is_equal_approx(Color.WHITE): count_white += 1
		if normal.distance_to(Vector3.UP) < 0.0001 and color.r > 0.55 and color.r < 0.64 and color.g > 0.20 and color.g < 0.26 and color.b < 0.08:
			count_tinted += 1
	return count_white == 3 and count_tinted == 3

func check_grid_silhouette(work: String) -> bool:
	work = work.path_join("silhouette")
	if DirAccess.make_dir_recursive_absolute(work) != OK: return false
	var source := work.path_join("silhouette.glb")
	var minimum := Vector3(-1, 0, -1)
	var tip := Vector3(1, 0, -1)
	fixture(source, [minimum, tip, Vector3(-1, 0, 1), tip, Vector3(0.6, 0, -0.7), Vector3(0.65, 0, -0.85)])
	var settings := {"anchor": [0, 0, 0], "grid_levels": [2, 0, 0], "deterministic_lods": true, "props": [
		{"path": source, "label": "silhouette bounds", "scale": 1.0, "heading": 0.0, "position": [0, 0, 0]}]}
	if not run_baker(work.path_join("mesh.json"), settings): return false
	var report: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("mesh-result.json")))
	var raw := FileAccess.get_file_as_bytes(work.path_join("lod0.glb"))
	var mesh_json_size := raw.decode_u32(12)
	var doc: Dictionary = JSON.parse_string(raw.slice(20, 20 + mesh_json_size).get_string_from_utf8())
	return report.grid_used and int(doc.accessors[3].count) == 3 and is_equal_approx(float(doc.accessors[0].max[0]), tip.x)

func run() -> void:
	var work := MapperPaths.root().path_join("build/prop-bundle-geometry-tests/%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(work) != OK:
		quit(1)
		return
	var source := work.path_join("hard-edge.glb")
	hard_edge_fixture(source)
	var settings := {"anchor": [0, 0, 0], "preserve_small_meshes": true, "grid_levels": [3, 3, 3], "props": [
		{"path": source, "label": "hard edge", "scale": 2.0, "heading": 90.0, "position": [0, 0, 0]}]}
	var plan := work.path_join("mesh.json")
	if not run_baker(plan, settings):
		quit(1)
		return
	var lod0 := work.path_join("lod0.glb")
	var lod_hash := FileAccess.get_sha256(lod0)
	var same_geometry := not lod_hash.is_empty() and lod_hash == FileAccess.get_sha256(work.path_join("lod1.glb")) \
		and lod_hash == FileAccess.get_sha256(work.path_join("lod2.glb"))
	if not same_geometry:
		printerr("FAIL small prop geometry differs between LODs")
		quit(1)
		return
	var raw := FileAccess.get_file_as_bytes(lod0)
	var mesh_json_size := raw.decode_u32(12)
	var doc: Dictionary = JSON.parse_string(raw.slice(20, 20 + mesh_json_size).get_string_from_utf8())
	var origin_normals: Array[Vector3] = []
	for i in int(doc.accessors[0].count):
		var offset := 28 + mesh_json_size + i * 32
		var position := Vector3(raw.decode_float(offset), raw.decode_float(offset + 4), raw.decode_float(offset + 8))
		if position.is_zero_approx():
			origin_normals.append(Vector3(raw.decode_float(offset + 12), raw.decode_float(offset + 16), raw.decode_float(offset + 20)))
	var correct_normals := origin_normals.size() == 2 and origin_normals.any(func(n): return n.distance_to(Vector3.RIGHT) < 0.0001) \
		and origin_normals.any(func(n): return n.distance_to(Vector3.UP) < 0.0001)
	var ok := correct_normals and int(doc.accessors[3].count) == 6
	print(("PASS" if ok else "FAIL") + " small props retain both faces and the rotated hard edge in each LOD")
	var grid_ok := check_grid_normals(work)
	print(("PASS" if grid_ok else "FAIL") + " grid reduction retains authored normals on the surviving faces")
	var separated_ok := check_grid_separation(work)
	print(("PASS" if separated_ok else "FAIL") + " grid reduction keeps disconnected faces and narrow supports in the same cell")
	var winding_ok := check_grid_winding(work)
	print(("PASS" if winding_ok else "FAIL") + " grid reduction preserves face winding around a triangle that would flip")
	var silhouette_ok := check_grid_silhouette(work)
	print(("PASS" if silhouette_ok else "FAIL") + " grid reduction preserves the outer edge of the silhouette")
	var collision_ok := check_tapered_collision(work)
	print(("PASS" if collision_ok else "FAIL") + " tapered colliders preserve the base and leave the space beside the top free")
	var bent_ok := check_bent_collision(work)
	print(("PASS" if bent_ok else "FAIL") + " adaptive colliders leave the inside of a bend and a distant invalid face clear")
	var materials_ok := check_mixed_materials(work)
	print(("PASS" if materials_ok else "FAIL") + " textured and untextured opaque faces retain their diffuse colours")
	var atlas_ok := check_multiple_textures(work)
	print(("PASS" if atlas_ok else "FAIL") + " both textures, the tint, and their padded UVs survive at all three LODs")
	quit(0 if ok and grid_ok and separated_ok and winding_ok and silhouette_ok and collision_ok and bent_ok and materials_ok and atlas_ok else 1)
