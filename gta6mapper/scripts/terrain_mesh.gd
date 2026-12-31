class_name MapperTerrainMesh
extends RefCounted

const N := MapperTerrain.SIZE
const S := MapperTerrain.STRIDE
const TONES := ["61763d", "dcc394", "83817b", "865d3e"]

# Subdivide each painted metre into 4 x 4 cells. Keep this topology first
# in all LODs, in the same order as terrain_collision::faces.
const D := 4
const GRID := N * D
const WIDTH := GRID + 1
const RES := 512
const PAD := 32
const INNER := RES - 2 * PAD

static func sample_at(at: Vector2, width: int) -> Vector4:
	var cell := at.floor().min(Vector2.ONE * (width - 2))
	var f := at - cell
	var i := int(cell.y) * width + int(cell.x)
	# Interpolate shared borders in the same direction on adjoining tiles.
	if f.x == 1: return Vector4(i+1, 0, f.y, 1)
	if f.y == 1: return Vector4(i+width, f.x, 0, 1)
	if f.x + f.y <= 1.0: return Vector4(i, f.x, f.y, 1)
	return Vector4(i + width + 1, 1 - f.x, 1 - f.y, -1)

static func blend(values, a: Vector4, width: int):
	var i := int(a.x)
	var step := int(a.w)
	if a.z == 0: return values[i] + (values[i + step] - values[i]) * a.y
	if a.y == 0: return values[i] + (values[i + step * width] - values[i]) * a.z
	return values[i] + (values[i + step] - values[i]) * a.y + (values[i + step * width] - values[i]) * a.z

static func detail(p: Vector2, w: Color) -> float:
	var ripple := sin(7.5*p.x + 3.2*p.y + 1.3*sin(1.7*p.y) + 0.6*cos(2.2*p.x))
	var facet := absf(sin(3.2*p.x + 2.4*p.y) + 0.7*cos(4.5*p.y - 1.4*p.x))
	var grain := sin(9.2*p.x + 2.7*p.y)*cos(8.7*p.y - 4.1*p.x)
	var ridge := smoothstep(0.39, 0.77, facet + 0.17 * grain)
	return w.g * (0.018*ripple + 0.005*grain) + w.b * (0.115*ridge + 0.075*facet + 0.04*grain) + w.a * 0.011*grain

# Vary borders in world space, without changing solid paint, shared vertices
# or the identity of the dominant collision material on pure ground.
static func edge_weights(w: Color, p: Vector2) -> Color:
	var strongest := maxf(maxf(w.r,w.g),maxf(w.b,w.a))
	if strongest >= 0.99999: return w
	var warp := sin(0.83*p.x + 0.61*p.y) + cos(1.31*p.y - 0.47*p.x)
	var wave := 0.50*sin(p.x*2.3 + p.y*1.7 + warp) + 0.30*cos(p.x*6.4 - p.y*4.3) + 0.20*sin(p.y*11.5+p.x*9.1)
	var v := Color()
	var total := 0.0
	for i in 4:
		var weight := clampf(w[i],0.0,1.0)
		var bias: float = wave * [0.55,-0.45,0.31,-0.27][i]
		v[i] = weight * (1.0 + bias*(1.0-weight))
		total += v[i]
	return v / total if total > 0.0 else w

static func arrays(t: Dictionary) -> Array:
	var pos := PackedVector3Array()
	var normal := PackedVector3Array()
	var uv := PackedVector2Array()
	var paint := PackedColorArray()
	var indices := PackedInt32Array()
	var heights := PackedFloat32Array()
	var slopes := PackedVector2Array()
	var channels := PackedColorArray()
	for i in t.points.size():
		var p: Array = t.points[i]
		heights.append(MapperTerrain.height(p))
		slopes.append(Vector2(t.slopes[2*i], t.slopes[2*i+1]))
		channels.append(Color(p[2], p[3], p[4], p[5]))
	var origin := Vector2(t.origin[0], t.origin[1])
	for y in WIDTH:
		for x in WIDTH:
			var i := y * WIDTH + x
			var local := Vector2(x, y) / D
			var at := sample_at(local, S)
			var p := origin + local
			var w := edge_weights(blend(channels, at, S), p)
			var h: float = blend(heights, at, S) + detail(p, w)
			pos.append(Vector3(local.x, h, -local.y))
			uv.append(local / N)
			paint.append(w)
			var slope: Vector2 = blend(slopes, at, S)
			for axis in 2:
				var step := Vector2.ZERO
				step[axis] = 0.125
				slope[axis] += (detail(p+step, w) - detail(p-step, w)) * 4.0
			normal.append(Vector3(-slope.x, 1, slope.y).normalized())
			if x < GRID and y < GRID:
				indices.append_array(PackedInt32Array([i, i + WIDTH, i + 1, i + 1, i + WIDTH, i + WIDTH + 1]))
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = pos
	a[Mesh.ARRAY_NORMAL] = normal
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_COLOR] = paint
	a[Mesh.ARRAY_INDEX] = indices
	return a

