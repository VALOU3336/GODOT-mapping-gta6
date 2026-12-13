extends SceneTree
# Persistent local asset compiler. Its GPU resources never enter the editor's scene.
const MAP_SURFACE = preload("res://scripts/map_surface.gd")
var importer: MapperLiveWorld
var texture_root := ""
var seen: Dictionary = {}
var errors: Dictionary = {}
func _initialize(): call_deferred("run")
func run():
	var args=OS.get_cmdline_user_args()
	if args.is_empty():quit(1);return
	var folder=str(args[0]).replace("\\","/")
	texture_root=folder.get_base_dir()+"/models/textures"
	DirAccess.make_dir_recursive_absolute(texture_root)
	importer=MapperLiveWorld.new()
	var session=str(args[1]) if args.size()>1 else ""
	var once=session.is_empty()
	var idle=0
	while true:
		if not once and FileAccess.file_exists(session+"/stop"):break
		var queue=[]
		# Prioritize what is currently being viewed.
		if not session.is_empty() and FileAccess.file_exists(session+"/snapshot.json"):
			var snapshot=JSON.parse_string(FileAccess.get_file_as_string(session+"/snapshot.json"))
			if snapshot is Dictionary:
				if snapshot.get("ready") is Array:
					var enhanced := {}
					for model in snapshot.get("materials", []): enhanced[model] = true
					for model in snapshot.ready:
						var source: String = folder if enhanced.has(model) or not snapshot.has("materials") else folder.get_base_dir() + "/models-v2"
						queue.append(source + "/" + str(model) + ".glb")
				else:
					for item in snapshot.instances:
						if snapshot.assets.has(item.model): queue.append(str(snapshot.assets[item.model]))
			var forecast_path=session+"/prefetch.json"
			if FileAccess.file_exists(forecast_path):
				var forecast=JSON.parse_string(FileAccess.get_file_as_string(forecast_path))
				if forecast is Dictionary:
					for model in forecast.ready: queue.append(folder+"/"+str(model)+".glb")
		if once:
			for file in DirAccess.get_files_at(folder):
				if file.ends_with(".glb"):queue.append(folder+"/"+file)
		var count=0
		for file in queue:
			var dest=file.trim_suffix(".glb")+".res"
			if FileAccess.file_exists(dest) or seen.has(file):continue
			seen[file]=true
			var data=importer.read_model(file)
			if data.is_empty():
				record_error(file,session)
				continue
			external_textures(file,data)
			var model=MapperWorldModel.new()
			model.parts=data.parts
			model.bytes_estimated=int(data.bytes)
			var temp=dest.trim_suffix(".res")+"."+str(OS.get_process_id())+".partial.res"
			if ResourceSaver.save(model,temp,ResourceSaver.FLAG_COMPRESS)==OK:
				DirAccess.rename_absolute(temp,dest)
			if not FileAccess.file_exists(dest): record_error(file,session)
			count+=1
			if count%4==0:await process_frame
			if not session.is_empty() and FileAccess.file_exists(session+"/stop"):break
		if once:break
		if count==0:
			idle+=1
			await create_timer(0.25).timeout
		else:idle=0
		if idle>2400:
			var last=FileAccess.get_modified_time(session+"/alive")
			if last==0 or Time.get_unix_time_from_system()-last>180:break
	print("NATIVE MODELS baked=",seen.size())
	importer.free()
	quit()

func record_error(file:String,session:String):
	errors[file]=true
	if not session.is_empty():
		MapperDocument.write_atomic(session+"/compile-errors.json",JSON.stringify(errors))

func external_textures(file:String,data:Dictionary):
	var source=FileAccess.open(file,FileAccess.READ)
	if source == null: return
	source.seek(12)
	var length=source.get_32()
	source.seek(20)
	var json=JSON.parse_string(source.get_buffer(length).get_string_from_utf8())
	if not json is Dictionary: return
	var bin_start=28+length
	var mapping={}
	# Source image order is preserved in the payload to identify actual PNG bytes.
	for i in data.images.size():
		var old=data.images[i]
		if old == null: continue
		var key := MAP_SURFACE.texture_digest(source, json, i, bin_start)
		if key.is_empty(): continue
		var path=texture_root+"/"+key+".res"
		var shared
		if FileAccess.file_exists(path):
			shared=ResourceLoader.load(path)
		else:
			var image=old.get_image()
			if image==null:continue
			if not image.has_mipmaps():image.generate_mipmaps()
			var compressed=image.compress(Image.COMPRESS_S3TC)
			shared=ImageTexture.create_from_image(image)
			var temp=path.trim_suffix(".res")+"."+str(OS.get_process_id())+".partial.res"
			if ResourceSaver.save(shared,temp,ResourceSaver.FLAG_COMPRESS)==OK:
				DirAccess.rename_absolute(temp,path)
				shared.take_over_path(path)
		mapping[old.get_instance_id()]=shared
	for part in data.parts:
		for i in part.mesh.get_surface_count():
			var mat=part.mesh.surface_get_material(i)
			if mat is BaseMaterial3D:
				for property in mat.get_property_list():
					if not str(property.name).ends_with("_texture"):continue
					var tex=mat.get(str(property.name))
					if tex is Texture2D and mapping.has(tex.get_instance_id()):mat.set(str(property.name),mapping[tex.get_instance_id()])
			elif mat is ShaderMaterial and mat.shader != null:
				for parameter in mat.shader.get_shader_uniform_list():
					var uniform_name := str(parameter.name)
					var tex = mat.get_shader_parameter(uniform_name)
					if tex is Texture2D and mapping.has(tex.get_instance_id()):
						mat.set_shader_parameter(uniform_name, mapping[tex.get_instance_id()])

