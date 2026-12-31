class_name MapperIcons
extends RefCounted

# Outline icons drawn for the Mapper on a 24 × 24 grid. They are rasterised once per size and colour.
const SHAPES := {
	"add": "<path d='M12 5v14M5 12h14'/>",
	"alert": "<path d='M12 4 2.8 20h18.4z'/><path d='M12 10v4.5M12 17.2v.1'/>",
	"bookmark": "<path d='M6.5 4h11v16L12 15.6 6.5 20z'/>",
	"brush": "<path d='M19.5 3.5 10 12.5l2.5 2.5 8-10.5zM9 13.5c-2.5 0-3.8 1.6-4 3.5-.1 1.3-.6 2.2-1.5 2.8 1 .5 2.2.7 3.5.7 2.8 0 4.5-1.6 4.5-4.2z'/>",
	"building": "<path d='M5 20.5V4h9v16.5M14 9.5h5v11M3 20.5h18M8 8h3M8 12h3M8 16h3'/>",
	"camera": "<path d='M3.5 7.5h4L9 5h6l1.5 2.5h4v11.5h-17z'/><circle cx='12' cy='13' r='3.3'/>",
	"car": "<path d='M3 16.5v-4l2.6-1L7.5 7h8l3 4.5 2.5.8v4.2z'/><path d='M5.6 11.5h12.9'/><circle cx='7.5' cy='17' r='1.9'/><circle cx='16.5' cy='17' r='1.9'/>",
	"check": "<path d='m5 12.5 4.5 4.5L19 7.5'/>",
	"chevron_down": "<path d='m7 10 5 5 5-5'/>",
	"chevron_left": "<path d='m14.5 6-6 6 6 6'/>",
	"chevron_right": "<path d='m9.5 6 6 6-6 6'/>",
	"close": "<path d='m6.5 6.5 11 11M17.5 6.5l-11 11'/>",
	"copy": "<rect x='8.5' y='8.5' width='11.5' height='11.5' rx='2'/><path d='M15.5 8.5V4H4v11.5h4.5'/>",
	"crane": "<path d='M6 20.5V4M3.5 20.5h5M3.5 7.5H20M6 4l9 3.5M16.5 7.5V12M14 12h5v4.5h-5z'/>",
	"crate": "<path d='M4 6h16v13.5H4zM4 10h16M10 13.5h4M7 3.5h10L20 6M7 3.5 4 6'/>",
	"cube": "<path d='m12 3 8 4.5v9L12 21l-8-4.5v-9z'/><path d='m4 7.5 8 4.5 8-4.5M12 12v9'/>",
	"cut": "<path d='M4 4h16v16H4z'/><path d='M9.5 20v-9.5h5V20'/>",
	"download": "<path d='M12 4v11M7.5 10.8 12 15.3l4.5-4.5M4.5 16.5V20h15v-3.5'/>",
	"edit": "<path d='M4.5 19.5 5.5 15 16 4.5l3.5 3.5L9 18.5z'/><path d='m13.5 7 3.5 3.5'/>",
	"eraser": "<path d='m9 20-5.5-5.5L14 4l6 6L10 20zM8.5 9.5l6 6M9 20h11'/>",
	"export": "<path d='M12 15V4M7.5 8.5 12 4l4.5 4.5M4.5 14v6h15v-6'/>",
	"external": "<path d='M14 4.5h5.5V10M19.5 4.5 11 13M17 14v5.5H4.5V7H10'/>",
	"eye": "<path d='M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z'/><circle cx='12' cy='12' r='2.8'/>",
	"eye_off": "<path d='M4 4.5 20 19.5M9.5 6c.8-.3 1.6-.5 2.5-.5 6 0 9.5 6.5 9.5 6.5a17 17 0 0 1-3 3.7M6 8.3A17 17 0 0 0 2.5 12S6 18.5 12 18.5c1.3 0 2.5-.3 3.5-.8'/>",
	"fence": "<path d='M4 20V7.5L6 5l2 2.5V20zM10 20V7.5L12 5l2 2.5V20zM16 20V7.5L18 5l2 2.5V20zM8 11h2M14 11h2M8 16h2M14 16h2'/>",
	"file": "<path d='M6 3.5h7.5L18.5 8.5v12H6z'/><path d='M13 3.8V9h5.2'/>",
	"flatten": "<path d='M3 14h18M3 18.5h18M12 3v7.5M9 7.8l3 3 3-3'/>",
	"focus": "<path d='M4 8.5V4h4.5M15.5 4H20v4.5M20 15.5V20h-4.5M8.5 20H4v-4.5'/><circle cx='12' cy='12' r='2.5'/>",
	"folder": "<path d='M3.5 6h6l2 2.5h9V19h-17z'/>",
	"globe": "<circle cx='12' cy='12' r='8.5'/><path d='M3.5 12h17M12 3.5c5 5.5 5 11.5 0 17M12 3.5c-5 5.5-5 11.5 0 17'/>",
	"grid": "<path d='M4 4h16v16H4zM4 9.3h16M4 14.7h16M9.3 4v16M14.7 4v16'/>",
	"ground": "<path d='M12 3.5V14M7.5 9.8l4.5 4.5 4.5-4.5M4 19.5h16'/>",
	"help": "<circle cx='12' cy='12' r='8.5'/><path d='M9.5 9.6c.2-1.5 1.2-2.3 2.6-2.3 1.5 0 2.6.9 2.6 2.3 0 1.8-2.6 2.1-2.6 4M12.1 16.7v.1'/>",
	"hill": "<path d='M2.5 19.5 9 8l4 6.5 2.5-3.5 6 8.5z'/>",
	"hill_down": "<path d='M3 13c4 0 4.5 6.5 9 6.5s5-6.5 9-6.5M12 3.5v9M9 9.8l3 3 3-3'/>",
	"hill_up": "<path d='M3 19.5c4 0 4.5-6.5 9-6.5s5 6.5 9 6.5M12 10V3M9 5.7l3-3 3 3'/>",
	"home": "<path d='m3.5 11.5 8.5-7.5 8.5 7.5M6 9.5V20h4.5v-5.5h3V20H18V9.5'/>",
	"info": "<circle cx='12' cy='12' r='8.5'/><path d='M12 11.2v5M12 7.8v.1'/>",
	"lamp": "<path d='M8 4h8l3 8H5zM12 12v8M8.5 20h7'/>",
	"layers": "<path d='m12 3.5 8.5 4.5L12 12.5 3.5 8z'/><path d='m3.5 12 8.5 4.5 8.5-4.5M3.5 16l8.5 4.5 8.5-4.5'/>",
	"list": "<path d='M9 6.5h11M9 12h11M9 17.5h11M4.5 6.5h.1M4.5 12h.1M4.5 17.5h.1'/>",
	"lock": "<rect x='5' y='10.5' width='14' height='9.5' rx='2'/><path d='M8 10.5V8a4 4 0 0 1 8 0v2.5'/>",
	"lock_open": "<rect x='5' y='10.5' width='14' height='9.5' rx='2'/><path d='M8 10.5V7.5a4 4 0 0 1 7.7-1.4'/>",
	"magnet": "<path d='M5 4v8a7 7 0 0 0 14 0V4h-4.5v8a2.5 2.5 0 0 1-5 0V4zM5 8h4.5M14.5 8H19'/>",
	"map": "<path d='M3.5 6 9 4l6 2 5.5-2v14L15 20l-6-2-5.5 2zM9 4v14M15 6v14'/>",
	"minus": "<path d='M5 12h14'/>",
	"more": "<path d='M5.5 12h.1M12 12h.1M18.5 12h.1' stroke-width='2.8'/>",
	"move": "<path d='M12 3v18M3 12h18M9.5 5.5 12 3l2.5 2.5M9.5 18.5 12 21l2.5-2.5M5.5 9.5 3 12l2.5 2.5M18.5 9.5 21 12l-2.5 2.5'/>",
	"palm": "<path d='M12.5 20.5c.8-4 .8-8-.5-12M12 8.5C10.5 5.5 7.5 4.5 4.5 6.5c3-.3 5.5.2 7.5 2zM12 8.5c1-3 4-4.5 7-3-3 .2-5 1-7 3zM12 8.5c-3-.5-6 1-6.5 4.5 1.7-2.7 3.8-3.9 6.5-4.5zM12 8.5c3-.3 6 1.5 6.5 5-1.8-2.8-3.8-4.3-6.5-5zM7.5 20.5h9'/>",
	"panels": "<rect x='3.5' y='4.5' width='17' height='15' rx='2'/><path d='M9 4.5v15M15 4.5v15'/>",
	"person": "<circle cx='12' cy='7.5' r='3.5'/><path d='M5 20.5c.5-4.5 3-6.5 7-6.5s6.5 2 7 6.5'/>",
	"pin": "<path d='M12 21s6.5-6 6.5-11a6.5 6.5 0 0 0-13 0c0 5 6.5 11 6.5 11z'/><circle cx='12' cy='10' r='2.3'/>",
	"pipette": "<path d='m13 7 4 4M14.5 9.5 6.5 17.5 4 20l.5-3.5 8.5-8.5M11.5 5.5l7 7M15 6l2-2a2.1 2.1 0 0 1 3 3l-2 2'/>",
	"play": "<path d='M7.5 4.5v15l12-7.5z'/>",
	"pointer": "<path d='m5 4 14.5 6-6 2.5L11 18.5z'/><path d='m13.5 12.5 5 5'/>",
	"plot": "<path d='M4 8V4h4M11 4h2.5M16.5 4H20v4M20 11v2.5M20 16.5V20h-3.5M13.5 20H11M8 20H4v-3.5M4 13.5V11'/><path d='m9.5 9.5 5 5M14.5 9.5l-5 5'/>",
	"redo": "<path d='M15.5 4.5 20 9l-4.5 4.5'/><path d='M20 9H10a5.5 5.5 0 0 0 0 11h4'/>",
	"restore": "<path d='M4.5 5v5h5'/><path d='M5 10a7.8 7.8 0 1 1-.7 4.5'/>",
	"rotate": "<path d='M19.5 5v5h-5'/><path d='M19 10a7.8 7.8 0 1 0 .7 4.5'/>",
	"row": "<rect x='3' y='9' width='4.5' height='6' rx='1'/><rect x='9.75' y='9' width='4.5' height='6' rx='1'/><rect x='16.5' y='9' width='4.5' height='6' rx='1'/>",
	"ruler": "<path d='m3.5 15.5 12-12 5 5-12 12z'/><path d='m7 12 2 2M10 9l2.5 2.5M13 6l2 2'/>",
	"save": "<path d='M4.5 4.5h12l3 3v12h-15z'/><path d='M8 4.5V9h7V4.5M7.5 19.5V14h9v5.5'/>",
	"search": "<circle cx='10.8' cy='10.8' r='6.3'/><path d='m15.5 15.5 5 5'/>",
	"settings": "<path d='M4 7h8M17 7h3M4 12h2M11 12h9M4 17h7M16 17h4'/><circle cx='14.5' cy='7' r='2.3'/><circle cx='8.5' cy='12' r='2.3'/><circle cx='13.5' cy='17' r='2.3'/>",
	"shop": "<path d='M4.5 11v9h15v-9M3.5 9.5 5.5 4h13l2 5.5c0 2-3 2.5-4.3.5-1.2 2-4.2 2-4.2 0 0 2-3 2-4.2 0-1.3 2-4.3 1.5-4.3-.5zM9.5 20v-5h5v5'/>",
	"sign": "<path d='M12 3v18M8.5 21h7M5 5.5h11.5l3 3-3 3H5z'/>",
	"smooth": "<path d='M3 9c3-4 6-4 9 0s6 4 9 0M3 16c3-2 6-2 9 0s6 2 9 0'/>",
	"sofa": "<path d='M6 11V7.5A2.5 2.5 0 0 1 8.5 5h7A2.5 2.5 0 0 1 18 7.5V11M3.5 12.5a2 2 0 0 1 4 0V15h9v-2.5a2 2 0 0 1 4 0V18.5h-17zM6 18.5V20M18 18.5V20'/>",
	"star": "<path d='m12 3.8 2.5 5.3 5.8.8-4.2 4 1 5.8-5.1-2.8-5.1 2.8 1-5.8-4.2-4 5.8-.8z'/>",
	"star_full": "<path fill='#fff' d='m12 3.8 2.5 5.3 5.8.8-4.2 4 1 5.8-5.1-2.8-5.1 2.8 1-5.8-4.2-4 5.8-.8z'/>",
	"swap": "<path d='M4 8.5h15M15.5 5 19 8.5 15.5 12M20 15.5H5M8.5 12 5 15.5 8.5 19'/>",
	"tiles": "<rect x='4' y='4' width='6.5' height='6.5' rx='1.3'/><rect x='13.5' y='4' width='6.5' height='6.5' rx='1.3'/><rect x='4' y='13.5' width='6.5' height='6.5' rx='1.3'/><rect x='13.5' y='13.5' width='6.5' height='6.5' rx='1.3'/>",
	"top": "<path d='m3 16.5 9-4 9 4-9 4z'/><path d='M12 2.5V9M9.2 6.5 12 9.3l2.8-2.8'/>",
	"trash": "<path d='M4.5 7h15M9 7V4.5h6V7M6.5 7l1 13h9l1-13M10 10.5v6M14 10.5v6'/>",
	"undo": "<path d='M8.5 4.5 4 9l4.5 4.5'/><path d='M4 9h10a5.5 5.5 0 0 1 0 11h-4'/>",
}

