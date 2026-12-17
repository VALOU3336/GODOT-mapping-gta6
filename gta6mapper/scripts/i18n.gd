class_name MapperI18n
extends RefCounted

const SETTINGS := "user://language.cfg"
const CATALOGUE := "res://data/locale_en.json"
static var locale := ""
static var english: Dictionary = {}

static func saved_locale() -> String:
	var config := ConfigFile.new()
	if config.load(SETTINGS) != OK: return ""
	# The previous mapper created this file only after an explicit selection.
	# An unconfirmed preference, if present, must not bypass setup.
	if config.get_value("interface", "confirmed", true) != true: return ""
	var value = config.get_value("interface", "language", "")
	return str(value) if value in ["en", "fr"] else ""

static func save_locale(value: String) -> Error:
	if value not in ["en", "fr"]: return ERR_INVALID_PARAMETER
	var config := ConfigFile.new()
	config.set_value("interface", "language", value)
	config.set_value("interface", "confirmed", true)
	var temporary := SETTINGS + ".%d.%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()]
	var error := config.save(temporary)
	if error == OK: error = DirAccess.rename_absolute(temporary, SETTINGS)
	if error != OK and FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	return error

static func setup() -> void:
	if not locale.is_empty(): return
	var stored := saved_locale()
	apply_locale(stored if not stored.is_empty() else "fr")

static func apply_locale(value: String) -> void:
	locale = value
	if locale == "en":
		var messages = JSON.parse_string(FileAccess.get_file_as_string(CATALOGUE))
		if messages is Dictionary: english = messages
	TranslationServer.set_locale(locale)
	OS.set_environment("GTA6_MAPPER_LANG", locale)

static func text(french: String) -> String:
	setup()
	return str(english.get(french, french)) if locale == "en" else french

static func model_type(value: String) -> String:
	match value:
		"object": return text("Objet")
		"vehicle": return text("Véhicule")
		"ped": return text("Personnage")
	return value

static func group(value: String) -> String:
	return text(value) if value == "Props personnalisés" else value
