class_name MapperGizmo
extends Control

var camera: Camera3D
var point := Vector3.ZERO
var active := false
var mode := "move"
var endpoints: Array[Vector2] = []
var drag_scales: Array[float] = []
var centre := Vector2.ZERO
var drag_axis := -1
var drag_mouse := Vector2.ZERO
var drag_point := Vector3.ZERO
var drag_centre := Vector2.ZERO
var drag_screen := Vector2.ZERO
var drag_scale := 0.0
var drag_fine := false
var drawn_state: Array = []
const AXES = [Vector3.RIGHT, Vector3.FORWARD, Vector3.UP]
const COLOURS = [Color("#ee7676"), Color("#7db7ff"), Color("#70d7a2")]
const FALLBACK = [Vector2.RIGHT, Vector2(-1, 1), Vector2.UP]
const HANDLE_PIXELS := 72.0
const RING_PIXELS := 64.0
const SQUARE_SIZE := Vector2(12, 12)
const FINE_SENSITIVITY := 0.25

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _process(_dt: float) -> void:
	var state := [active, point, mode, drag_axis, drag_fine]
	if active and camera != null:
		state.append_array([camera.global_transform, camera.fov, camera.size, camera.projection, size])
	if state != drawn_state:
		drawn_state = state
		queue_redraw()

func update_handles() -> bool:
	endpoints.clear()
	drag_scales.clear()
	if not active or camera == null or camera.is_position_behind(point): return false
	var view_size := camera.get_viewport().get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0: return false
	var to_overlay := size / view_size
	var screen := camera.unproject_position(point)
	centre = screen * to_overlay
	if mode == "rotate": return true
	var depth := (point - camera.global_position).dot(-camera.global_basis.z)
	var length_m := camera.project_position(screen + Vector2(HANDLE_PIXELS / to_overlay.x, 0), depth).distance_to(point)
	var used: Array[Vector2] = []
	for axis in 3:
		var tip: Vector3 = point + AXES[axis] * length_m
		var projected := Vector2.ZERO if camera.is_position_behind(tip) else camera.unproject_position(tip) * to_overlay - centre
		# An axis pointing at the camera still gets a usable handle.
		var direction: Vector2 = projected.normalized() if projected.length() >= 12.0 else FALLBACK[axis].normalized()
		var separated := direction
		for step in range(13):
			var candidate := direction.rotated(step * TAU / 12.0)
			if used.all(func(other): return candidate.dot(other) < 0.9):
				separated = candidate
				break
		used.append(separated)
		endpoints.append(centre + separated * clampf(projected.length(), 45.0, HANDLE_PIXELS))
		drag_scales.append(length_m / maxf(projected.length(), 45.0))
	return true

func _draw() -> void:
	if not update_handles(): return
	if mode == "rotate":
		draw_arc(centre, RING_PIXELS, 0, TAU, 96, COLOURS[2], 3, true)
		draw_string(ThemeDB.fallback_font, centre + Vector2(70, 0), MapperI18n.text("Cap"), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, COLOURS[2])
		return
	for i in 3:
		var end := endpoints[i]
		draw_line(centre, end, COLOURS[i], 3, true)
		var direction := (end - centre).normalized()
		var base := end - direction * 11.0
		var wing := direction.orthogonal() * 5.0
		draw_colored_polygon(PackedVector2Array([end, base + wing, base - wing]), COLOURS[i])
		draw_string(ThemeDB.fallback_font, end + Vector2(9, -6), ["X", "Y", "Z"][i], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COLOURS[i])
	for i in endpoints.size():
		var square := square_rect(i)
		var color: Color = COLOURS[i].lightened(0.25) if drag_fine and drag_axis == i else COLOURS[i]
		draw_rect(square.grow(1.5), Color("#25272b"))
		draw_rect(square, color)

func square_rect(axis: int) -> Rect2:
	var position := centre.lerp(endpoints[axis], 0.6)
	return Rect2(position - SQUARE_SIZE * 0.5, SQUARE_SIZE)

func square_axis(mouse: Vector2) -> int:
	var selected := -1
	var distance := INF
	for axis in endpoints.size():
		var square := square_rect(axis)
		if not square.grow(3.0).has_point(mouse): continue
		var separation := square.get_center().distance_squared_to(mouse)
		if separation < distance:
			selected = axis
			distance = separation
	return selected

func hit_test(mouse: Vector2) -> int:
	if not update_handles(): return -1
	if mode == "rotate": return 3 if absf(mouse.distance_to(centre) - RING_PIXELS) < 12 else -1
	if mouse.distance_to(centre) <= 14.0: return -1
	var square := square_axis(mouse)
	if square >= 0: return square
	var selected := -1
	var distance := 11.0
	for i in endpoints.size():
		var closest := Geometry2D.get_closest_point_to_segment(mouse, centre, endpoints[i])
		var separation := mouse.distance_to(closest)
		if separation < distance:
			selected = i
			distance = separation
	return selected

func begin(axis: int, mouse: Vector2) -> void:
	drag_axis = axis
	drag_mouse = mouse
	drag_point = point
	drag_centre = centre
	drag_fine = axis < 3 and square_axis(mouse) == axis
	if axis < 3:
		drag_screen = (endpoints[axis] - centre).normalized()
		drag_scale = drag_scales[axis] * (FINE_SENSITIVITY if drag_fine else 1.0)

func delta(mouse: Vector2, snap: float) -> Vector3:
	var amount := (mouse - drag_mouse).dot(drag_screen) * drag_scale
	if snap > 0 and not drag_fine: amount = snappedf(amount, snap)
	return AXES[drag_axis] * amount

func angle(mouse: Vector2, snap: float) -> float:
	var a = rad_to_deg((mouse - drag_centre).angle() - (drag_mouse - drag_centre).angle())
	return snappedf(a, snap) if snap > 0 else a