# The blade roots follow the actual subdivided triangle. Double winding
# keeps the thin leaves visible from either side on opaque prop shaders.
static func vegetate(a: Array, t: Dictionary, tuft := false) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(t.origin[0]) * 73856093 ^ int(t.origin[1]) * 19349663 ^ 521
	var pos: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var paint: PackedColorArray = a[Mesh.ARRAY_COLOR]
	var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var mid := indices.size()
	for clump in (56 if tuft else 768):
		if clump == 144: mid = indices.size()
		var centre := Vector2(rng.randf(), rng.randf()) * (N - 0.06) + Vector2.ONE * 0.03
		var length: float
		if tuft:
			centre = Vector2.from_angle(rng.randf()*TAU) * sqrt(rng.randf()) * 0.32
			length = rng.randf_range(0.30, 0.59) * (1.0 - centre.length())
		else:
			var point := sample_at(centre * D, WIDTH)
			var w: Color = blend(paint, point, WIDTH)
			var n: Vector3 = blend(normals, point, WIDTH)
			if rng.randf() >= smoothstep(0.34, 0.88, w.r) or n.y < 0.65: continue
			length = rng.randf_range(0.058, 0.18) * sqrt(w.r)
		var angle := rng.randf_range(0, TAU)
		for blade in 4:
			angle += rng.randf_range(1.0, 2.2)
			var dir := Vector2.from_angle(angle)
			var foot: Vector3 = Vector3(centre.x, 0, -centre.y) if tuft else blend(pos, sample_at((centre+dir*0.022)*D, WIDTH), WIDTH)
			var side := Vector3(dir.y, 0, dir.x) * rng.randf_range(0.004,0.008)
			if tuft: side *= 1.65
			var bend := Vector3(dir.x+0.32, 0, -dir.y) * rng.randf_range(0.28, 0.81) * length
			var rise := Vector3.UP * rng.randf_range(0.62, 1.18) * length
			var joint := foot + bend*0.19 + rise*0.56
			var tip := foot + bend + rise
			var first := pos.size()
			foot -= Vector3.UP * 0.008
			pos.append_array(PackedVector3Array([foot-side, foot+side, joint-side*0.70, joint+side*0.70, tip]))
			var shade := rng.randf_range(0.55, 1.0)
			for j in 5:
				var progress := 0.5 * (j >> 1)
				normals.append(Vector3(dir.x, 0.52+progress, -dir.y).normalized())
				uv.append(Vector2(shade, progress))
				paint.append(Color(0,0,0,0))
			for k in 3:
				var v := first+k
				indices.append_array(PackedInt32Array([v,v+1,v+2,v,v+2,v+1]))
	a[Mesh.ARRAY_VERTEX] = pos
	a[Mesh.ARRAY_NORMAL] = normals
	a[Mesh.ARRAY_COLOR] = paint
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_INDEX] = indices
	if tuft: return [indices, indices.slice(0, 24*24), indices.slice(0, 8*24)]
	return [indices, indices.slice(0, mid), indices.slice(0, GRID*GRID*6)]

static func collision_materials(a: Array) -> String:
	var indices: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var paint: PackedColorArray = a[Mesh.ARRAY_COLOR]
	var result := "TERRAIN_GRID_16_V2 "
	for i in range(0, GRID * GRID * 6, 3):
		var w := paint[indices[i]] + paint[indices[i+1]] + paint[indices[i+2]]
		result += "1" if w.g > maxf(w.r, maxf(w.b, w.a)) else "0"
	return result

static func export_uv(a: Array):
	var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
	for i in uv.size():
		if i < WIDTH*WIDTH: uv[i] = (Vector2.ONE*PAD + uv[i]*INNER) / RES
		else: uv[i] = Vector2(32.0+uv[i].x*400.0, 4.0+uv[i].y*12.0)/RES
	a[Mesh.ARRAY_TEX_UV] = uv

static func texture_path(digest: String) -> String:
	return MapperPaths.cache().path_join("live/models-v3/textures/" + digest + ".png")

