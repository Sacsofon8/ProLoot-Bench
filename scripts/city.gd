extends Node3D
## Город для бенчмарка: собирается при запуске из assets/layout.json и ассетов Poly Haven.
##
## Раскладка пишется в координатах Blender (Z вверх) — здесь переводим в Godot: (x, y, z) → (x, z, −y).
## Детали фасадов рисуются через MultiMesh, разбитый на ячейки CELL × CELL метров,
## чтобы отсечение по пирамиде видимости работало по кварталам, а не по всему городу сразу.

const LAYOUT := "res://assets/layout.json"
const MANIFEST := "res://assets/manifest.json"
const ROOT := "res://assets/polyhaven/"
const HDRI := "twilight_sunset"
const CELL := 40.0
## Светильники не должны отбрасывать тень от собственного источника света
const NO_SHADOW := ["street_lamp_02", "industrial_wall_lamp", "industrial_caged_sconce", "flood_lights"]
## Растения ставим кустиком из трёх вариантов
const CLUMPS := ["dandelion_01", "grass_medium_01", "grass_medium_02", "nettle_plant", "shrub_03", "weed_plant_02"]
## Файлы Poly Haven, где рядом лежат несколько вариантов предмета (новый и ржавый гидрант, кусты разной высоты).
## На каждое место ставим один вариант, сдвинутый в начало координат, иначе предметы стоят парами.
## Пустой список — варианты находятся сами по разрывам вдоль X; иначе — префиксы имён узлов для каждого варианта.
const VARIANTS := {
	"fire_hydrant": [], "exterior_aircon_unit": [], "metal_trash_can": [], "old_military_crate": [],
	"dandelion_01": [], "grass_medium_01": [], "grass_medium_02": [], "nettle_plant": [], "shrub_03": [],
	"weed_plant_02": [],
	# набор деталей бра: берём готовый плафон в клетке, остальные детали разложены рядом для сборки
	"industrial_caged_sconce": [["industrial_caged_sconce_c"]],
	# набор прожекторов: только прожекторы на стойках
	"flood_lights": [["flood_lights_standing_double_a"], ["flood_lights_standing_double_b"],
		["flood_lights_standing_double_c"], ["flood_lights_standing_single"]],
}

## Материалы коробок из раскладки: текстура Poly Haven и масштаб узора (метров на повтор)
## Мокрая земля: [текстура, метров на повтор, глубина рельефа, доля луж, множитель шероховатости]
const WET := {
	"cobble": ["cobblestone_floor_08", 2.2, 0.06, 0.4, 1.0],
	"sidewalk": ["concrete_pavement", 3.0, 0.012, 0.35, 0.9],
	"yard": ["gravel_concrete", 4.0, 0.03, 0.4, 1.0],
	"ground": ["dirty_concrete", 6.0, 0.02, 0.4, 1.0],
}
const WET_SHADER := preload("res://shaders/wet_ground.gdshader")

## [текстура, метров на повтор, множитель шероховатости]
const BOX_MATERIALS := {
	"cobble": ["cobblestone_floor_08", 2.5, 0.45], "asphalt": ["worn_asphalt", 6.0, 1.0],
	"sidewalk": ["concrete_pavement", 3.0, 0.8], "curb": ["rough_concrete", 1.5, 0.8],
	"ground": ["dirty_concrete", 6.0, 1.0], "yard": ["gravel_concrete", 5.0, 0.9],
	"roof": ["rough_concrete", 6.0, 1.0], "interior": ["", 1.0, 1.0], "chimney": ["red_brick", 2.0, 1.0],
}

var layout: Dictionary = {}
var manifest: Dictionary = {}
var pom_steps := 24
var _shadow_lights: Array[OmniLight3D] = []
var _max_shadows := 0
var _wet_done := {}
var stats := {"pieces": 0, "multimeshes": 0, "props": 0, "lights": 0, "missing": []}
var _materials := {}


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("city: нет файла %s" % path)
		return {}
	var d = JSON.parse_string(f.get_as_text())
	return d if d is Dictionary else {}


