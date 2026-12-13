class_name MapperWorldEdit
extends RefCounted

const WORLD_LAYER := "Monde"

static func vector(values: Array) -> Vector3:
	return Vector3(float(values[0]), float(values[1]), float(values[2]))

static func pack_vector(value: Vector3) -> Array:
	return [value.x, value.y, value.z]

static func pack_transform(value: Transform3D) -> Array:
	return pack_vector(value.basis.x) + pack_vector(value.basis.y) + pack_vector(value.basis.z) + pack_vector(value.origin)

static func unpack_transform(values: Array) -> Transform3D:
	return Transform3D(Basis(vector(values.slice(0, 3)), vector(values.slice(3, 6)), vector(values.slice(6, 9))), vector(values.slice(9, 12)))

static func identity(model: String, origin: Transform3D) -> String:
	# Round only the identity, not the pose used for rendering.
	var coordinates := PackedStringArray()
	for value in pack_transform(origin):
		coordinates.append(str(roundi(value * 100000.0)))
	return model + "/" + ",".join(coordinates).sha256_text().left(24)

static func make_record(model: String, label: String, origin: Transform3D) -> Dictionary:
	return {
		"model": model, "label": label, "origin": pack_transform(origin), "layer": WORLD_LAYER,
		"offset": [0.0, 0.0, 0.0], "yaw": 0.0, "scale": [1.0, 1.0, 1.0],
		"hidden": false, "removed": false, "replacement": "", "cuts": []
	}

static func effective_transform(edit: Dictionary) -> Transform3D:
	var original := unpack_transform(edit.origin)
	var size := vector(edit.scale)
	var basis := Basis(Vector3.UP, deg_to_rad(float(edit.yaw))) * original.basis * Basis.from_scale(size)
	return Transform3D(basis, original.origin + vector(edit.offset))

static func active(edit: Dictionary, layers: Dictionary) -> bool:
	return bool(layers.get(str(edit.layer), true))

static func numeric(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))

static func numbers(values: Variant, count: int, maximum: float) -> bool:
	if not values is Array or values.size() != count: return false
	for value in values:
		if not numeric(value) or absf(float(value)) > maximum: return false
	return true

static func valid_transform(values: Variant) -> bool:
	return numbers(values, 12, 1000000.0) and absf(unpack_transform(values).basis.determinant()) > 0.000001

static func valid_record(id: String, edit: Variant, catalogue: Dictionary) -> bool:
	if not edit is Dictionary or not edit.get("model") is String: return false
	var model: String = edit.model
	if model.length() != 8 or not model.is_valid_hex_number(): return false
	if not valid_transform(edit.get("origin")) or id != identity(model, unpack_transform(edit.origin)): return false
	if not edit.get("label") is String or not edit.get("layer") is String or str(edit.layer).length() > 80: return false
	if not numbers(edit.get("offset"), 3, 100000.0) or not numbers(edit.get("scale"), 3, 100.0): return false
	if not numeric(edit.get("yaw")) or absf(float(edit.yaw)) > 360: return false
	for value in edit.scale:
		if float(value) < 0.01: return false
	if not edit.get("hidden") is bool or not edit.get("removed") is bool: return false
	if not edit.get("replacement") is String or (edit.replacement != "" and not catalogue.has(edit.replacement)): return false
	if not edit.get("cuts") is Array or edit.cuts.size() > 12: return false
	for cut in edit.cuts:
		if not cut is Dictionary or not valid_transform(cut.get("transform")) or not numbers(cut.get("half_size"), 3, 100.0): return false
		for extent in cut.half_size:
			if extent < 0.01: return false
	return true