static var cache := {}

static func draw(svg: String, key: String) -> ImageTexture:
	if cache.has(key): return cache[key]
	var picture := Image.new()
	var texture: ImageTexture = null
	if picture.load_svg_from_string(svg) == OK: texture = ImageTexture.create_from_image(picture)
	else: push_error("Icon cannot be drawn: " + key)
	cache[key] = texture
	return texture

static func make(name: String, size := 18, color := Color.WHITE) -> ImageTexture:
	var ink := "#" + color.to_html(false)
	return draw("<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d' viewBox='0 0 24 24' fill='none' stroke='%s' stroke-width='%s' stroke-linecap='round' stroke-linejoin='round'>%s</svg>" % [
		size, size, ink, "1.7" if size >= 18 else "1.9", str(SHAPES[name]).replace("#fff", ink)], "%s/%d/%s" % [name, size, ink])

# Small rounded picture of a ground.
static func swatch(source: Image, size := 24) -> ImageTexture:
	var picture := source.duplicate() as Image
	if picture.is_compressed(): picture.decompress()
	picture.clear_mipmaps()
	picture.convert(Image.FORMAT_RGBA8)
	picture.resize(size, size, Image.INTERPOLATE_LANCZOS)
	var corner := 5.0
	for y in size:
		for x in size:
			var at := Vector2(x, y) + Vector2.ONE * 0.5
			var edge := at.distance_to(at.clamp(Vector2.ONE * corner, Vector2.ONE * (size - corner)))
			var color := picture.get_pixel(x, y).lightened(0.12)
			color.a = clampf(corner - edge + 0.5, 0.0, 1.0)
			picture.set_pixel(x, y, color)
	return ImageTexture.create_from_image(picture)

