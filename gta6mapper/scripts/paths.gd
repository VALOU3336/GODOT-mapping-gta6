class_name MapperPaths
extends RefCounted

static func root() -> String:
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

static func python() -> String:
	var cfg = ConfigFile.new()
	cfg.load("user://settings.cfg")
	var bundled = root() + "/tools/python/python.exe"
	var fallback = bundled if FileAccess.file_exists(bundled) else "python"
	return str(cfg.get_value("paths", "python", fallback))