static func original(id: String) -> Image:
	if not MapperTerrain.valid_layer(id, 0) or id.length() != 66: return null
	var path := texture_path(id.left(64))
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 24 or file.get_length() > 67108864: return null
	var bytes := file.get_buffer(file.get_length())
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	if hash.finish().hex_encode() != id.left(64): return null
	var header := StreamPeerBuffer.new()
	header.big_endian = true
	header.data_array = bytes.slice(16, 24)
	var side := header.get_u32()
	if side < 4 or side > 4096 or side % 2 != 0 or header.get_u32() != side: return null
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK: return null
	var half := side >> 1
	var slot := int(id[65])
	return image.get_region(Rect2i((slot % 2) * half, (slot >> 1) * half, half, half))

static func default_image(slot: int) -> Image:
	var noise := FastNoiseLite.new()
	noise.seed = 83 + slot
	noise.frequency = [0.2, 0.35, 0.05, 0.09][slot]
	var img := noise.get_seamless_image(256, 256)
	img.convert(Image.FORMAT_RGBA8)
	var base := Color(TONES[slot])
	var fine := RandomNumberGenerator.new()
	fine.seed = 3187
	for y in 256:
		for x in 256:
			var shade := (img.get_pixel(x, y).r - 0.5) * 0.43 + 1.0
			if slot == 0:
				shade += fine.randf_range(-0.15, 0.15)
			img.set_pixel(x, y, Color(base.r * shade, base.g * shade, base.b * shade))
	return img

static func layer_image(id: String, slot: int) -> Image:
	if not MapperTerrain.valid_layer(id, slot): return null
	return default_image(slot) if id == MapperTerrain.DEFAULTS[slot] else original(id)

static func bake(t: Dictionary, paint: PackedColorArray) -> Image:
	var layers := []
	for i in 4:
		var image := layer_image(t.layers[i], i)
		if image == null: return null
		image.resize(INNER, INNER, Image.INTERPOLATE_LANCZOS)
		layers.append(image)
	var diffuse := Image.create(RES, RES, false, Image.FORMAT_RGB8)
	for y in RES:
		for x in RES:
			if y < 20:
				var blade := Color("344224").lerp(Color("aec857"), smoothstep(3, 17, y))
				diffuse.set_pixel(x, y, blade * (0.36 + x / 520.0))
				continue
			var at := (Vector2(x-PAD, y-PAD) + Vector2.ONE*0.5) * (float(GRID) / INNER)
			var w: Color = blend(paint, sample_at(at.clamp(Vector2.ZERO, Vector2.ONE*GRID), WIDTH), WIDTH)
			# Break up the strip at the margin without changing the triangle material.
			var world := Vector2(t.origin[0], t.origin[1]) + at / D
			var fleck := sin(world.x*22.2 + world.y*17.4 + sin(world.y*13.7))*cos(world.y*25.8-world.x*9.2)
			var fringe := w.r*w.g*0.68*fleck
			w.r += fringe
			w.g -= fringe
			var rgb := Color.BLACK
			for j in 4:
				if w[j] > 0: rgb += layers[j].get_pixel(posmod(x-PAD, INNER), posmod(y-PAD, INNER)).srgb_to_linear() * w[j]
			var p := world
			var grain := sin(31.3*p.x+20.1*p.y)*sin(21.3*p.y-18.7*p.x)
			var shade := 1.0 + (0.025 + w.r*0.07 + w.b*0.065)*grain
			shade -= w.r*(0.08 + 0.12*sin(2.2*p.x-1.6*p.y)*cos(3.1*p.y+0.7*p.x))
			# The layered meadow shader is darker and greener than the prop
			# shader. Match it in linear space as the paint tends to pure grass.
			# Keep the correction independent of the tile and its neighbours.
			var meadow := smoothstep(0.34, 0.98, w.r)
			rgb *= Color.WHITE.lerp(Color(0.56, 0.69, 0.41), meadow)
			shade += w.r * (0.12 + 0.07 * fleck)
			# Reduce the bright band on the last metres before pure sand.
			shade += 0.46*smoothstep(0.55, 1.0, w.g)
			if w.b > 0.001:
				var stratum := p.x*15.0 + p.y*32.0 + 1.6*sin(4.0*p.x + 3.0*p.y)
				var vein := smoothstep(0.82, 1.0, sin(stratum + 0.8*sin(3.0*stratum)))
				shade -= w.b * (0.04 + vein * 0.12)
				rgb *= Color.WHITE.lerp(Color(1.48, 1.15, 0.85), w.b)
			diffuse.set_pixel(x, y, (rgb * shade).linear_to_srgb())
	return diffuse