static func check_box(checked: bool, fill: Color, border: Color, ink: Color) -> ImageTexture:
	var mark := "<path d='m5.3 9.3 2.6 2.6 5-5.4' fill='none' stroke='#%s' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/>" % ink.to_html(false) if checked else ""
	return draw("<svg xmlns='http://www.w3.org/2000/svg' width='18' height='18'><rect x='1.5' y='1.5' width='15' height='15' rx='4' fill='#%s' stroke='#%s' stroke-width='1.4'/>%s</svg>" % [
		fill.to_html(false), border.to_html(false), mark], "check/%s/%s/%s" % [checked, fill.to_html(), border.to_html()])

static func toggle(on: bool, track: Color, knob: Color) -> ImageTexture:
	return draw("<svg xmlns='http://www.w3.org/2000/svg' width='34' height='20'><rect x='1' y='1' width='32' height='18' rx='9' fill='#%s'/><circle cx='%d' cy='10' r='6.5' fill='#%s'/></svg>" % [
		track.to_html(false), 23 if on else 10, knob.to_html(false)], "toggle/%s/%s/%s" % [on, track.to_html(), knob.to_html()])

static func knob(color: Color) -> ImageTexture:
	return draw("<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16'><circle cx='8' cy='8' r='6.5' fill='#%s'/></svg>" % color.to_html(false), "knob/" + color.to_html())

