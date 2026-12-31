class_name MapperTheme
extends RefCounted

# Colours, styles and named variations of the Mapper interface.
# A control picks a variation with theme_type_variation: Primary, Ghost, Tool, Segment, Chip…
const BASE := Color("#141318")
const PANEL := Color("#1c1b22")
const RAISED := Color("#292731")
const HOVER := Color("#36333f")
const FIELD := Color("#121116")
const LINE := Color("#33303c")
const TEXT := Color("#f1eff5")
const MUTED := Color("#aba7b7")
const FAINT := Color("#77737f")
const ACCENT := Color("#ff7f93")
const ACCENT_INK := Color("#2b0911")
const DANGER := Color("#ff9d87")
const GOOD := Color("#7fd6a4")
const WARN := Color("#eac271")
# Same colours as the outlines drawn in the 3D view.
const MODES := [Color("#eac271"), Color("#6edbff"), Color("#ffcd68")]
const AXES := [Color("#ee7676"), Color("#7db7ff"), Color("#70d7a2"), Color("#d3b6ff")]
const RADIUS := 6

static func box(bg: Color, horizontal := 10, vertical := 5, radius := RADIUS, border := Color.TRANSPARENT) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	s.content_margin_left = horizontal
	s.content_margin_right = horizontal
	s.content_margin_top = vertical
	s.content_margin_bottom = vertical
	if border.a > 0.0:
		s.border_color = border
		s.set_border_width_all(1)
	return s

static func font(weight := 400) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Segoe UI Variable Text", "Segoe UI", "Noto Sans", "sans-serif"])
	f.font_weight = weight
	return f

static func tint(color: Color, amount: float) -> Color:
	return PANEL.lerp(color, amount)

static func button_styles(t: Theme, type: String, normal: StyleBox, hover: StyleBox, pressed: StyleBox, disabled: StyleBox) -> void:
	t.set_stylebox("normal", type, normal)
	t.set_stylebox("hover", type, hover)
	t.set_stylebox("pressed", type, pressed)
	t.set_stylebox("hover_pressed", type, pressed)
	t.set_stylebox("disabled", type, disabled)

static func button_colors(t: Theme, type: String, normal: Color, active: Color) -> void:
	for kind in ["font", "icon"]:
		var plain: String = "font_color" if kind == "font" else "icon_normal_color"
		t.set_color(plain, type, normal)
		t.set_color(kind + "_hover_color", type, active if normal == ACCENT_INK else TEXT)
		t.set_color(kind + "_focus_color", type, normal)
		t.set_color(kind + "_pressed_color", type, active)
		t.set_color(kind + "_hover_pressed_color", type, active)
		t.set_color(kind + "_disabled_color", type, FAINT)

static func variation(t: Theme, type: String, base: String) -> void:
	t.add_type(type)
	t.set_type_variation(type, base)

static func build() -> Theme:
	var t := Theme.new()
	t.default_font = font()
	t.default_font_size = 14
	labels(t)
	buttons(t)
	fields(t)
	lists(t)
	windows(t)
	t.set_constant("separation", "HBoxContainer", 8)
	t.set_constant("separation", "VBoxContainer", 8)
	t.set_constant("h_separation", "GridContainer", 8)
	t.set_constant("v_separation", "GridContainer", 8)
	t.set_constant("h_separation", "HFlowContainer", 6)
	t.set_constant("v_separation", "HFlowContainer", 6)
	for type in ["HSplitContainer", "SplitContainer", "VSplitContainer"]:
		t.set_constant("separation", type, 4)
		t.set_constant("minimum_grab_thickness", type, 8)
		t.set_icon("grabber", type, ImageTexture.new())
	return t

