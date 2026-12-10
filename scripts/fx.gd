extends Node3D
## Ветер и всё, что он двигает: листья и бумага на земле и в воздухе, пар из люков, дым котельных и бочек.
##
## Ветер — функция времени прогона, поэтому порывы и полёт частиц одинаковы в каждом прогоне.
## Значение передаётся шейдерам через глобальный параметр plb_wind (xy — ветер в плоскости XZ, z — порыв, w — время).

const DEBRIS_PROCESS := preload("res://shaders/debris_particles.gdshader")
const DEBRIS_DRAW := preload("res://shaders/debris_draw.gdshader")

var wind := Vector3.ZERO
var gust := 0.0
var _plumes: Array[GPUParticles3D] = []
var _debris: GPUParticles3D
var count := 0


static func wind_at(t: float) -> Vector4:
	var ang := 0.18 + 0.3 * sin(t * 0.05) + 0.1 * sin(t * 0.31)
	var strength := 3.6 + 1.4 * sin(t * 0.13) + 0.6 * sin(t * 0.47 + 1.3)
	var g := clampf(0.5 + 0.5 * sin(t * 0.61) * sin(t * 0.23 + 1.0) + 0.25 * sin(t * 1.7), 0.0, 1.0)
	return Vector4(cos(ang) * strength, sin(ang) * strength, g, t)


func build(city: Node, preset: Dictionary, debris_count: int) -> void:
	update(0.0)
	_build_collision()
	count = debris_count
	if debris_count > 0:
		_build_debris(debris_count)
	var lay: Dictionary = city.layout
	var props: Dictionary = lay.get("props", {})
	var plume_scale: float = preset.get("smoke", 1.0)
	# пар из люков
	var mh: Array = props.get("water_manhole_cover", [])
	for i in range(0, mh.size(), 4):
		_plume(city.to_godot(mh[i], mh[i + 1], 0.05), "steam", plume_scale)
	# дым из труб котельных
	for c: Array in lay.get("chimneys", []):
		_plume(city.to_godot(c[0], c[1], c[4] + 0.5), "chimney", plume_scale)
	# дымок над бочками-печками
	var st: Array = props.get("barrel_stove", [])
	for i in range(0, st.size(), 4):
		_plume(city.to_godot(st[i], st[i + 1], 0.9), "stove", plume_scale)


func update(t: float) -> void:
	var w := wind_at(t)
	wind = Vector3(w.x, 0.0, w.y)
	gust = w.z
	RenderingServer.global_shader_parameter_set("plb_wind", w)
	for p in _plumes:
		var m := p.process_material as ParticleProcessMaterial
		m.gravity = wind * (0.55 + gust * 0.5) * float(p.get_meta("drift", 1.0)) + Vector3(0, float(p.get_meta("rise", 0.4)), 0)


func _build_collision() -> void:
	# Поле высот над всем кварталом: стены, предметы и земля для частиц
	var hf := GPUParticlesCollisionHeightField3D.new()
	hf.size = Vector3(400, 80, 280)
	hf.position = Vector3(10, 30, 0)
	hf.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_2048
	hf.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED
	add_child(hf)


func _build_debris(n: int) -> void:
	var p := GPUParticles3D.new()
	p.name = "Debris"
	p.amount = n
	p.lifetime = 100000.0
	p.explosiveness = 1.0
	p.one_shot = false
	p.fixed_fps = 60
	p.interpolate = true
	p.local_coords = false
	p.collision_base_size = 0.05
	p.visibility_aabb = AABB(Vector3(-200, -5, -150), Vector3(420, 80, 300))
	var pm := ShaderMaterial.new()
	pm.shader = DEBRIS_PROCESS
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	var dm := ShaderMaterial.new()
	dm.shader = DEBRIS_DRAW
	dm.set_shader_parameter("atlas", load("res://assets/fx/debris_atlas.png"))
	q.material = dm
	p.draw_pass_1 = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(p)
	_debris = p


func _plume(pos: Vector3, kind: String, scale: float) -> void:
	var p := GPUParticles3D.new()
	var m := ParticleProcessMaterial.new()
	var smoke_tex: Texture2D = load("res://assets/fx/smoke.png")
	var amount := 24
	var life := 4.0
	var size := Vector2(0.6, 2.2)
	var color := Color(0.85, 0.86, 0.9, 0.18)
	var rise := 0.5
	var drift := 0.5
	match kind:
		"chimney":
			amount = 90
			life = 16.0
			size = Vector2(3.0, 11.0)
			color = Color(0.32, 0.31, 0.31, 0.38)
			rise = 1.2
			drift = 1.2
			m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			m.emission_sphere_radius = 1.2
			m.initial_velocity_min = 2.0
			m.initial_velocity_max = 3.0
		"stove":
			amount = 20
			life = 5.0
			size = Vector2(0.3, 1.6)
			color = Color(0.4, 0.38, 0.36, 0.25)
			rise = 0.9
			drift = 0.4
			m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			m.emission_sphere_radius = 0.2
			m.initial_velocity_min = 0.6
			m.initial_velocity_max = 1.0
		_:
			m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			m.emission_sphere_radius = 0.3
			m.initial_velocity_min = 0.3
			m.initial_velocity_max = 0.7
	p.amount = maxi(4, int(amount * scale))
	p.lifetime = life
	p.preprocess = life
	p.fixed_fps = 30
	p.local_coords = false
	p.position = pos
	m.direction = Vector3.UP
	m.spread = 12.0
	m.damping_min = 0.3
	m.damping_max = 0.6
	m.turbulence_enabled = true
	m.turbulence_noise_strength = 0.8
	m.turbulence_noise_scale = 3.0
	m.turbulence_influence_min = 0.05
	m.turbulence_influence_max = 0.15
	m.angle_min = 0.0
	m.angle_max = 360.0
	m.angular_velocity_min = -20.0
	m.angular_velocity_max = 20.0
	var sc := Curve.new()
	sc.add_point(Vector2(0, size.x / size.y))
	sc.add_point(Vector2(1, 1))
	var sct := CurveTexture.new()
	sct.curve = sc
	m.scale_curve = sct
	m.scale_min = size.y
	m.scale_max = size.y * 1.2
	var ramp := Gradient.new()
	ramp.set_color(0, Color(color.r, color.g, color.b, 0.0))
	ramp.add_point(0.12, color)
	ramp.set_color(ramp.get_point_count() - 1, Color(color.r, color.g, color.b, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = ramp
	m.color_ramp = gt
	p.process_material = m
	var q := QuadMesh.new()
	var dm := StandardMaterial3D.new()
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	dm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dm.albedo_texture = smoke_tex
	dm.vertex_color_use_as_albedo = true
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	dm.proximity_fade_enabled = true
	dm.proximity_fade_distance = 0.8
	dm.disable_receive_shadows = true
	q.material = dm
	p.draw_pass_1 = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-40, -5, -40), Vector3(80, 80, 80))
	p.set_meta("rise", rise)
	p.set_meta("drift", drift)
	add_child(p)
	_plumes.append(p)