static func steps(color: Color) -> ImageTexture:
	return draw("<svg xmlns='http://www.w3.org/2000/svg' width='16' height='22' fill='none' stroke='#%s' stroke-width='1.6' stroke-linecap='round' stroke-linejoin='round'><path d='m4.5 8.5 3-3 3 3M4.5 13.5l3 3 3-3'/></svg>" % color.to_html(false), "steps/" + color.to_html())

static func logo(accent: Color, light: Color, size := 26) -> ImageTexture:
	return draw("<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d' viewBox='0 0 26 26'><path d='M13 1.5 24 7.7v10.6L13 24.5 2 18.3V7.7z' fill='#%s'/><path d='M6.8 17.8V9.2l6.2 5 6.2-5v8.6' fill='none' stroke='#%s' stroke-width='2.4' stroke-linecap='round' stroke-linejoin='round'/></svg>" % [
		size, size, accent.to_html(false), light.to_html(false)], "logo/%d" % size)

# Catalogue tile of a model whose preview has not been prepared yet.
static func tile(name: String, bg: Color, color: Color) -> ImageTexture:
	return draw("<svg xmlns='http://www.w3.org/2000/svg' width='112' height='72'><rect width='112' height='72' rx='4' fill='#%s'/><g transform='translate(42 22) scale(1.17)' fill='none' stroke='#%s' stroke-width='1.4' stroke-linecap='round' stroke-linejoin='round'>%s</g></svg>" % [
		bg.to_html(false), color.to_html(false), SHAPES[name]], "tile/" + name)