static func labels(t: Theme) -> void:
	t.set_color("font_color", "Label", TEXT)
	for entry in [["Title", 15, 600, TEXT], ["Section", 13, 600, TEXT], ["Muted", 13, 400, MUTED], ["Small", 12, 400, MUTED], ["Headline", 26, 600, TEXT]]:
		variation(t, entry[0], "Label")
		t.set_font_size("font_size", entry[0], entry[1])
		t.set_font("font", entry[0], font(entry[2]))
		t.set_color("font_color", entry[0], entry[3])
	variation(t, "KeyCap", "Label")
	t.set_stylebox("normal", "KeyCap", box(HOVER, 6, 1, 4))
	t.set_font_size("font_size", "KeyCap", 12)
	t.set_font("font", "KeyCap", font(600))
	t.set_color("font_color", "KeyCap", TEXT)

static func buttons(t: Theme) -> void:
	var focus := box(Color.TRANSPARENT, 10, 5, RADIUS, ACCENT)
	focus.draw_center = false
	for type in ["Button", "OptionButton", "MenuButton"]:
		button_styles(t, type, box(RAISED), box(HOVER), box(tint(ACCENT, 0.22)), box(tint(RAISED, 0.55)))
		button_colors(t, type, TEXT, TEXT)
		t.set_stylebox("focus", type, focus)
		t.set_constant("h_separation", type, 7)
	t.set_icon("arrow", "OptionButton", MapperIcons.make("chevron_down", 16, MUTED))
	t.set_constant("arrow_margin", "OptionButton", 8)
	var clear := box(Color.TRANSPARENT)
	button_styles(t, "MenuButton", box(Color.TRANSPARENT, 9), box(RAISED, 9), box(RAISED, 9), box(Color.TRANSPARENT, 9))
	# The single main action of a screen.
	variation(t, "Primary", "Button")
	button_styles(t, "Primary", box(ACCENT, 14), box(ACCENT.lightened(0.18), 14), box(ACCENT.darkened(0.12), 14), box(RAISED, 14))
	button_colors(t, "Primary", ACCENT_INK, ACCENT_INK)
	t.set_font("font", "Primary", font(600))
	# Quiet actions beside content.
	variation(t, "Ghost", "Button")
	button_styles(t, "Ghost", box(Color.TRANSPARENT, 7), box(RAISED, 7), box(tint(ACCENT, 0.22), 7), box(Color.TRANSPARENT, 7))
	button_colors(t, "Ghost", MUTED, ACCENT)
	# Tools floating over the 3D view.
	variation(t, "Tool", "Button")
	button_styles(t, "Tool", box(Color.TRANSPARENT, 8, 6), box(HOVER, 8, 6), box(tint(ACCENT, 0.26), 8, 6), box(Color.TRANSPARENT, 8, 6))
	button_colors(t, "Tool", TEXT, ACCENT.lightened(0.25))
	# Choices of which exactly one is active.
	variation(t, "Segment", "Button")
	button_styles(t, "Segment", box(Color.TRANSPARENT, 12), box(RAISED, 12), box(HOVER, 12), clear)
	button_colors(t, "Segment", MUTED, TEXT)
	variation(t, "Chip", "Button")
	button_styles(t, "Chip", box(Color.TRANSPARENT, 9, 3, 13, LINE), box(RAISED, 9, 3, 13, LINE), box(tint(ACCENT, 0.24), 9, 3, 13, tint(ACCENT, 0.55)), clear)
	button_colors(t, "Chip", MUTED, TEXT)
	t.set_font_size("font_size", "Chip", 12)
	variation(t, "Space", "Button")
	button_styles(t, "Space", box(Color.TRANSPARENT, 14), box(HOVER, 14), box(ACCENT, 14), clear)
	button_colors(t, "Space", TEXT, ACCENT_INK)
	t.set_font("font", "Space", font(600))
	variation(t, "Dock", "Button")
	button_styles(t, "Dock", box(Color.TRANSPARENT, 4, 6, 9), box(HOVER, 4, 6, 9), box(tint(ACCENT, 0.24), 4, 6, 9), clear)
	button_colors(t, "Dock", TEXT, ACCENT.lightened(0.3))
	t.set_font_size("font_size", "Dock", 11)
	t.set_constant("h_separation", "Dock", 3)
	variation(t, "Pill", "Button")
	button_styles(t, "Pill", box(Color(PANEL, 0.94), 12, 5, 9, LINE), box(HOVER, 12, 5, 9, LINE), box(HOVER, 12, 5, 9, LINE), clear)
	variation(t, "Link", "Button")
	button_styles(t, "Link", box(Color.TRANSPARENT, 0, 0), box(Color.TRANSPARENT, 0, 0), box(Color.TRANSPARENT, 0, 0), clear)
	t.set_font_size("font_size", "Link", 12)
	variation(t, "ProjectCard", "Button")
	button_styles(t, "ProjectCard", box(PANEL, 8, 8, 10), box(RAISED, 8, 8, 10, FAINT), box(HOVER, 8, 8, 10, FAINT), clear)
	variation(t, "Danger", "Ghost")
	button_styles(t, "Danger", box(Color.TRANSPARENT, 7), box(tint(DANGER, 0.2), 7), box(tint(DANGER, 0.3), 7), box(Color.TRANSPARENT, 7))
	button_colors(t, "Danger", MUTED, DANGER)
	t.set_color("icon_hover_color", "Danger", DANGER)
	t.set_color("font_hover_color", "Danger", DANGER)
	for type in ["CheckBox", "CheckButton"]:
		var bare := box(Color.TRANSPARENT, 2, 4)
		button_styles(t, type, bare, bare, bare, bare)
		button_colors(t, type, TEXT, TEXT)
		t.set_stylebox("focus", type, focus)
		t.set_constant("h_separation", type, 8)
		for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color", "icon_disabled_color"]:
			t.set_color(key, type, Color.WHITE)
	t.set_icon("checked", "CheckBox", MapperIcons.check_box(true, ACCENT, ACCENT, ACCENT_INK))
	t.set_icon("unchecked", "CheckBox", MapperIcons.check_box(false, FIELD, FAINT, ACCENT_INK))
	t.set_icon("checked_disabled", "CheckBox", MapperIcons.check_box(true, HOVER, HOVER, FAINT))
	t.set_icon("unchecked_disabled", "CheckBox", MapperIcons.check_box(false, PANEL, HOVER, FAINT))
	t.set_icon("checked", "CheckButton", MapperIcons.toggle(true, ACCENT, ACCENT_INK))
	t.set_icon("unchecked", "CheckButton", MapperIcons.toggle(false, HOVER, MUTED))
	t.set_icon("checked_disabled", "CheckButton", MapperIcons.toggle(true, HOVER, FAINT))
	t.set_icon("unchecked_disabled", "CheckButton", MapperIcons.toggle(false, RAISED, FAINT))

