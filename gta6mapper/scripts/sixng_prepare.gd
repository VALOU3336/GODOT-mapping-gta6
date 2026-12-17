extends RefCounted

const Data = preload("res://scripts/sixng_data.gd")
const Doc = preload("res://scripts/document.gd")
const STANDARD := ["placements", "paths", "lights", "interiors"]
const ENGINE := "sixng-0.49.0"
const LEASE_EXPIRY_SECONDS := 90
const STEPS := {
	"placements": ["Placement des objets", "placements/levels/index.jsonl", "levels"],
	"paths": ["Réseau routier", "paths/levels/graph.json", "levels"],
	"lights": ["Éclairage du quartier", "lights/levels/world.jsonl", "levels"],
	"interiors": ["Intérieurs", "placements/levels/interiors.jsonl", "levels"],
	"collision": ["Maillages de collision", "collision/levels/index.jsonl", "levels"],
	"navmesh": ["Surfaces routières", "navmesh/navmeshes/index.jsonl", "navmeshes"],
}

var plan: Dictionary = {}
var queue: Array = []
var running := false
var child: Dictionary = {}
var executable := ""
var lease := ""
var pulse := 0
var completed := 0
var started := 0
var diagnostic := ""

static func make_plan(game: String, area: Rect2, collision: bool, navmesh: bool, cache: String) -> Dictionary:
	var root := cache_root(game, cache)
	if root.is_empty():
		return {"error": MapperI18n.text("Choisis le dossier GTA VI qui contient levels.rpf.")}
	if navmesh and not FileAccess.file_exists(game.path_join("navmeshes.rpf")):
		return {"error": MapperI18n.text("Les surfaces routières nécessitent navmeshes.rpf dans le dossier du jeu.")}

	var bbox := Data.bbox_arg(area)
	var zone := root.path_join("zones").path_join(bbox.trim_prefix("--bbox=").replace(",", "_"))
	var shared := root.path_join("commun")
	var types := PackedStringArray(STANDARD)
	if collision:
		types.append("collision")
	if navmesh:
		types.append("navmesh")
	var jobs := [index_step(root, "levels", MapperI18n.text("Index principal du jeu"))]
	if navmesh:
		jobs.append(index_step(root, "navmeshes", MapperI18n.text("Index de la navigation")))
	for kind in types:
		var step: Array = STEPS[kind]
		var global_layer: bool = kind in ["paths", "interiors"]
		var output: String = shared if global_layer else zone
		var args := PackedStringArray([kind, step[2], "--out", output])
		if not global_layer:
			args.append(bbox)
		if kind == "navmesh":
			args.append("--roads-only")
		jobs.append({"label": MapperI18n.text(step[0]), "args": args, "file": output.path_join(step[1]),
			"marker": output.path_join("." + kind + ".pret")})
	return {"game": game, "root": root, "zone": zone, "shared": shared, "types": types, "area": area, "jobs": jobs}

static func cache_root(game: String, cache: String) -> String:
	var install := game.simplify_path().replace("\\", "/").trim_suffix("/")
	var archive := FileAccess.open(install.path_join("levels.rpf"), FileAccess.READ)
	if archive == null:
		return ""
	var nav_path := install.path_join("navmeshes.rpf")
	var nav := FileAccess.open(nav_path, FileAccess.READ)
	var nav_size := nav.get_length() if nav != null else 0
	var stamp := "%s|%d|%d|%d|%d" % [install.to_lower(), archive.get_length(),
		FileAccess.get_modified_time(install.path_join("levels.rpf")), nav_size, FileAccess.get_modified_time(nav_path)]
	return cache.path_join("sixng").path_join(ENGINE + "-" + stamp.sha256_text().left(16))

static func index_step(root: String, archive: String, label: String) -> Dictionary:
	return {"label": label, "args": PackedStringArray(["index", archive]),
		"file": root.path_join("index").path_join(archive + ".json"), "marker": ""}

static func ready_step(step: Dictionary) -> bool:
	if not FileAccess.file_exists(step.file):
		return false
	if not step.marker.is_empty():
		return FileAccess.file_exists(step.marker)
	var file := FileAccess.open(step.file, FileAccess.READ)
	return file != null and file.get_length() > 16

static func pending_steps(config: Dictionary) -> Array:
	return config.jobs.filter(func(step): return not ready_step(step))

func begin(config: Dictionary, tool: String) -> Dictionary:
	plan = config
	var required := pending_steps(plan)
	if required.is_empty():
		return {"done": true}
	executable = tool
	if not FileAccess.file_exists(executable):
		return {"error": MapperI18n.text("Le fichier SixNG est absent du dossier tools/sixng du mappeur.")}
	if not acquire_lease(plan.root):
		return {"error": MapperI18n.text("Ce cache de préparation est déjà utilisé ou inaccessible. Réessaie dans un instant.")}
	queue = pending_steps(plan)
	if queue.is_empty():
		release_lease()
		return {"done": true}
	started = Time.get_ticks_msec()
	completed = 0
	running = true
	diagnostic = ""
	return launch_step()

