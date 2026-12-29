class_name MapperPlot
extends RefCounted

# A plot to clear: an upright box in game coordinates (metres, Z up). Its local x axis is
# (cos heading, sin heading). What is at or under zmin is the ground and stays.
const MAX_PLOTS := 64
const MAX_KEPT := 4096
const MIN_HALF := 0.05
const MAX_HALF := 250.0
const MAX_COORDINATE := 20000.0
const KEEP_TOLERANCE := 0.02
const GROUND_MARGIN := 0.001
# An object standing on a slope may start this far under the ground of the plot.
const SUNK := 1.0
const EDIT = preload("res://scripts/world_edit.gd")

static func make(id: String, name: String, center: Array, half: Array, zmin: float, zmax: float, heading: float) -> Dictionary:
	return {"id": id, "name": name, "center": center.duplicate(), "half": half.duplicate(), "zmin": zmin, "zmax": zmax,
		"heading": fposmod(heading, 360.0), "enabled": true, "keep": []}

static func valid_id(id: Variant) -> bool:
	return id is String and MapperRuntimeExport.safe_token(id, 64)

static func valid_kept(item: Variant) -> bool:
	if not item is Dictionary or not item.get("model") is String or not item.get("name") is String: return false
	return valid_model(item.model) and str(item.name).length() <= 128 and EDIT.numbers(item.get("pos"), 3, MAX_COORDINATE)

# Eight hexadecimal digits and nothing else: Godot's own test also accepts a sign.
static func valid_model(model: String) -> bool:
	if model.length() != 8: return false
	for i in model.length():
		if not model[i] in "0123456789abcdefABCDEF": return false
	return true

static func valid(plot: Variant) -> bool:
	if not plot is Dictionary or not valid_id(plot.get("id")): return false
	if not plot.get("name") is String or str(plot.name).strip_edges().is_empty() or str(plot.name).length() > 80: return false
	if not plot.get("enabled") is bool: return false
	if not EDIT.numbers(plot.get("center"), 2, MAX_COORDINATE) or not EDIT.numbers(plot.get("half"), 2, MAX_HALF): return false
	if minf(float(plot.half[0]), float(plot.half[1])) < MIN_HALF: return false
	for key in ["zmin", "zmax", "heading"]:
		if not EDIT.numeric(plot.get(key)) or absf(float(plot[key])) > MAX_COORDINATE: return false
	if float(plot.zmax) - float(plot.zmin) < MIN_HALF * 2.0: return false
	if not plot.get("keep") is Array or plot.keep.size() > MAX_KEPT: return false
	return plot.keep.all(valid_kept)

static func valid_list(plots: Variant) -> bool:
	if not plots is Array or plots.size() > MAX_PLOTS: return false
	var ids := {}
	var kept := 0
	for plot in plots:
		if not valid(plot) or ids.has(plot.id): return false
		ids[plot.id] = true
		kept += plot.keep.size()
	return kept <= MAX_KEPT

# The editor's axes: Godot (x, y, z) is (x, -z, y) in the game, and a game heading is a
# rotation about Godot's positive Y axis.
static func frame(plot: Dictionary) -> Transform3D:
	var middle := (float(plot.zmin) + float(plot.zmax)) * 0.5
	return Transform3D(Basis(Vector3.UP, deg_to_rad(float(plot.heading))), Vector3(float(plot.center[0]), middle, -float(plot.center[1])))

static func half_size(plot: Dictionary) -> Vector3:
	return Vector3(float(plot.half[0]), (float(plot.zmax) - float(plot.zmin)) * 0.5, float(plot.half[1]))

static func contains(plot: Dictionary, point: Vector3) -> bool:
	return inside(frame(plot).affine_inverse() * point, half_size(plot))

static func inside(local: Vector3, half: Vector3) -> bool:
	return absf(local.x) <= half.x and absf(local.z) <= half.z and local.y > GROUND_MARGIN - half.y and local.y <= half.y

static func keeps(plot: Dictionary, model: String, point: Vector3) -> bool:
	for item in plot.keep:
		if item.model == model and same_place(item.pos, point): return true
	return false

static func same_place(game: Array, point: Vector3) -> bool:
	return Vector3(float(game[0]), float(game[2]), -float(game[1])).distance_to(point) <= KEEP_TOLERANCE

# The share of an object's box, from 0 to 1, that lies in the plot.
static func coverage(plot: Dictionary, bounds: AABB, pose: Transform3D) -> float:
	var half := half_size(plot)
	var to_plot := frame(plot).affine_inverse() * pose
	var size := to_plot.basis.get_scale().abs()
	var reach := bounds.size.length() * maxf(size.x, maxf(size.y, size.z)) + half.length()
	if (to_plot * bounds.get_center()).length() > reach: return 0.0
	var count := 0
	for x in 5:
		for y in 3:
			for z in 5:
				var share := Vector3((x + 0.5) / 5.0, (y + 0.5) / 3.0, (z + 0.5) / 5.0)
				if inside(to_plot * (bounds.position + bounds.size * share), half): count += 1
	return count / 75.0

# True when the foot of an object is in the plot, however far its crown reaches: a tree goes with its trunk.
static func stands(plot: Dictionary, bounds: AABB, pose: Transform3D) -> bool:
	var middle := bounds.get_center()
	# An origin at the end of a long model says nothing of where its body stands.
	var central := absf(middle.x) <= bounds.size.x * 0.25 and absf(middle.z) <= bounds.size.z * 0.25
	var foot := pose.origin
	if not central:
		foot = pose * middle
		foot.y = (pose * bounds).position.y
	var half := half_size(plot)
	var local := frame(plot).affine_inverse() * foot
	return absf(local.x) <= half.x and absf(local.z) <= half.z and local.y >= -half.y - SUNK and local.y <= half.y

# True when the detailed view must hide this original: most of it, or its foot if it is not a piece
# of a building, is in a plot and nobody keeps it.
static func hides(plots: Array, model: String, bounds: AABB, pose: Transform3D, by_foot := false) -> bool:
	var covered := false
	for plot in plots:
		if keeps(plot, model, pose.origin): return false
		covered = covered or coverage(plot, bounds, pose) > 0.5 or (by_foot and stands(plot, bounds, pose))
	return covered

static func world_box(plot: Dictionary) -> AABB:
	var half := half_size(plot)
	return frame(plot) * AABB(-half, half * 2.0)