static func fields(t: Theme) -> void:
	for type in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", type, box(FIELD, 10, 5, RADIUS, LINE))
		t.set_stylebox("read_only", type, box(PANEL, 10, 5, RADIUS, LINE))
		var focus := box(FIELD, 10, 5, RADIUS, ACCENT)
		focus.draw_center = false
		t.set_stylebox("focus", type, focus)
		t.set_color("font_color", type, TEXT)
		t.set_color("font_placeholder_color", type, FAINT.lightened(0.15))
		t.set_color("font_readonly_color", type, MUTED)
		t.set_color("font_uneditable_color", type, FAINT)
		t.set_color("selection_color", type, tint(ACCENT, 0.45))
		t.set_color("caret_color", type, ACCENT)
	t.set_icon("clear", "LineEdit", MapperIcons.make("close", 16, MUTED))
	t.set_icon("updown", "SpinBox", MapperIcons.steps(MUTED))
	# A number and its unit share one frame, drawn by the panel around the SpinBox.
	variation(t, "Field", "PanelContainer")
	t.set_stylebox("panel", "Field", box(FIELD, 0, 0, RADIUS, LINE))
	variation(t, "FieldFocus", "PanelContainer")
	t.set_stylebox("panel", "FieldFocus", box(FIELD, 0, 0, RADIUS, ACCENT))
	variation(t, "BareField", "LineEdit")
	t.set_stylebox("normal", "BareField", box(Color.TRANSPARENT, 8, 4))
	t.set_stylebox("read_only", "BareField", box(Color.TRANSPARENT, 8, 4))
	t.set_stylebox("focus", "BareField", StyleBoxEmpty.new())
	var track := box(FIELD, 2, 2, 3, LINE)
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", box(ACCENT.darkened(0.25), 2, 2, 3))
	t.set_stylebox("grabber_area_highlight", "HSlider", box(ACCENT, 2, 2, 3))
	t.set_icon("grabber", "HSlider", MapperIcons.knob(TEXT))
	t.set_icon("grabber_highlight", "HSlider", MapperIcons.knob(Color.WHITE))
	t.set_icon("grabber_disabled", "HSlider", MapperIcons.knob(FAINT))
	t.set_stylebox("background", "ProgressBar", box(FIELD, 0, 0, 3))
	t.set_stylebox("fill", "ProgressBar", box(ACCENT, 0, 0, 3))
	t.set_font_size("font_size", "ProgressBar", 12)