func launch_step() -> Dictionary:
	var step: Dictionary = queue[completed]
	var args := PackedStringArray(["--game", plan.game, "--work", plan.root, "--quiet"])
	args.append_array(step.args)
	child = OS.execute_with_pipe(executable, args)
	if child.is_empty():
		return fail(MapperI18n.text("Impossible de démarrer SixNG."))
	return progress()

func poll() -> Dictionary:
	if not running:
		return {}
	var now := int(Time.get_unix_time_from_system())
	if now > pulse:
		update_lease(now)
	var pid: int = child.pid
	if OS.is_process_running(pid):
		return progress()
	var code := OS.get_process_exit_code(pid)
	var out: FileAccess = child.stdio
	var err: FileAccess = child.stderr
	var output := out.get_buffer(16384).get_string_from_utf8().strip_edges()
	var errors := err.get_buffer(16384).get_string_from_utf8().strip_edges()
	child.clear()
	var step: Dictionary = queue[completed]
	var result = JSON.parse_string(output) if not output.is_empty() else null
	if code != 0 or not result is Dictionary or not result.get("ok", false):
		var message: String = str(result.get("error", "")) if result is Dictionary else ""
		diagnostic = message if not message.is_empty() else (errors if not errors.is_empty() else output)
		return fail(MapperI18n.text("La préparation a échoué à l’étape « %s ».") % step.label)
	if not FileAccess.file_exists(step.file):
		return fail(MapperI18n.text("SixNG n’a pas produit le fichier attendu pour « %s ».") % step.label)
	if not step.marker.is_empty() and Doc.write_atomic(step.marker, "ok") != OK:
		return fail(MapperI18n.text("Impossible d’enregistrer la préparation dans le cache du mappeur."))
	completed += 1
	if completed < queue.size():
		return launch_step()
	running = false
	release_lease()
	return {"done": true}

func progress() -> Dictionary:
	return {"label": queue[completed].label, "completed": completed, "total": queue.size(),
		"seconds": (Time.get_ticks_msec() - started) / 1000}

func fail(message: String) -> Dictionary:
	running = false
	release_lease()
	return {"error": message, "details": diagnostic.left(1500)}

func cancel() -> bool:
	if not child.is_empty():
		var pid: int = child.pid
		if OS.is_process_running(pid) and OS.kill(pid) != OK and OS.is_process_running(pid):
			return false
		child.clear()
	running = false
	release_lease()
	return true

func acquire_lease(root: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(root) != OK:
		return false
	var path := root.path_join(".preparation")
	if DirAccess.make_dir_absolute(path) != OK:
		var now := int(Time.get_unix_time_from_system())
		var changed := maxi(FileAccess.get_modified_time(path), FileAccess.get_modified_time(path.path_join("session")))
		if changed <= 0 or now - changed < LEASE_EXPIRY_SECONDS:
			return false
		var stale := path + ".stale-" + str(OS.get_process_id()) + "-" + str(Time.get_ticks_usec())
		if DirAccess.rename_absolute(path, stale) != OK:
			return false
		DirAccess.remove_absolute(stale.path_join("session"))
		DirAccess.remove_absolute(stale)
		if DirAccess.make_dir_absolute(path) != OK:
			return false
	lease = path
	if not update_lease(int(Time.get_unix_time_from_system())):
		release_lease()
		return false
	return true

func update_lease(now: int) -> bool:
	var file := FileAccess.open(lease.path_join("session"), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(str(OS.get_process_id()))
	file.close()
	pulse = now
	return true

func release_lease() -> void:
	if lease.is_empty():
		return
	DirAccess.remove_absolute(lease.path_join("session"))
	DirAccess.remove_absolute(lease)
	lease = ""

static func last_zone(game: String, cache: String) -> Dictionary:
	var root := cache_root(game, cache)
	var saved = Data.read_json(root.path_join("derniere-zone.json"), 4096) if not root.is_empty() else null
	if not saved is Dictionary or not saved.get("center") is Array or saved.center.size() != 2:
		return {}
	if not (saved.center[0] is float and saved.center[1] is float and saved.get("size") is float):
		return {}
	var size: float = saved.size
	if saved.has("height") and not (saved.height is float and is_finite(saved.height)):
		return {}
	if not size in [150.0, 300.0, 600.0]:
		return {}
	var point := Vector2(saved.center[0], saved.center[1])
	if not point.is_finite() or absf(point.x) > 100000 or absf(point.y) > 100000:
		return {}
	return saved

static func remember(plan: Dictionary, height: float) -> void:
	var area: Rect2 = plan.area
	var center := area.get_center()
	Doc.write_atomic(plan.root.path_join("derniere-zone.json"), JSON.stringify(
		{"center": [center.x, center.y], "size": area.size.x, "height": height,
		"collision": "collision" in plan.types, "navmesh": "navmesh" in plan.types}))
