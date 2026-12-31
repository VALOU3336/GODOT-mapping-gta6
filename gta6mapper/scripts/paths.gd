class_name MapperPaths
extends RefCounted

static func root() -> String:
	if MapperPortable.enabled(): return MapperPortable.root()
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	var exe_dir = OS.get_executable_path().get_base_dir()
	if exe_dir.get_file() == "build":
		return exe_dir.get_base_dir()
	return ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()

static func cache() -> String:
	return root() + "/cache/mapper"

static func game() -> String:
	var cfg = ConfigFile.new()
	cfg.load("user://settings.cfg")
	return str(cfg.get_value("paths", "game", OS.get_environment("GTA6_GAME_DIR")))

static func server() -> String:
	var cfg = ConfigFile.new()
	cfg.load("user://settings.cfg")
	return str(cfg.get_value("paths", "server", "")).strip_edges()

static func python() -> String:
	var cfg = ConfigFile.new()
	cfg.load("user://settings.cfg")
	var bundled = root() + "/tools/python/python.exe"
	var configured := str(cfg.get_value("paths", "python", "")).strip_edges()
	if not configured.is_empty() and configured != "python": return configured
	return bundled if FileAccess.file_exists(bundled) else "python"

static func start_render_worker(script: String, log_file: String, arguments: Array) -> int:
	var executable := OS.get_executable_path()
	var command := PackedStringArray()
	if OS.has_feature("editor"):
		command.append_array(["--path", root() + "/gta6mapper"])
	command.append_array(["--rendering-method", "gl_compatibility", "--rendering-driver", "opengl3",
		"--max-fps", "240", "--resolution", "32x32", "--position", "-32000,-32000",
		"--log-file", log_file, "--script", "res://scripts/" + script, "--"])
	command.append_array(arguments)
	return OS.create_process(executable, command, false)