static func lists(t: Theme) -> void:
	var selected := box(tint(ACCENT, 0.24), 6, 3)
	var hovered := box(RAISED, 6, 3)
	for type in ["ItemList", "Tree"]:
		t.set_stylebox("panel", type, box(FIELD, 4, 4))
		t.set_stylebox("focus", type, StyleBoxEmpty.new())
		t.set_stylebox("selected", type, selected)
		t.set_stylebox("selected_focus", type, selected)
		t.set_stylebox("hovered", type, hovered)
		t.set_color("font_color", type, TEXT)
		t.set_color("font_selected_color", type, Color.WHITE)
		t.set_color("font_hovered_color", type, Color.WHITE)
		t.set_color("guide_color", type, Color.TRANSPARENT)
	for key in ["cursor", "cursor_unfocused"]:
		t.set_stylebox(key, "ItemList", StyleBoxEmpty.new())
		t.set_stylebox(key, "Tree", StyleBoxEmpty.new())
	t.set_constant("v_separation", "ItemList", 10)
	t.set_constant("h_separation", "ItemList", 6)
	t.set_constant("icon_margin", "ItemList", 8)
	t.set_constant("v_separation", "Tree", 5)
	t.set_constant("h_separation", "Tree", 7)
	t.set_constant("item_margin", "Tree", 14)
	t.set_constant("draw_guides", "Tree", 0)
	t.set_constant("button_margin", "Tree", 2)
	t.set_icon("arrow", "Tree", MapperIcons.make("chevron_down", 16, MUTED))
	t.set_icon("arrow_collapsed", "Tree", MapperIcons.make("chevron_right", 16, MUTED))
	for type in ["VScrollBar", "HScrollBar"]:
		var upright: bool = type == "VScrollBar"
		t.set_stylebox("scroll", type, box(Color.TRANSPARENT, 4 if upright else 0, 0 if upright else 4))
		for entry in [["grabber", HOVER], ["grabber_highlight", FAINT], ["grabber_pressed", MUTED]]:
			t.set_stylebox(entry[0], type, box(entry[1], 4 if upright else 0, 0 if upright else 4, 4))

