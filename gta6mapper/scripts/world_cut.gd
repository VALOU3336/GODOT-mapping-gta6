class_name MapperWorldCut
extends RefCounted

const TRIANGLE_LIMIT := 180000
const EPSILON := 0.00001
const TRIANGLE := [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]
const CHANNELS := [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]

static func build(parts: Array, cuts: Array) -> Dictionary:
	var result := []
	var triangles := 0
	var changed := false
	for part in parts:
		var mesh: Mesh = part.mesh
		var boxes := []
		for cut in cuts:
			var box: Transform3D = part.xf.affine_inverse() * MapperWorldEdit.unpack_transform(cut.transform)
			var half := MapperWorldEdit.vector(cut.half_size)
			if mesh.get_aabb().intersects(box * AABB(-half, half * 2.0)):
				boxes.append({"inverse": box.affine_inverse(), "half": half})
		if boxes.is_empty():
			result.append(part)
			continue
		if not mesh is ArrayMesh:
			return {"error": MapperI18n.text("La découpe exige un maillage statique triangulé.")}
		var surfaces := []
		var part_changed := false
		for surface in mesh.get_surface_count():
			if mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
				return {"error": MapperI18n.text("La découpe exige un maillage statique triangulé.")}
			var arrays := mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var count := indices.size() if not indices.is_empty() else vertices.size()
			triangles += count / 3
			if triangles > TRIANGLE_LIMIT:
				return {"error": MapperI18n.text("Maillage trop complexe pour cette découpe (180 000 triangles).")}
			for channel in range(Mesh.ARRAY_MAX):
				if channel not in CHANNELS and channel != Mesh.ARRAY_INDEX and arrays[channel] != null and not arrays[channel].is_empty():
					return {"error": MapperI18n.text("Ce maillage utilise des attributs de sommet incompatibles avec la découpe.")}
			var clipped := clip_surface(arrays, boxes, count)
			part_changed = part_changed or clipped.changed
			surfaces.append(clipped.arrays)
		if not part_changed:
			result.append(part)
			continue
		changed = true
		var edited := ArrayMesh.new()
		var faces := PackedVector3Array()
		for surface in surfaces.size():
			var arrays: Array = surfaces[surface]
			if arrays.is_empty(): continue
			edited.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			edited.surface_set_material(edited.get_surface_count() - 1, mesh.surface_get_material(surface))
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			if indices.is_empty():
				faces.append_array(vertices)
			else:
				var previous := faces.size()
				faces.resize(previous + indices.size())
				for i in indices.size(): faces[previous + i] = vertices[indices[i]]
		if not faces.is_empty():
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(faces)
			result.append({"mesh": edited, "xf": part.xf, "shape": shape})
	return {"parts": result, "changed": changed}

static func clip_surface(source: Array, boxes: Array, count: int) -> Dictionary:
	var vertices: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = source[Mesh.ARRAY_INDEX]
	var result := source.duplicate()
	for channel in CHANNELS:
		var data = result[channel]
		if data != null:
			result[channel] = data.duplicate()
	var output := PackedInt32Array()
	var changed := false
	for offset in range(0, count, 3):
		var ids := Vector3i(offset, offset + 1, offset + 2)
		if not indices.is_empty(): ids = Vector3i(indices[offset], indices[offset + 1], indices[offset + 2])
		var polygons := [TRIANGLE]
		for box in boxes:
			var a: Vector3 = box.inverse * vertices[ids.x]
			var b: Vector3 = box.inverse * vertices[ids.y]
			var c: Vector3 = box.inverse * vertices[ids.z]
			var half: Vector3 = box.half
			var low := a.min(b).min(c)
			var high := a.max(b).max(c)
			if low.x > half.x or low.y > half.y or low.z > half.z or high.x < -half.x or high.y < -half.y or high.z < -half.z:
				continue
			var next := []
			for polygon in polygons:
				next.append_array(subtract_box(polygon, a, b, c, half))
			polygons = next
			if polygons.is_empty(): break
		if polygons.size() == 1 and polygons[0] == TRIANGLE:
			output.append(ids.x)
			output.append(ids.y)
			output.append(ids.z)
			continue
		changed = true
		for polygon in polygons:
			var corners := PackedInt32Array()
			for weight in polygon:
				corners.append(append_vertex(result, source, ids, weight))
			for i in range(1, corners.size() - 1):
				output.append(corners[0])
				output.append(corners[i])
				output.append(corners[i + 1])
	if not changed: return {"arrays": source, "changed": false}
	if output.is_empty(): return {"arrays": [], "changed": true}
	result[Mesh.ARRAY_INDEX] = output
	return {"arrays": result, "changed": true}

static func subtract_box(polygon: Array, a: Vector3, b: Vector3, c: Vector3, half: Vector3) -> Array:
	var remaining := polygon
	var exterior := []
	for axis in 3:
		for side in [-1.0, 1.0]:
			var values := Vector3(a[axis], b[axis], c[axis]) * float(side) - Vector3.ONE * half[axis]
			var inside := []
			var outside := []
			var previous: Vector3 = remaining.back()
			var previous_distance := values.dot(previous)
			for current: Vector3 in remaining:
				var distance := values.dot(current)
				if (distance > EPSILON) != (previous_distance > EPSILON):
					var edge := previous.lerp(current, clampf(previous_distance / (previous_distance - distance), 0.0, 1.0))
					inside.append(edge)
					outside.append(edge)
				if distance > EPSILON: outside.append(current)
				else: inside.append(current)
				previous = current
				previous_distance = distance
			if inside.size() < 3: return [polygon]
			if outside.size() >= 3: exterior.append(outside)
			remaining = inside
	return exterior

static func append_vertex(target: Array, source: Array, ids: Vector3i, weight: Vector3) -> int:
	var index: int = target[Mesh.ARRAY_VERTEX].size()
	for channel in CHANNELS:
		var data = source[channel]
		if data == null or data.is_empty(): continue
		var output = target[channel]
		if channel == Mesh.ARRAY_TANGENT:
			var tangent := Vector3.ZERO
			for i in 3:
				var offset: int = ids[i] * 4
				tangent += Vector3(data[offset], data[offset + 1], data[offset + 2]) * weight[i]
			tangent = tangent.normalized()
			output.append(tangent.x)
			output.append(tangent.y)
			output.append(tangent.z)
			output.append(data[ids.x * 4 + 3])
		else:
			var value = data[ids.x] * weight.x + data[ids.y] * weight.y + data[ids.z] * weight.z
			if channel == Mesh.ARRAY_NORMAL: value = value.normalized()
			output.append(value)
		target[channel] = output
	return index
