extends CompositorEffect
## Трассировка лучей на Vulkan: RTAO и отражения конвейером ray tracing (raygen / miss / closest hit).
## В Godot 4.7 у RenderingDevice включён только конвейер: ray query в вычислительных шейдерах недоступен
## (SUPPORTS_RAY_QUERY всегда false), поэтому трассировка идёт через raytracing_list.
##
## Геометрия города (сетки и все экземпляры) передаётся из city.gd методом set_scene();
## ускоряющие структуры (BLAS на каждую сетку, общий TLAS) строятся на потоке отрисовки при первом кадре.

const SHADER := "res://shaders/rt_pipeline.glsl"

var ao_radius := 2.5
var ao_rays := 2
var ao_strength := 0.85
var reflections := 1.0
var reflection_distance := 220.0
var sun_dir := Vector3(0.3, 0.2, 0.9)
var sun_energy := 1.6
var sun_color := Color(0.62, 0.68, 0.9)
var sky_zenith := Color(0.035, 0.06, 0.13)
var sky_horizon := Color(0.55, 0.3, 0.28)
var light_data := PackedFloat32Array()   # по 8 чисел на фонарь: позиция, радиус, цвет, сила
var shadow_rays := 1

var supported := false
## Лучи реально считаются: структуры собраны и шейдер работает
var active := false
var status := "нет данных"
var instance_count := 0

var _meshes: Array = []       # [{v: PackedVector3Array, i: PackedInt32Array, albedo: Color}]
var _instances: Array = []    # [mesh index, Transform3D]
var _rd: RenderingDevice
var _built := false
var _shader: RID
var _pipeline: RID
var _hit_sbt: RID
var _hit_range := 0
var _sampler: RID
var _tlas: RID
var _albedo_buf: RID
var _params_buf: RID
var _lights_buf: RID
var _owned: Array[RID] = []
var _frame := 0


func _init() -> void:
	effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE
	needs_normal_roughness = true
	access_resolved_color = false
	access_resolved_depth = false
	var rd := RenderingServer.get_rendering_device()
	var driver := RenderingServer.get_current_rendering_driver_name()
	if rd == null:
		status = "нет RenderingDevice (режим совместимости)"
	elif driver != "vulkan":
		status = "API %s — лучи работают только на Vulkan" % driver
	elif not rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE):
		status = "видеокарта или драйвер Vulkan без ray tracing (%s)" % RenderingServer.get_video_adapter_name()
	else:
		supported = true
		status = "включены"
	enabled = supported
	print("bench: лучи — ", status)


func set_scene(meshes: Array, instances: Array) -> void:
	_meshes = meshes
	_instances = instances
	instance_count = instances.size()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		for r in _owned:
			if r.is_valid():
				_rd.free_rid(r)


