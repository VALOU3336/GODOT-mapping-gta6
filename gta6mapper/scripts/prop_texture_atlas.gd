extends RefCounted

const GUTTER := 16
const BORDER := Vector2i(GUTTER, GUTTER)
const MAX_SIZE := 4096

static func pack(textures: Array[Image], surfaces: Array[Dictionary], solids: Array[Dictionary], uvs: PackedVector2Array) -> Dictionary:
	var images := textures.duplicate()
	var solid_ids := {}
	for surface in solids:
		var color := Color(surface.color, 1.0)
		if solid_ids.has(color): continue
		solid_ids[color] = images.size()
		var swatch := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
		swatch.fill(color)
		images.append(swatch)
	var layout := find_layout(images)
	if layout.is_empty():
		return {"error": MapperI18n.text("les textures du GLB dépassent la place disponible dans un atlas de 4096 × 4096 sans réduire leur résolution")}
	var size: Vector2i = layout.size
	var remapped := uvs.duplicate()
	for surface in surfaces:
		var origin := Vector2(layout.origins[surface.tile])
		var pixels := Vector2(images[surface.tile].get_size())
		for i in range(surface.start, surface.start + surface.count):
			var uv := remapped[i]
			if not uv.is_finite() or uv.x < -0.00001 or uv.y < -0.00001 or uv.x > 1.00001 or uv.y > 1.00001:
				return {"error": MapperI18n.text("les coordonnées de texture répétées sortent de la zone prise en charge par l’atlas")}
			remapped[i] = (origin + uv.clamp(Vector2.ZERO, Vector2.ONE) * pixels) / Vector2(size)
	for surface in solids:
		var tile: int = solid_ids[Color(surface.color, 1.0)]
		var center := (Vector2(layout.origins[tile]) + Vector2(0.5, 0.5)) / Vector2(size)
		for i in range(surface.start, surface.start + surface.count): remapped[i] = center
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	for i in images.size():
		blit_with_border(image, images[i], layout.origins[i])
	return {"error": "", "image": image, "uvs": remapped}

static func find_layout(images: Array[Image]) -> Dictionary:
	var sizes: Array[Vector2i] = []
	var order: Array[int] = []
	for image in images:
		order.append(sizes.size())
		sizes.append(image.get_size() + 2 * BORDER)
	order.sort_custom(func(a, b): return sizes[a].y > sizes[b].y if sizes[a].y != sizes[b].y else a < b)
	var best := {}
	var best_area := MAX_SIZE * MAX_SIZE + 1
	for width in [64, 128, 256, 512, 1024, 2048, MAX_SIZE]:
		var origins: Array[Vector2i] = []
		origins.resize(sizes.size())
		var cursor := Vector2i.ZERO
		var row_height := 0
		var fits := true
		for index in order:
			var tile := sizes[index]
			if tile.x > width:
				fits = false
				break
			if cursor.x + tile.x > width:
				cursor = Vector2i(0, cursor.y + row_height)
				row_height = 0
			row_height = maxi(row_height, tile.y)
			if cursor.y + row_height > MAX_SIZE:
				fits = false
				break
			origins[index] = cursor + BORDER
			cursor.x += tile.x
		if not fits: continue
		var height := nearest_po2(cursor.y + row_height)
		if width * height < best_area:
			best_area = width * height
			best = {"size": Vector2i(width, height), "origins": origins}
	return best

static func blit_with_border(atlas: Image, image: Image, origin: Vector2i) -> void:
	var size := image.get_size()
	atlas.blit_rect(image, Rect2i(Vector2i.ZERO, size), origin)
	# Duplicate edge texels to keep adjacent colours out of the first mip levels.
	for edge: int in [0, 1]:
		var strip := image.get_region(Rect2i(edge * (size.x - 1), 0, 1, size.y))
		strip.resize(GUTTER, size.y, Image.INTERPOLATE_NEAREST)
		atlas.blit_rect(strip, Rect2i(Vector2i.ZERO, strip.get_size()), origin + Vector2i(-GUTTER if edge == 0 else size.x, 0))
	for edge: int in [0, 1]:
		var strip := atlas.get_region(Rect2i(origin.x - GUTTER, origin.y + edge * (size.y - 1), size.x + 2 * GUTTER, 1))
		strip.resize(strip.get_width(), GUTTER, Image.INTERPOLATE_NEAREST)
		var y := -GUTTER if edge == 0 else size.y
		atlas.blit_rect(strip, Rect2i(Vector2i.ZERO, strip.get_size()), origin + Vector2i(-GUTTER, y))

static func apply_tint(image: Image, tint: Color) -> void:
	if tint.is_equal_approx(Color.WHITE): return
	var linear := tint.srgb_to_linear()
	var transfer := PackedByteArray()
	transfer.resize(256 * 3)
	for i in 256:
		var sample := float(i) / 255.0
		var input := Color(sample, sample, sample).srgb_to_linear()
		var output := (input * linear).linear_to_srgb().clamp()
		transfer[i * 3] = roundi(output.r * 255.0)
		transfer[i * 3 + 1] = roundi(output.g * 255.0)
		transfer[i * 3 + 2] = roundi(output.b * 255.0)
	var data := image.get_data()
	for i in range(0, data.size(), 4):
		for channel in 3: data[i + channel] = transfer[data[i + channel] * 3 + channel]
		data[i + 3] = 255
	image.set_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, data)
