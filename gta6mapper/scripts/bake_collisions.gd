extends SceneTree
# Bake triangle data once, outside the interactive loader. Existing scene and texture files stay unchanged.
func _initialize(): call_deferred("run")
func run():
	var args=OS.get_cmdline_user_args()
	for folder in args:
		var j=JSON.parse_string(FileAccess.get_file_as_string(folder+"/manifest.json"))
		var done={}
		var count=0
		for tile in j.tiles:
			var packed=load(folder+"/"+str(tile.file))
			var node=packed.instantiate()
			for mi in meshes(node):
				var mesh=mi.mesh
				if mesh==null or done.has(mesh.resource_path): continue
				done[mesh.resource_path]=true
				var file=mesh.resource_path.trim_suffix(".res")+".collision.res"
				if FileAccess.file_exists(file):continue
				var shape=mesh.create_trimesh_shape()
				if shape==null:continue
				shape.backface_collision=true
				if ResourceSaver.save(shape,file,ResourceSaver.FLAG_COMPRESS)!=OK:quit(1);return
				count+=1
			node.free()
		j["prebaked_collisions"]=1
		MapperDocument.write_atomic(folder+"/manifest.json",JSON.stringify(j,"\t"))
		print("COLLISION CACHE ",folder," meshes=",done.size()," written=",count)
	quit()
func meshes(node):
	var result=[]
	if node is MeshInstance3D:result.append(node)
	for child in node.get_children():result.append_array(meshes(child))
	return result

