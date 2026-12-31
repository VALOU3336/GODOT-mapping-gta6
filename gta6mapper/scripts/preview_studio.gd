extends RefCounted

const THUMBNAIL_SIZE := Vector2i(112, 72)

static func setup(viewport: SubViewport) -> Camera3D:
	viewport.own_world_3d = true
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("#242429")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color.WHITE
	environment.ambient_light_energy = 0.8
	world.environment = environment
	viewport.add_child(world)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-35, -40, 0)
	light.light_energy = 1.4
	viewport.add_child(light)
	var camera := Camera3D.new()
	camera.near = 0.01
	camera.far = 10000.0
	viewport.add_child(camera)
	camera.make_current()
	return camera

static func frame_model(camera: Camera3D, model: Node3D, bounds: AABB) -> void:
	model.position -= bounds.get_center()
	var radius := maxf(bounds.size.length() * 0.5, 0.05)
	var distance := radius / sin(deg_to_rad(camera.fov * 0.5)) * 1.05
	camera.position = Vector3(1, 0.65, 1).normalized() * distance
	camera.look_at(Vector3.ZERO)

static func save_thumbnail(picture: Image, file: String) -> Error:
	if picture == null or picture.is_empty(): return ERR_INVALID_DATA
	if picture.get_size() != THUMBNAIL_SIZE:
		# The preview is wider than a thumbnail: keep its centre instead of squeezing the model.
		var width := roundi(picture.get_height() * float(THUMBNAIL_SIZE.x) / THUMBNAIL_SIZE.y)
		if picture.get_width() > width:
			picture = picture.get_region(Rect2i((picture.get_width() - width) / 2, 0, width, picture.get_height()))
		picture.resize(THUMBNAIL_SIZE.x, THUMBNAIL_SIZE.y, Image.INTERPOLATE_LANCZOS)
	var temp := file + "." + str(OS.get_process_id()) + ".tmp"
	var error := picture.save_png(temp)
	if error == OK: error = DirAccess.rename_absolute(temp, file)
	if error != OK and FileAccess.file_exists(temp): DirAccess.remove_absolute(temp)
	return OK if FileAccess.file_exists(file) else error