static func to_godot(x: float, y: float, z: float) -> Vector3:
	return Vector3(x, z, -y)


static func xform(x: float, y: float, z: float, deg: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(deg)), to_godot(x, y, z))


func _model_path(id: String) -> String:
	# Имя файла содержит разрешение (id_2k.gltf); в экспортированной сборке
	# ResourceLoader.list_directory учитывает переназначения импорта
	var dir := ROOT + "models/%s/" % id
	for f in ResourceLoader.list_directory(dir):
		if f.ends_with(".gltf"):
			return dir + f
	return dir + "%s.gltf" % id


func _load_scene(id: String) -> PackedScene:
	var p := _model_path(id)
	if not ResourceLoader.exists(p):
		stats.missing.append(id)
		return null
	return load(p) as PackedScene


## Все MeshInstance3D набора: имя узла → сетка
func _kit_meshes(id: String) -> Dictionary:
	var out := {}
	var ps := _load_scene(id)
	if ps == null:
		return out
	var inst := ps.instantiate()
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and n.mesh != null:
			out[String(n.name)] = n.mesh
			_dampen(n.mesh)
		stack.append_array(n.get_children())
	inst.free()
	return out


## После дождя стены и металл влажные: блеск сильнее, цвет чуть темнее. Стекло не трогаем.
func _dampen(mesh: Mesh) -> void:
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i) as StandardMaterial3D
		if m == null or _wet_done.has(m):
			continue
		_wet_done[m] = true
		if m.resource_name.to_lower().contains("glass") or m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			continue
		m.roughness *= 0.72
		m.albedo_color = m.albedo_color.darkened(0.12)


## Пробы отражений вдоль проезда, в проходах и дворах: лужи и мокрые стены отражают дома, окна и фонари,
## даже то, чего нет на экране (экранные отражения этого не умеют).
func _build_probes() -> void:
	var zones: Array = []
	var x := -150.0
	while x < 150.0:
		zones.append([Vector3(x + 18.75, 9.0, 0.0), Vector3(39.0, 22.0, 15.0), Vector3(0, -7.0, 0)])
		x += 37.5
	for sgn in [1.0, -1.0]:
		x = -150.0
		while x < 150.0:
			zones.append([Vector3(x + 25.0, 12.0, -sgn * 35.0), Vector3(51.0, 28.0, 21.0), Vector3(0, -9.0, 0)])
			x += 50.0
	for z in zones:
		var p := ReflectionProbe.new()
		p.position = z[0]
		p.size = z[1]
		p.origin_offset = z[2]
		p.box_projection = true
		p.enable_shadows = true
		p.update_mode = ReflectionProbe.UPDATE_ONCE
		p.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
		p.blend_distance = 3.0
		p.max_distance = 400.0
		p.mesh_lod_threshold = 2.0
		add_child(p)
	stats["probes"] = zones.size()


func build(preset: Dictionary) -> void:
	layout = _read_json(LAYOUT)
	manifest = _read_json(MANIFEST)
	if layout.is_empty():
		_fallback_ground()
		return
	_build_pieces()
	_build_props(preset.get("density", 1.0))
	_build_boxes()
	_build_chimneys()
	_build_cables()
	_build_windows()
	if preset.get("probes", true):
		_build_probes()
	_build_decals(preset.get("decals", 1.0))
	_build_lights(preset.get("lights", 120), preset.get("light_shadows", 8))
	print("city: деталей %d в %d мультимешах, предметов %d, света %d, наклеек %d, окон %d, нет ассетов: %d %s" % [
		stats.pieces, stats.multimeshes, stats.props, stats.lights, stats.get("decals", 0),
		layout.get("windows", []).size(), stats.missing.size(), stats.missing.slice(0, 8)])


