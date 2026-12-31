class_name MapperPalette
extends RefCounted

# One field for every action and every model.
const MODELS := 40
var app
var root: ColorRect
var field: LineEdit
var list: Tree
var choices := []

func _init(editor, parent: Control) -> void:
	app = editor
	root = ColorRect.new()
	root.color = Color(MapperTheme.BASE, 0.55)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.gui_input.connect(func(ev): if ev is InputEventMouseButton and ev.pressed: close())
	parent.add_child(root)
	root.hide()
	var sheet: PanelContainer = app.shell.frame(root, "Sheet")
	app.shell.fix(sheet, Control.PRESET_CENTER_TOP, 0, 96)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(620, 440)
	sheet.add_child(column)
	field = app.shell.search_field(column, MapperI18n.text("Une action, un objet, une voiture…"))
	field.custom_minimum_size.y = 42
	field.text_changed.connect(func(_s): refresh())
	list = Tree.new()
	list.hide_root = true
	list.columns = 2
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.select_mode = Tree.SELECT_ROW
	list.focus_mode = Control.FOCUS_NONE
	list.set_column_expand(1, false)
	list.set_column_custom_minimum_width(1, 170)
	list.item_mouse_selected.connect(func(_at, button): if button == MOUSE_BUTTON_LEFT: run.call_deferred())
	column.add_child(list)

func visible() -> bool:
	return root.visible

func open() -> void:
	app.cam.stop()
	app.modal_open = true
	root.show()
	field.text = ""
	refresh()
	field.grab_focus()

func close() -> void:
	root.hide()
	app.modal_open = app.shell.export_screen.visible()
	app.canvas.grab_focus()

static func plain(value: String) -> String:
	var result := value.to_lower()
	for pair in ["ée", "èe", "êe", "àa", "âa", "ôo", "îi", "çc", "ùu", "’'"]: result = result.replace(pair[0], pair[1])
	return result

func refresh() -> void:
	list.clear()
	choices.clear()
	var top := list.create_item()
	var words := plain(field.text).split(" ", false)
	for command in app.shell.commands():
		var caption := MapperI18n.text(command[0])
		var name := plain(caption)
		if not Array(words).all(func(word): return name.contains(word)): continue
		add(top, caption, command[2], command[1], command[3])
	if field.text.strip_edges().length() > 1:
		for model in app.cat.search(field.text, -1, 0, {}).slice(0, MODELS):
			var name: String = model.name
			add(top, model.label, MapperI18n.group(model.group), {"vehicle": "car", "ped": "person"}.get(model.type, "cube"), func():
				app.shell.go("build")
				app.select_catalogue_model(name)
				app.start_place())
	if top.get_child_count() > 0: top.get_child(0).select(0)
	else:
		var line := list.create_item(top)
		line.set_text(0, MapperI18n.text("Rien ne correspond. Essaie un mot plus court."))
		line.set_custom_color(0, MapperTheme.MUTED)
		line.set_selectable(0, false)
		line.set_selectable(1, false)

func add(top: TreeItem, caption: String, note: String, icon: String, action: Callable) -> void:
	var line := list.create_item(top)
	line.set_text(0, caption)
	line.set_icon(0, MapperIcons.make(icon, 18, MapperTheme.MUTED))
	line.set_text(1, note)
	line.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)
	line.set_custom_color(1, MapperTheme.FAINT.lightened(0.15))
	line.set_metadata(0, choices.size())
	choices.append(action)

func run() -> void:
	var line := list.get_selected()
	if line == null or not root.visible or line.get_metadata(0) == null: return
	var action: Callable = choices[line.get_metadata(0)]
	close()
	action.call()

func key(ev: InputEventKey) -> bool:
	match ev.keycode:
		KEY_ESCAPE: close()
		KEY_ENTER, KEY_KP_ENTER: run()
		KEY_DOWN, KEY_UP:
			var line := list.get_selected()
			if line == null: return true
			var next := line.get_next() if ev.keycode == KEY_DOWN else line.get_prev()
			if next != null:
				next.select(0)
				list.scroll_to_item(next)
		_: return false
	return true