func _build() -> void:
	_built = true
	_rd = RenderingServer.get_rendering_device()
	var sf := load(SHADER) as RDShaderFile
	if sf == null:
		status = "нет шейдера"
		supported = false
		return
	var spirv := sf.get_spirv()
	for stage in [RenderingDevice.SHADER_STAGE_RAYGEN, RenderingDevice.SHADER_STAGE_MISS, RenderingDevice.SHADER_STAGE_CLOSEST_HIT]:
		var err := spirv.get_stage_compile_error(stage)
		if err != "":
			status = "ошибка шейдера: " + err
			push_error(status)
			supported = false
			return
	_shader = _rd.shader_create_from_spirv(spirv)
	if not _shader.is_valid():
		status = "шейдер лучей не создан"
		supported = false
		return
	# Один шейдер со всеми стадиями: конвейер сам берёт нужную стадию
	var ps := RDPipelineShader.new()
	ps.shader = _shader
	var hg := RDHitGroup.new()
	hg.closest_hit_shader = ps
	var raygen: Array[RDPipelineShader] = [ps]
	var miss: Array[RDPipelineShader] = [ps]
	var groups: Array[RDHitGroup] = [hg]
	_pipeline = _rd.raytracing_pipeline_create(raygen, miss, groups, 1)
	if not _pipeline.is_valid():
		status = "конвейер лучей не создан"
		supported = false
		return
	# Таблица попаданий: у всех сеток одна геометрия и одна группа попадания
	_hit_sbt = _rd.hit_sbt_create(_pipeline, 1)
	_hit_range = _rd.hit_sbt_range_alloc(_hit_sbt, 1)
	_rd.hit_sbt_range_update(_hit_sbt, _hit_range, 0, PackedInt32Array([0]))
	_owned.append_array([_hit_sbt, _pipeline, _shader])
	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	_sampler = _rd.sampler_create(ss)
	_owned.append(_sampler)

	var bits := RenderingDevice.BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT \
		| RenderingDevice.BUFFER_CREATION_DEVICE_ADDRESS_BIT
	var blas_list: Array[RID] = []
	var albedo := PackedFloat32Array()
	for m: Dictionary in _meshes:
		var verts: PackedVector3Array = m.v
		var idx: PackedInt32Array = m.i
		var c: Color = m.albedo
		albedo.append_array([c.r, c.g, c.b, float(m.get("emission", 0.0))])
		if verts.is_empty() or idx.size() < 3:
			blas_list.append(RID())
			continue
		var vb := _rd.vertex_buffer_create(verts.size() * 12, verts.to_byte_array(), bits)
		var ib := _rd.index_buffer_create(idx.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, idx.to_byte_array(), false, bits)
		var g := RDAccelerationStructureGeometry.new()
		g.flags = RenderingDevice.ACCELERATION_STRUCTURE_GEOMETRY_OPAQUE_BIT
		g.vertex_buffer = vb
		g.vertex_offset = 0
		g.vertex_stride = 12
		g.vertex_count = verts.size()
		g.vertex_format = RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
		g.index_buffer = ib
		g.index_offset = 0
		g.index_count = idx.size()
		var blas := _rd.blas_create([g], RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT)
		_rd.blas_build(blas)
		blas_list.append(blas)
		_owned.append_array([blas, vb, ib])
	var inst_list: Array[RDAccelerationStructureInstance] = []
	for e: Array in _instances:
		var b: RID = blas_list[e[0]]
		if not b.is_valid():
			continue
		var ai := RDAccelerationStructureInstance.new()
		ai.transform = e[1]
		ai.id = e[0]
		ai.mask = 0xFF
		ai.hit_sbt_range = _hit_range
		ai.flags = RenderingDevice.ACCELERATION_STRUCTURE_INSTANCE_TRIANGLE_FACING_CULL_DISABLE_BIT
		ai.blas = b
		inst_list.append(ai)
	if inst_list.is_empty():
		status = "нет геометрии"
		supported = false
		return
	_tlas = _rd.tlas_create(inst_list.size(), RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT)
	_rd.tlas_build(_tlas, inst_list)
	_owned.append(_tlas)
	_albedo_buf = _rd.storage_buffer_create(albedo.size() * 4, albedo.to_byte_array())
	_params_buf = _rd.uniform_buffer_create(256)
	if light_data.is_empty():
		light_data = PackedFloat32Array([0, -1000, 0, 0.1, 0, 0, 0, 0])
	_lights_buf = _rd.storage_buffer_create(light_data.size() * 4, light_data.to_byte_array())
	_owned.append_array([_albedo_buf, _params_buf, _lights_buf])
	instance_count = inst_list.size()
	status = "включены: сетки %d, экземпляры %d" % [_meshes.size(), inst_list.size()]
	active = true
	_meshes.clear()
	_instances.clear()


static func _put_mat(a: PackedFloat32Array, p: Projection) -> void:
	for col in [p.x, p.y, p.z, p.w]:
		a.append_array([col.x, col.y, col.z, col.w])


func _render_callback(type: int, data: RenderData) -> void:
	if type != effect_callback_type or not supported:
		return
	if not _built:
		_build()
	if not _tlas.is_valid():
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var sd := data.get_render_scene_data()
	if buffers == null or sd == null:
		return
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	_frame += 1
	var cam: Transform3D = sd.get_cam_transform()
	var p := PackedFloat32Array()
	_put_mat(p, sd.get_cam_projection().inverse())
	_put_mat(p, Projection(cam))
	var sd_dir := sun_dir.normalized()
	p.append_array([sd_dir.x, sd_dir.y, sd_dir.z, sun_energy])
	p.append_array([sun_color.r, sun_color.g, sun_color.b, 1.0])
	p.append_array([sky_zenith.r, sky_zenith.g, sky_zenith.b, 1.0])
	p.append_array([sky_horizon.r, sky_horizon.g, sky_horizon.b, 1.0])
	p.append_array([ao_radius, float(ao_rays), reflections, float(_frame % 4096)])
	p.append_array([float(size.x), float(size.y), ao_strength, reflection_distance])
	p.append_array([float(light_data.size() / 8), float(shadow_rays), 0.0, 0.0])
	_rd.buffer_update(_params_buf, 0, p.size() * 4, p.to_byte_array())

	for view in buffers.get_view_count():
		var color := buffers.get_color_layer(view)
		var depth := buffers.get_depth_layer(view)
		var nr := buffers.get_texture_slice("forward_clustered", "normal_roughness", view, 0, 1, 1)
		var u: Array[RDUniform] = []
		u.append(_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 0, [color]))
		u.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_sampler, depth]))
		u.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, [_sampler, nr]))
		u.append(_uniform(RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE, 3, [_tlas]))
		u.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 4, [_albedo_buf]))
		u.append(_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 5, [_params_buf]))
		u.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 6, [_lights_buf]))
		var uset := UniformSetCacheRD.get_cache(_shader, 0, u)
		var rl := _rd.raytracing_list_begin()
		_rd.raytracing_list_bind_raytracing_pipeline(rl, _pipeline)
		_rd.raytracing_list_bind_uniform_set(rl, uset, 0)
		_rd.raytracing_list_trace_rays(rl, 0, _hit_sbt, size.x, size.y, 1)
		_rd.raytracing_list_end()


static func _uniform(t: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = t
	u.binding = binding
	for r: RID in ids:
		u.add_id(r)
	return u