func _build_pieces() -> void:
	var kits: Dictionary = layout.get("kits", {})
	var meshes := {}
	for k in kits:
		meshes[k] = _kit_meshes(kits[k])
	var pieces: Dictionary = layout.get("pieces", {})
	for key: String in pieces:
		var parts := key.split("/", true, 1)
		var mesh: Mesh = meshes.get(parts[0], {}).get(parts[1])
		if mesh == null:
			stats.missing.append(key)
			continue
		var arr: Array = pieces[key]
		var cells := {}
		for i in range(0, arr.size(), 4):
			var c := Vector2i(floori(arr[i] / CELL), floori(arr[i + 1] / CELL))
			if not cells.has(c):
				cells[c] = []
			cells[c].append(i)
		for c in cells:
			var idx: Array = cells[c]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = idx.size()
			for j in idx.size():
				var i: int = idx[j]
				mm.set_instance_transform(j, xform(arr[i], arr[i + 1], arr[i + 2], arr[i + 3]))
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.name = "%s_%d_%d" % [parts[1], c.x, c.y]
			add_child(mmi)
			stats.multimeshes += 1
		stats.pieces += arr.size() / 4


func _build_props(density: float) -> void:
	var props: Dictionary = layout.get("props", {})
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for id: String in props:
		var ps := _load_scene(id)
		if ps == null:
			continue
		var arr: Array = props[id]
		var variants: Array = _variants(id, ps) if VARIANTS.has(id) else []
		var clump: bool = id in CLUMPS
		for i in range(0, arr.size(), 4):
			if density < 1.0 and rng.randf() > density and id != "street_lamp_01":
				continue
			var base := xform(arr[i], arr[i + 1], arr[i + 2], arr[i + 3])
			# трава и сорняки — кустиком из нескольких вариантов вразброс, а не рядком, как в файле
			var picks: Array = [int(absf(arr[i] * 7.31 + arr[i + 1] * 3.17))]
			if clump and not variants.is_empty():
				picks = [picks[0], picks[0] + 1, picks[0] + 2]
			for k in picks.size():
				var n := ps.instantiate() as Node3D
				var t := base
				if not variants.is_empty():
					# вариант выбирается по месту: один и тот же в каждом прогоне
					var v: Dictionary = variants[int(picks[k]) % variants.size()]
					for c in n.find_children("*", "MeshInstance3D", true, false):
						if not v.names.has(String(c.name)):
							c.visible = false
							c.queue_free()
					if k > 0:
						var a := float(picks[0] % 360) * 0.0174 + k * 2.4
						t = t * Transform3D(Basis(Vector3.UP, a * 1.7), Vector3(cos(a), 0.0, sin(a)) * 0.35)
					t = t * Transform3D(Basis(), -v.center)
				n.transform = t
				if id in NO_SHADOW:
					for g in n.find_children("*", "GeometryInstance3D", true, false):
						(g as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				add_child(n)
				stats.props += 1


## Варианты предмета в одном файле: [{names: {имя узла: true}, center: сдвиг к началу координат}]
func _variants(id: String, ps: PackedScene) -> Array:
	var inst := ps.instantiate()
	var boxes := {}
	var stack: Array = [[inst, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var e: Array = stack.pop_back()
		var nd: Node = e[0]
		var tr: Transform3D = e[1]
		if nd is Node3D and nd != inst:
			tr = tr * (nd as Node3D).transform
		if nd is MeshInstance3D and (nd as MeshInstance3D).mesh != null:
			boxes[String(nd.name)] = tr * (nd as MeshInstance3D).mesh.get_aabb()
		for c in nd.get_children():
			stack.append([c, tr])
	inst.free()
	var groups: Array = []
	var spec: Array = VARIANTS[id]
	if spec.is_empty():
		# разрывы вдоль X: узлы, чьи отрезки по X перекрываются, — один вариант
		var names := boxes.keys()
		names.sort_custom(func(a, b): return boxes[a].position.x < boxes[b].position.x)
		var cur: Array = []
		var x1 := -INF
		for nm in names:
			var bb: AABB = boxes[nm]
			if not cur.is_empty() and bb.position.x > x1 - 0.005:
				groups.append(cur)
				cur = []
			cur.append(nm)
			x1 = maxf(x1, bb.end.x) if cur.size() > 1 else bb.end.x
		if not cur.is_empty():
			groups.append(cur)
	else:
		for prefixes: Array in spec:
			var g: Array = []
			for nm in boxes:
				for pf: String in prefixes:
					if String(nm).begins_with(pf):
						g.append(nm)
						break
			if not g.is_empty():
				groups.append(g)
	var out: Array = []
	for g: Array in groups:
		var bb: AABB = boxes[g[0]]
		var names := {}
		for nm in g:
			bb = bb.merge(boxes[nm])
			names[nm] = true
		# по X — к центру варианта; по глубине Z не двигаем: у настенных предметов там плоскость стены
		var c := Vector3(bb.get_center().x, 0.0, 0.0)
		if spec.is_empty() and not id.begins_with("exterior"):
			c.z = bb.get_center().z
		out.append({"names": names, "center": c})
	return out


func _texture(id: String, kind: String) -> Texture2D:
	var res: String = manifest.get("textures", {}).get(id, "4k")
	for ext in ["jpg", "png"]:
		var p := ROOT + "textures/%s/%s_%s_%s.%s" % [id, id, kind, res, ext]
		if ResourceLoader.exists(p):
			return load(p) as Texture2D
	return null


func _noise_tex(freq: float, seed: int, normal: bool) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.seed = seed
	n.fractal_octaves = 4
	var t := NoiseTexture2D.new()
	t.width = 512
	t.height = 512
	t.seamless = true
	t.noise = n
	t.as_normal_map = normal
	t.bump_strength = 4.0
	t.generate_mipmaps = true
	return t


func _wet_material(name: String) -> Material:
	var spec: Array = WET[name]
	var m := ShaderMaterial.new()
	m.shader = WET_SHADER
	var id: String = spec[0]
	m.set_shader_parameter("albedo_tex", _texture(id, "diff"))
	m.set_shader_parameter("normal_tex", _texture(id, "nor_gl"))
	m.set_shader_parameter("arm_tex", _texture(id, "arm"))
	var disp := _texture(id, "disp")
	m.set_shader_parameter("height_tex", disp)
	m.set_shader_parameter("height_scale", spec[2] if disp != null else 0.0)
	m.set_shader_parameter("tile", spec[1])
	m.set_shader_parameter("puddles", spec[3])
	m.set_shader_parameter("rough_mul", spec[4])
	m.set_shader_parameter("pom_steps", pom_steps)
	if not _materials.has("_puddle_noise"):
		_materials["_puddle_noise"] = _noise_tex(0.012, 3, false)
		_materials["_ripple"] = _noise_tex(0.05, 9, true)
	m.set_shader_parameter("puddle_noise", _materials["_puddle_noise"])
	m.set_shader_parameter("ripple_noise", _materials["_ripple"])
	return m


func _box_material(name: String) -> Material:
	if _materials.has(name):
		return _materials[name]
	if WET.has(name):
		_materials[name] = _wet_material(name)
		return _materials[name]
	if name == "far":
		var fm := ShaderMaterial.new()
		fm.shader = preload("res://shaders/far_building.gdshader")
		_materials[name] = fm
		return fm
	if name == "jbox":
		# распределительная коробка на стене: крашеный металл
		var jm := StandardMaterial3D.new()
		jm.albedo_color = Color(0.3, 0.34, 0.31)
		jm.metallic = 0.55
		jm.roughness = 0.5
		_materials[name] = jm
		return jm
	if name == "rail" or name == "groove":
		var rm := StandardMaterial3D.new()
		rm.albedo_color = Color(0.62, 0.6, 0.58) if name == "rail" else Color(0.03, 0.03, 0.03)
		rm.metallic = 0.9 if name == "rail" else 0.0
		rm.roughness = 0.42 if name == "rail" else 0.12
		_materials[name] = rm
		return rm
	var m := StandardMaterial3D.new()
	var spec: Array = BOX_MATERIALS.get(name, ["", 1.0, 1.0])
	var tex_id: String = spec[0]
	m.albedo_color = Color(0.015, 0.014, 0.013) if name == "interior" else Color(0.5, 0.5, 0.5)
	m.roughness = float(spec[2])
	if tex_id != "":
		var albedo := _texture(tex_id, "diff")
		if albedo != null:
			m.albedo_color = Color.WHITE
			m.albedo_texture = albedo
		var nrm := _texture(tex_id, "nor_gl")
		if nrm != null:
			m.normal_enabled = true
			m.normal_texture = nrm
		var arm := _texture(tex_id, "arm")
		if arm != null:
			m.ao_enabled = true
			m.ao_texture = arm
			m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
			m.roughness_texture = arm
			m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
			m.metallic_texture = arm
			m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
			m.metallic = 1.0
		else:
			m.roughness = 0.9 * float(spec[2])
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3.ONE / float(spec[1])
	_materials[name] = m
	return m


func _build_boxes() -> void:
	for b: Dictionary in layout.get("boxes", []):
		var mn: Array = b["min"]
		var mx: Array = b["max"]
		var a := to_godot(mn[0], mn[1], mn[2])
		var c := to_godot(mx[0], mx[1], mx[2])
		var lo := Vector3(minf(a.x, c.x), minf(a.y, c.y), minf(a.z, c.z))
		var hi := Vector3(maxf(a.x, c.x), maxf(a.y, c.y), maxf(a.z, c.z))
		var mesh := BoxMesh.new()
		mesh.size = hi - lo
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = _box_material(b["mat"])
		mi.position = (lo + hi) * 0.5
		add_child(mi)


## Свет ближе к маршруту камеры важнее: сортируем по расстоянию до маршрута, тени — у ближайших
func _build_lights(limit: int, shadows: int) -> void:
	var path := camera_path()
	var ls: Array = layout.get("lights", []).duplicate()
	var dist := func(l: Array) -> float:
		var p := to_godot(l[0], l[1], l[2])
		var best := INF
		for c in path:
			best = minf(best, p.distance_squared_to(c))
		return best
	for l: Array in ls:
		l.append(dist.call(l))
	ls.sort_custom(func(a: Array, b: Array) -> bool: return a[9] < b[9])
	var n := 0
	for l: Array in ls:
		if n >= limit:
			break
		var o := OmniLight3D.new()
		o.position = to_godot(l[0], l[1], l[2])
		o.light_color = Color(l[3], l[4], l[5])
		o.light_energy = l[6]
		o.omni_range = l[7]
		o.omni_attenuation = 1.2
		o.shadow_enabled = false
		o.shadow_bias = 0.05
		o.shadow_normal_bias = 1.5
		o.shadow_blur = 2.0
		o.light_size = 0.18   # размер плафона: мягкие края тени, чем дальше от предмета, тем размытее
		o.light_volumetric_fog_energy = 1.5
		o.distance_fade_enabled = true
		o.distance_fade_begin = 110.0
		o.distance_fade_length = 30.0
		o.distance_fade_shadow = 45.0
		add_child(o)
		if l[8] == 1:
			_shadow_lights.append(o)
		n += 1
	stats.lights = n
	_max_shadows = shadows


## Фонари для трассировки лучей: позиция, радиус, цвет, сила
func rt_lights() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for o in get_children():
		if o is OmniLight3D:
			var l := o as OmniLight3D
			out.append_array([l.position.x, l.position.y, l.position.z, l.omni_range,
				l.light_color.r, l.light_color.g, l.light_color.b, l.light_energy])
	return out


## Тени от фонарей: из всех фонарей с тенями включаем их у N ближайших к камере, что впереди или рядом.
## Выбор зависит только от положения камеры на маршруте, поэтому одинаков в каждом прогоне.
func update_shadows(cam: Transform3D) -> void:
	if _max_shadows <= 0 or _shadow_lights.is_empty():
		return
	var fwd := -cam.basis.z
	var scored: Array = []
	for o: OmniLight3D in _shadow_lights:
		var d := o.position - cam.origin
		var dist := d.length()
		var ahead := d.dot(fwd) / maxf(dist, 0.01)
		scored.append([dist * (1.6 - ahead * 0.6), o])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	# С запасом: фонарь, у которого тень уже есть, теряет её, только уйдя заметно дальше границы.
	# Без этого соседние по рангу фонари переключались каждые несколько кадров — тени и свет моргали.
	var keep_rank := int(_max_shadows * 1.35) + 2
	var on := 0
	for i in scored.size():
		var o: OmniLight3D = scored[i][1]
		if o.shadow_enabled and i < keep_rank and on < _max_shadows:
			on += 1
		else:
			o.shadow_enabled = false
	for i in scored.size():
		if on >= _max_shadows:
			break
		var o: OmniLight3D = scored[i][1]
		if not o.shadow_enabled:
			o.shadow_enabled = true
			on += 1


func _build_chimneys() -> void:
	for c: Array in layout.get("chimneys", []):
		var cm := CylinderMesh.new()
		cm.bottom_radius = c[2]
		cm.top_radius = c[3]
		cm.height = c[4]
		cm.radial_segments = 32
		cm.rings = 8
		var mi := MeshInstance3D.new()
		mi.mesh = cm
		mi.material_override = _box_material("chimney")
		mi.position = to_godot(c[0], c[1], c[4] * 0.5)
		add_child(mi)
		# венчающий пояс
		var ring := CylinderMesh.new()
		ring.bottom_radius = c[3] + 0.25
		ring.top_radius = c[3] + 0.3
		ring.height = 1.2
		var rm := MeshInstance3D.new()
		rm.mesh = ring
		rm.material_override = _box_material("chimney")
		rm.position = to_godot(c[0], c[1], c[4] - 0.6)
		add_child(rm)


## Провода — тонкие трубки по параболе провиса, одна сетка на все
func _build_cables() -> void:
	var cables: Array = layout.get("cables", [])
	if cables.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SEG := 20
	const SIDES := 5
	const R := 0.014
	for c: Array in cables:
		var a := to_godot(c[0], c[1], c[2])
		var b := to_godot(c[3], c[4], c[5])
		var sag: float = c[6]
		var pts: Array[Vector3] = []
		for i in SEG + 1:
			var t := float(i) / SEG
			pts.append(a.lerp(b, t) - Vector3(0, sag * 4.0 * t * (1.0 - t), 0))
		for i in SEG:
			var d := (pts[i + 1] - pts[i]).normalized()
			var side := d.cross(Vector3.UP).normalized()
			var up := side.cross(d)
			for k in SIDES:
				var a0 := TAU * k / SIDES
				var a1 := TAU * (k + 1) / SIDES
				var o0 := (side * cos(a0) + up * sin(a0)) * R
				var o1 := (side * cos(a1) + up * sin(a1)) * R
				for v in [pts[i] + o0, pts[i + 1] + o0, pts[i + 1] + o1, pts[i] + o0, pts[i + 1] + o1, pts[i] + o1]:
					st.add_vertex(v)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.02, 0.02, 0.02)
	m.roughness = 0.6
	mi.material_override = m
	add_child(mi)


## Свет в окнах: квадраты с картинкой освещённого цеха за стеклом, яркость и тон из раскладки
func _build_windows() -> void:
	var wins: Array = layout.get("windows", [])
	if wins.is_empty():
		return
	var q := QuadMesh.new()
	q.size = Vector2(2.5, 2.3)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = load("res://assets/fx/window_interior.png")
	mat.disable_receive_shadows = true
	q.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = q
	mm.instance_count = wins.size()
	var warm := Color(2.6, 1.7, 0.95)
	var cool := Color(1.5, 1.9, 2.3)
	for i in wins.size():
		var w: Array = wins[i]
		# центр проёма: середина модуля по ширине, 1.55 м над полом этажа, на 0.35 м вглубь от плоскости стены
		var t := xform(w[0], w[1], w[2] + 1.55, w[3])
		t.origin += t.basis * Vector3(0, 0, -0.35)
		mm.set_instance_transform(i, t)
		var c: Color = warm if int(w[4]) == 0 else cool
		mm.set_instance_color(i, c * float(w[5]))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.name = "LitWindows"
	add_child(mmi)


## Наклейки: грязь, масло, листва и мусор на земле; копоть, сырость и потёки на стенах
func _build_decals(density: float) -> void:
	var tex := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var n := 0
	for d: Array in layout.get("decals", []):
		if density < 1.0 and rng.randf() > density:
			continue
		var kind: String = d[0]
		if not tex.has(kind):
			var p := "res://assets/decals/%s.png" % kind
			tex[kind] = load(p) if ResourceLoader.exists(p) else null
		if tex[kind] == null:
			continue
		var dc := Decal.new()
		dc.texture_albedo = tex[kind]
		var wall: bool = int(d[8]) == 1
		# Decal проецирует вдоль своей −Y; для стены поворачиваем так, чтобы −Y смотрела в стену
		var basis := Basis(Vector3.UP, deg_to_rad(d[4]))
		if wall:
			basis = basis * Basis(Vector3.RIGHT, PI / 2.0)
			dc.size = Vector3(d[5], d[7], d[6])
		else:
			dc.size = Vector3(d[5], d[7], d[6])
		dc.transform = Transform3D(basis, to_godot(d[1], d[2], d[3]))
		dc.albedo_mix = 1.0
		dc.upper_fade = 0.3
		dc.lower_fade = 0.3
		dc.normal_fade = 0.4 if wall else 0.2
		dc.cull_mask = 1
		if kind == "oil":
			dc.modulate = Color(1, 1, 1, 0.9)
		dc.distance_fade_enabled = true
		dc.distance_fade_begin = 70.0 if not wall else 110.0
		dc.distance_fade_length = 25.0
		add_child(dc)
		n += 1
	stats["decals"] = n


func _fallback_ground() -> void:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(600, 600)
	mi.mesh = pm
	add_child(mi)


func load_hdri() -> Texture2D:
	var res: String = manifest.get("hdris", {}).get(HDRI, "4k")
	var p := ROOT + "hdri/%s_%s.hdr" % [HDRI, res]
	return load(p) as Texture2D if ResourceLoader.exists(p) else null


func camera_path() -> PackedVector3Array:
	var out := PackedVector3Array()
	for p: Array in layout.get("camera", []):
		out.append(to_godot(p[0], p[1], p[2]))
	if out.size() < 2:
		out = PackedVector3Array([Vector3(-100, 3, 0), Vector3(100, 3, 0)])
	return out


func camera_targets() -> PackedVector3Array:
	var out := PackedVector3Array()
	for p: Array in layout.get("camera", []):
		out.append(to_godot(p[3], p[4], p[5]))
	return out


## Геометрия для трассировки лучей: [сетки, экземпляры]. Сетки — вершины и индексы в локальных координатах,
## экземпляры — [индекс сетки, мировое преобразование].
func rt_scene() -> Array:
	var index := {}
	var meshes := []
	var inst := []
	var stack: Array[Node] = [self]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is MultiMeshInstance3D and n.multimesh != null and n.multimesh.mesh != null:
			var mm: MultiMesh = n.multimesh
			var k := _rt_index(mm.mesh, null, index, meshes)
			var g: Transform3D = n.global_transform
			for i in mm.instance_count:
				inst.append([k, g * mm.get_instance_transform(i)])
		elif n is MeshInstance3D and n.mesh != null and n.visible:
			var k := _rt_index(n.mesh, n.material_override, index, meshes)
			inst.append([k, n.global_transform])
	return [meshes, inst]


func _rt_index(mesh: Mesh, override: Material, index: Dictionary, meshes: Array) -> int:
	var key := [mesh, override]
	if index.has(key):
		return index[key]
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	for s in mesh.get_surface_count():
		if mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var arr := mesh.surface_get_arrays(s)
		var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var si: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var base := v.size()
		v.append_array(sv)
		if si.is_empty():
			for j in sv.size():
				idx.append(base + j)
		elif base == 0:
			idx.append_array(si)
		else:
			for j in si:
				idx.append(base + j)
	var mat: Material = override if override != null else (mesh.surface_get_material(0) if mesh.get_surface_count() > 0 else null)
	var emission := 0.0
	var alb := _rt_albedo(mat)
	if mat is BaseMaterial3D and (mat as BaseMaterial3D).shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		alb = Color(1.0, 0.72, 0.45)   # освещённые окна
		emission = 2.0
	meshes.append({"v": v, "i": idx, "albedo": alb, "emission": emission})
	index[key] = meshes.size() - 1
	return meshes.size() - 1


static func _rt_albedo(mat: Material) -> Color:
	if mat == null:
		return Color(0.4, 0.4, 0.4)
	var name := mat.resource_name.to_lower()
	if name.contains("glass"):
		return Color(0.05, 0.06, 0.07)
	if name.contains("brick"):
		return Color(0.42, 0.2, 0.13)
	if name.contains("plaster"):
		return Color(0.55, 0.36, 0.24)
	if mat is BaseMaterial3D:
		var c: Color = mat.albedo_color
		if mat.albedo_texture != null:
			c *= Color(0.4, 0.36, 0.32)
		return c
	return Color(0.4, 0.4, 0.4)


## Нагрузка на видеопамять: набор больших текстур RGBA16F 4096² с мипами (~170 МБ каждая),
## которые реально читаются в дополнительном проходе по всем фасадам.
var vram_textures: Array[Texture2DRD] = []
var _vram_rids: Array[RID] = []

const OVERLAY_SHADER := """
shader_type spatial;
render_mode unshaded, depth_draw_never, shadows_disabled, cull_back;
uniform sampler2D load_tex : filter_linear_mipmap, repeat_enable;
void fragment() {
	vec4 c = texture(load_tex, UV * 3.0 + vec2(TIME * 0.001));
	if (c.a < 2.0) {
		discard;
	}
	ALBEDO = c.rgb;
}
"""


func apply_vram_load(gb: float) -> int:
	if gb <= 0.0:
		return 0
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return 0
	var count := ceili(gb * 1024.0 / 170.0)
	RenderingServer.call_on_render_thread(_create_vram_textures.bind(count))
	RenderingServer.force_sync()
	var sh := Shader.new()
	sh.code = OVERLAY_SHADER
	var mats: Array[ShaderMaterial] = []
	for t in vram_textures:
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("load_tex", t)
		mats.append(m)
	if mats.is_empty():
		return 0
	var i := 0
	for n in get_children():
		if n is MultiMeshInstance3D:
			n.material_overlay = mats[i % mats.size()]
			i += 1
	return vram_textures.size()


func _create_vram_textures(count: int) -> void:
	var rd := RenderingServer.get_rendering_device()
	for k in count:
		var f := RDTextureFormat.new()
		f.width = 4096
		f.height = 4096
		f.mipmaps = 13
		f.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		f.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		var rid := rd.texture_create(f, RDTextureView.new(), [])
		if not rid.is_valid():
			break
		rd.texture_clear(rid, Color(0.5, 0.5, 0.5, 1.0), 0, 13, 0, 1)
		var t := Texture2DRD.new()
		t.texture_rd_rid = rid
		vram_textures.append(t)
		_vram_rids.append(rid)
