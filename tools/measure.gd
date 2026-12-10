extends SceneTree
## Размеры моделей Poly Haven: для каждого gltf — узлы с сетками и их габариты в координатах модели.
## Запуск: godot --headless --path . --script tools/measure.gd -- out.json
## Нужен для раскладки: на какой высоте у стены есть сплошная кладка, где проёмы окон, где крепить провода.

const ROOT := "res://assets/polyhaven/models/"


func _init() -> void:
	var out := "user://measure.json"
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		out = a[0]
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/manifest.json"))
	var res := {}
	for id: String in manifest.get("models", {}):
		var dir := ROOT + id + "/"
		var path := ""
		for f in ResourceLoader.list_directory(dir):
			if f.ends_with(".gltf"):
				path = dir + f
		if path == "" or not ResourceLoader.exists(path):
			res[id] = "missing"
			continue
		var ps := load(path) as PackedScene
		var root := ps.instantiate()
		var nodes := {}
		var total := AABB()
		var first := true
		var stack: Array = [[root, Transform3D.IDENTITY]]
		while not stack.is_empty():
			var e: Array = stack.pop_back()
			var n: Node = e[0]
			var t: Transform3D = e[1]
			if n is Node3D:
				t = t * (n as Node3D).transform
			if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
				var bb: AABB = t * (n as MeshInstance3D).mesh.get_aabb()
				nodes[String(n.name)] = [snappedf(bb.position.x, 0.001), snappedf(bb.position.y, 0.001), snappedf(bb.position.z, 0.001),
					snappedf(bb.end.x, 0.001), snappedf(bb.end.y, 0.001), snappedf(bb.end.z, 0.001)]
				total = bb if first else total.merge(bb)
				first = false
			for c in n.get_children():
				stack.append([c, t])
		root.free()
		res[id] = {"aabb": [snappedf(total.position.x, 0.001), snappedf(total.position.y, 0.001), snappedf(total.position.z, 0.001),
			snappedf(total.end.x, 0.001), snappedf(total.end.y, 0.001), snappedf(total.end.z, 0.001)], "nodes": nodes}
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string(JSON.stringify(res, " "))
	f.close()
	print("measure: ", res.size(), " моделей -> ", out)
	quit()
