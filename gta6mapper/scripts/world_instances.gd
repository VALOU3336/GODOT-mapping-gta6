class_name MapperWorldInstances
extends RefCounted

const EDIT = preload("res://scripts/world_edit.gd")

static func mount_group(model: String, info: Dictionary, parts: Array, edits: Dictionary, resolve: Callable, plots := []) -> Node3D:
	var group := Node3D.new()
	group.set_meta("signature", info.signature)
	if info.get("visual_only", false):
		mount_ground_cover(group, floats(info), parts)
		return group
	var whole := AABB() if plots.is_empty() else parts_bounds(parts)
	var by_foot := MapperRuntimeExport.movable(str(info.get("label", "")).to_lower())
	var original := []
	var altered := []
	var records := {}
	var footprints := []
	for pose in poses(info):
		var id := EDIT.identity(model, pose)
		if records.has(id): continue
		var edit: Dictionary = edits.get(id, {})
		var base := EDIT.make_record(model, info.get("label", model), pose)
		var entry := {"id": id, "base": base, "pose": pose, "bounds": AABB(), "shapes": [], "shown": true}
		records[id] = entry
		if not plots.is_empty() and (edit.is_empty() or stays_in_place(edit)) and MapperPlot.hides(plots, model, whole, pose, by_foot):
			entry.shown = false
			entry.plot = true
			group.set_meta("plot_hidden", true)
		elif edit.is_empty():
			original.append(entry)
		else:
			entry.pose = EDIT.effective_transform(edit)
			entry.shown = not edit.hidden and not edit.removed
			if entry.shown: altered.append({"entry": entry, "parts": resolve.call(id, edit, parts)})
	for id in info.get("additional", []):
		if records.has(id) or not edits.has(id): continue
		var edit: Dictionary = edits[id]
		var pose := EDIT.effective_transform(edit)
		var entry := {"id": id, "base": EDIT.make_record(model, edit.label, EDIT.unpack_transform(edit.origin)), "pose": pose,
			"bounds": AABB(), "shapes": [], "shown": true, "relocated": true}
		records[id] = entry
		altered.append({"entry": entry, "parts": resolve.call(id, edit, parts)})
	for part in parts:
		mount_part(group, part, original, footprints)
	for item in altered:
		for part in item.parts:
			mount_part(group, part, [item.entry], footprints)
	var bounds := AABB()
	var first := true
	for entry in records.values():
		if not entry.shown: continue
		var box: AABB = entry.bounds
		if not entry.get("bounded", false): continue
		bounds = box if first else bounds.merge(box)
		first = false
	group.set_meta("bounds", bounds)
	group.set_meta("footprints", footprints)
	group.set_meta("world_records", records)
	return group

static func parts_bounds(parts: Array) -> AABB:
	var bounds := AABB()
	for i in parts.size():
		var box: AABB = parts[i].xf * parts[i].mesh.get_aabb()
		bounds = box if i == 0 else bounds.merge(box)
	return bounds

# An original that was moved or replaced is no longer what the plot clears.
static func stays_in_place(edit: Dictionary) -> bool:
	return edit.replacement == "" and EDIT.vector(edit.offset).is_zero_approx() and is_zero_approx(fposmod(float(edit.yaw), 360.0))

# Placements prepared by the provider: twelve numbers each, for a pose or a row of a MultiMesh.
static func floats(info: Dictionary) -> PackedFloat32Array:
	return Marshalls.base64_to_raw(info.poses).to_float32_array() if info.get("poses", "") != "" else PackedFloat32Array()

static func poses(info: Dictionary) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	for matrix in info.get("transforms", []): result.append(MapperLiveWorld.game_transform(matrix))
	var v := floats(info)
	for i in range(0, v.size(), 12):
		result.append(Transform3D(Vector3(v[i], v[i + 1], v[i + 2]), Vector3(v[i + 3], v[i + 4], v[i + 5]), Vector3(v[i + 6], v[i + 7], v[i + 8]), Vector3(v[i + 9], v[i + 10], v[i + 11])))
	return result

static func mount_ground_cover(group: Node3D, rows: PackedFloat32Array, parts: Array) -> void:
	var bounds := AABB()
	var first := true
	for part in parts:
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = part.mesh
		multimesh.instance_count = rows.size() / 12
		multimesh.buffer = rows
		var part_bounds := multimesh.get_aabb()
		bounds = part_bounds if first else bounds.merge(part_bounds)
		first = false
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = multimesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		group.add_child(instance)
	group.set_meta("bounds", bounds)

static func mount_part(group: Node3D, part: Dictionary, entries: Array, footprints: Array) -> void:
	if entries.is_empty(): return
	var mesh: Mesh = part.mesh
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = entries.size()
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	group.add_child(instance)
	if part.shape == null and part.has("faces"):
		if not group.has_meta("hollow"): group.set_meta("hollow", [])
		group.get_meta("hollow").append({"part": part, "entries": entries})
	var body: StaticBody3D
	if part.shape != null:
		body = solid_body()
		group.add_child(body)
	var mesh_bounds := mesh.get_aabb()
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var xf: Transform3D = entry.pose * part.xf
		multimesh.set_instance_transform(i, xf)
		if body != null: add_shape(body, part.shape, xf, entry)
		var box := xf * mesh_bounds
		entry.bounds = box if not entry.get("bounded", false) else entry.bounds.merge(box)
		entry.bounded = true
		if box.size.y <= 5 and box.size.x >= 5 and box.size.z >= 5:
			footprints.append(box)

static func solid_body() -> StaticBody3D:
	var body := StaticBody3D.new()
	body.set_meta("map_kind", "live")
	body.collision_layer = 2
	body.collision_mask = 0
	return body

static func add_shape(body: StaticBody3D, resource: Shape3D, xf: Transform3D, entry: Dictionary) -> void:
	var shape := CollisionShape3D.new()
	shape.shape = resource
	shape.transform = xf
	shape.set_meta("world_id", entry.id)
	body.add_child(shape)
	entry.shapes.append(shape)

# Builds the collisions of a group left without. False when `until` (in ticks) comes first: call again to go on.
static func make_solid(group: Node3D, until := 0) -> bool:
	var waiting: Array = group.get_meta("hollow", [])
	while not waiting.is_empty():
		var part: Dictionary = waiting[0].part
		# Shapes stay with the model: its next instances have them at once.
		if not part.has("shapes"): part.shapes = []
		while part.shapes.size() < MapperModelFile.pieces(part):
			if until > 0 and Time.get_ticks_usec() >= until: return false
			part.shapes.append(MapperModelFile.shape(part, part.shapes.size()))
		part.faces.data = PackedByteArray()
		var body := solid_body()
		for entry in waiting[0].entries:
			var xf: Transform3D = entry.pose * part.xf
			for shape in part.shapes: add_shape(body, shape, xf, entry)
		# Last: a body meets rays at once with the shapes it brings, but later with those it is given.
		group.add_child(body)
		waiting.pop_front()
	return true

# Whether a segment meets the box of an instance that has no collisions yet.
static func crosses(group: Node3D, from: Vector3, to: Vector3) -> bool:
	for item in group.get_meta("hollow", []):
		for entry in item.entries:
			if entry.bounds.grow(0.05).intersects_segment(from, to) != null: return true
	return false