static func windows(t: Theme) -> void:
	t.set_stylebox("panel", "PanelContainer", box(PANEL, 0, 0, 0))
	variation(t, "Header", "PanelContainer")
	var header := box(BASE, 12, 7, 0)
	t.set_stylebox("panel", "Header", header)
	variation(t, "Status", "PanelContainer")
	t.set_stylebox("panel", "Status", box(BASE, 12, 4, 0))
	variation(t, "Floating", "PanelContainer")
	var floating := box(Color(PANEL, 0.94), 5, 5, 9, LINE)
	floating.shadow_color = Color(0, 0, 0, 0.28)
	floating.shadow_size = 6
	t.set_stylebox("panel", "Floating", floating)
	variation(t, "Hint", "PanelContainer")
	t.set_stylebox("panel", "Hint", box(Color(BASE, 0.82), 11, 6, 8))
	variation(t, "DockPanel", "PanelContainer")
	var dock := floating.duplicate()
	dock.set_corner_radius_all(14)
	t.set_stylebox("panel", "DockPanel", dock)
	variation(t, "Screen", "PanelContainer")
	t.set_stylebox("panel", "Screen", box(BASE, 0, 0, 0))
	variation(t, "Sheet", "PanelContainer")
	var sheet := box(PANEL, 24, 22, 14, LINE)
	sheet.shadow_color = Color(0, 0, 0, 0.4)
	sheet.shadow_size = 20
	t.set_stylebox("panel", "Sheet", sheet)
	variation(t, "Choice", "PanelContainer")
	t.set_stylebox("panel", "Choice", box(BASE, 18, 16, 10))
	variation(t, "Card", "PanelContainer")
	t.set_stylebox("panel", "Card", box(RAISED, 12, 11, 8))
	variation(t, "Track", "PanelContainer")
	t.set_stylebox("panel", "Track", box(FIELD, 3, 3, 8))
	var line := StyleBoxLine.new()
	line.color = LINE
	t.set_stylebox("separator", "HSeparator", line)
	t.set_constant("separation", "HSeparator", 9)
	var upright := StyleBoxLine.new()
	upright.color = LINE
	upright.vertical = true
	t.set_stylebox("separator", "VSeparator", upright)
	t.set_constant("separation", "VSeparator", 9)
	var popup := box(RAISED, 6, 6, 8, HOVER)
	popup.shadow_color = Color(0, 0, 0, 0.35)
	popup.shadow_size = 8
	t.set_stylebox("panel", "PopupMenu", popup)
	t.set_stylebox("panel", "PopupPanel", box(RAISED, 14, 14, 8, HOVER))
	t.set_stylebox("hover", "PopupMenu", box(tint(ACCENT, 0.3), 6, 3, 5))
	t.set_stylebox("separator", "PopupMenu", line)
	t.set_constant("v_separation", "PopupMenu", 9)
	t.set_constant("h_separation", "PopupMenu", 8)
	t.set_constant("item_start_padding", "PopupMenu", 8)
	t.set_constant("item_end_padding", "PopupMenu", 10)
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	t.set_color("font_accelerator_color", "PopupMenu", MUTED)
	t.set_color("font_disabled_color", "PopupMenu", FAINT)
	t.set_icon("radio_checked", "PopupMenu", MapperIcons.make("check", 16, ACCENT))
	t.set_icon("radio_unchecked", "PopupMenu", MapperIcons.make("check", 16, RAISED))
	t.set_stylebox("panel", "TooltipPanel", box(HOVER, 10, 6))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", 13)
	t.set_stylebox("panel", "AcceptDialog", box(PANEL, 16, 12, 0))
	t.set_constant("buttons_separation", "AcceptDialog", 8)
	for state in ["embedded_border", "embedded_unfocused_border"]:
		var frame := box(PANEL, 0, 0, 10, LINE)
		frame.expand_margin_left = 6
		frame.expand_margin_right = 6
		frame.expand_margin_bottom = 8
		frame.expand_margin_top = 42
		frame.shadow_color = Color(0, 0, 0, 0.45)
		frame.shadow_size = 18
		t.set_stylebox(state, "Window", frame)
	t.set_constant("title_height", "Window", 42)
	for type in ["Window", "AcceptDialog", "ConfirmationDialog", "FileDialog"]:
		t.set_font("title_font", type, font(600))
		t.set_font_size("title_font_size", type, 16)
	t.set_color("title_color", "Window", TEXT)
	t.set_icon("close", "Window", MapperIcons.make("close", 18, MUTED))
	t.set_icon("close_pressed", "Window", MapperIcons.make("close", 18, TEXT))
	t.set_constant("close_h_offset", "Window", 28)
	t.set_constant("close_v_offset", "Window", 31)
