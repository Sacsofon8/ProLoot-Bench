extends Node3D
## ProLoot Bench: пролёт камеры по вечернему промышленному городу и замер кадров.
##
## Запуск: ProLootBench.exe [--rendering-driver vulkan|d3d12|metal] -- [параметры]
##   --preset medium|high|ultra|4k|8k   качество и разрешение отрисовки
##   --duration 60                      длительность пролёта, с
##   --frames N                         ровно N кадров (самопроверка), время маршрута по кадрам
##   --windowed --size 1600x900         окно вместо полного экрана
##   --out result.json                  куда записать результат
##   --screenshot shot.png [--shot-at 0.3]  снимок в заданный момент маршрута
##   --at 0.4 --frames 12               камера стоит в точке маршрута, снимок на последнем кадре
##   --render-height 720                своё разрешение отрисовки вместо пресета
##   --vram-gb 12                       дополнительно занять видеопамять (ГБ) текстурами, которые читаются в кадре
##   --particles 20000                  число листьев и обрывков бумаги вместо пресета
##   --rt                               трассировка лучей (только Vulkan с ray query): RTAO и отражения
##   --no-overlay                       без панели показателей

const WARMUP_SEC := 2.0
const Presets := preload("res://scripts/presets.gd")
const City := preload("res://scripts/city.gd")
const RTEffect := preload("res://scripts/rt_effect.gd")
const Fx := preload("res://scripts/fx.gd")
const Launcher := preload("res://scripts/launcher.gd")
const SKY := preload("res://shaders/sky_evening.gdshader")
## Направление на только что севшее солнце: на востоке, по ходу камеры, чтобы зарево отражалось в мокрой мостовой
const SUN_DIR := Vector3(0.96, 0.03, 0.28)

var opts := {
	"preset": "high", "duration": 60.0, "frames": 0, "out": "", "screenshot": "", "shot_at": 0.3,
	"windowed": false, "size": Vector2i(1920, 1080), "overlay": true, "at": -1.0, "render_height": 0, "rt": false, "vram_gb": -1.0, "particles": -1, "from_launcher": false, "launcher_result": "",
}
var preset: Dictionary
var cam: Camera3D
var sun: DirectionalLight3D
var rt: CompositorEffect
var city: Node3D
var fx: Node3D
var overlay: Label
var path: PackedVector3Array
var look: PackedVector3Array

var start_us := 0
var last_us := 0
var frame := 0
var times := PackedFloat64Array()        # время кадров после прогрева, мс
var graph := PackedFloat64Array()        # средний FPS по полусекундам
var graph_acc := 0.0
var graph_n := 0
var graph_t := 0.0
var shot_done := false
var finished := false
var overlay_t := 0.0
var window_frames := 0
## Прогрев шейдеров до замера: камера проходит весь маршрут по точкам, чтобы все материалы и конвейеры
## собрались заранее. Особенно важно для DirectX 12, где сборка конвейера на лету даёт сильные рывки.
const PREWARM_FRAMES := 48
var prewarm_left := 0


func _ready() -> void:
	_parse_args()
	# Без параметров (двойной щелчок по программе) — открываем лаунчер
	var user_args := OS.get_cmdline_user_args()
	if user_args.is_empty() or opts.launcher_result != "":
		_show_launcher()
		return
	# Лучи есть только на Vulkan: если тест запросили с лучами на другом API, перезапускаемся на Vulkan
	if opts.rt and RenderingServer.get_current_rendering_driver_name() != "vulkan" and not OS.has_feature("editor"):
		var args := PackedStringArray(["--rendering-driver", "vulkan", "--"])
		args.append_array(OS.get_cmdline_user_args())
		print("bench: лучи работают только на Vulkan — перезапуск с Vulkan")
		OS.create_process(OS.get_executable_path(), args)
		finished = true
		get_tree().quit()
		return
	preset = Presets.get_preset(opts.preset)
	_setup_window()
	city = City.new()
	city.pom_steps = preset.get("pom", 24)
	add_child(city)
	city.build(preset)
	fx = Fx.new()
	add_child(fx)
	fx.build(city, preset, opts.particles if opts.particles >= 0 else int(preset.get("debris", 8000)))
	var vram_gb: float = opts.vram_gb if opts.vram_gb >= 0.0 else float(preset.get("vram_gb", 0.0))
	if vram_gb > 0.0:
		print("bench: нагрузка на видеопамять — текстур ", city.apply_vram_load(vram_gb))
	_setup_environment()
	_setup_sun()
	cam = Camera3D.new()
	cam.fov = 62.0
	cam.near = 0.1
	cam.far = 2500.0
	add_child(cam)
	cam.make_current()
	if opts.rt:
		_setup_rt()
	path = city.camera_path()
	look = city.camera_targets()
	if opts.overlay:
		_setup_overlay()
	Engine.max_fps = 0
	if opts.frames == 0 and opts.at < 0.0:
		prewarm_left = PREWARM_FRAMES
	start_us = Time.get_ticks_usec()
	last_us = start_us
	print("bench: ready, preset=%s driver=%s adapter=%s" % [opts.preset, RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name()])


func _show_launcher() -> void:
	finished = true
	var w := get_window()
	w.mode = Window.MODE_WINDOWED
	w.size = Vector2i(1180, 760)
	w.move_to_center()
	get_viewport().scaling_3d_scale = 1.0
	var layer := CanvasLayer.new()
	add_child(layer)
	var l := Launcher.new()
	l.setup(opts.launcher_result)
	layer.add_child(l)
	if opts.screenshot != "":
		for i in 8:
			await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(opts.screenshot)
		get_tree().quit()


func _parse_args() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k: String = a[i]
		var v: String = a[i + 1] if i + 1 < a.size() else ""
		var used := true
		match k:
			"--preset": opts.preset = v
			"--duration": opts.duration = float(v)
			"--frames": opts.frames = int(v)
			"--out": opts.out = v
			"--screenshot": opts.screenshot = v
			"--shot-at": opts.shot_at = float(v)
			"--at": opts.at = float(v)
			"--vram-gb": opts.vram_gb = float(v)
			"--particles": opts.particles = int(v)
			"--render-height": opts.render_height = int(v)
			"--size":
				var p := v.split("x")
				if p.size() == 2:
					opts.size = Vector2i(int(p[0]), int(p[1]))
			"--windowed":
				opts.windowed = true
				used = false
			"--rt":
				opts.rt = true
				used = false
			"--from-launcher":
				opts.from_launcher = true
				used = false
			"--launcher-result": opts.launcher_result = v
			"--no-overlay":
				opts.overlay = false
				used = false
			_:
				used = false
		i += 2 if used else 1


func _setup_window() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if opts.windowed:
		# Окно не больше экрана: окно крупнее монитора роняет DirectX 12 на создании swapchain.
		# Нужное разрешение отрисовки всё равно получается через масштаб 3D ниже.
		var usable := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
		var sz: Vector2i = opts.size
		if usable.size.x > 0 and (sz.x > usable.size.x or sz.y > usable.size.y):
			var k := minf(float(usable.size.x) / sz.x, float(usable.size.y) / sz.y)
			sz = Vector2i(int(sz.x * k), int(sz.y * k))
			print("bench: окно %s больше экрана, уменьшено до %s" % [opts.size, sz])
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(sz)
		DisplayServer.window_set_position(usable.position + (usable.size - sz) / 2)
		opts.size = sz
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
	DisplayServer.mouse_set_mode(DisplayServer.MOUSE_MODE_HIDDEN)
	# Отрисовка в разрешении пресета независимо от размера окна (как в Superposition):
	# 4K на мониторе 1080p — это масштаб 3D 2.0
	var vp := get_viewport()
	var win_h: int = DisplayServer.window_get_size().y if not opts.windowed else opts.size.y
	var target_h: int = opts.render_height if opts.render_height > 0 else preset.render_height
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = clampf(float(target_h) / maxf(1.0, float(win_h)), 0.25, 2.0)
	vp.msaa_3d = preset.msaa
	vp.use_taa = preset.taa
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.mesh_lod_threshold = preset.lod_threshold
	RenderingServer.directional_shadow_atlas_set_size(preset.shadow_size, true)
	vp.positional_shadow_atlas_size = preset.shadow_size
	vp.positional_shadow_atlas_16_bits = false
	# 4 крупных слота для ближних фонарей, остальные мельче: до 100 теней от фонарей одновременно
	vp.positional_shadow_atlas_quad_0 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_4
	vp.positional_shadow_atlas_quad_1 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_16
	vp.positional_shadow_atlas_quad_2 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_16
	vp.positional_shadow_atlas_quad_3 = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_64


func _setup_environment() -> void:
	# Вечер после дождя: небо ещё светится у горизонта, основной свет — фонари, воздух влажный
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	sm.shader = SKY
	sm.set_shader_parameter("sun_dir", SUN_DIR)
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_energy = 1.8
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.35
	env.glow_enabled = true
	env.glow_intensity = 0.8
	env.glow_bloom = 0.08
	env.glow_hdr_threshold = 1.0
	env.ssao_enabled = preset.ssao
	env.ssao_radius = 1.5
	env.ssao_intensity = 2.0
	env.ssil_enabled = preset.ssil
	env.ssr_enabled = preset.ssr
	env.ssr_max_steps = preset.get("ssr_steps", 128)
	env.ssr_fade_in = 0.04
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.3
	env.sdfgi_enabled = preset.sdfgi
	env.sdfgi_cascades = 6
	env.sdfgi_use_occlusion = true
	env.sdfgi_energy = 1.2
	# Влажная дымка: объёмный туман рядом (ореолы фонарей, лучи в проходах) и воздушная перспектива вдали —
	# дальние корпуса и трубы растворяются в цвете неба у горизонта
	env.volumetric_fog_enabled = preset.volumetric_fog
	env.volumetric_fog_density = 0.006
	env.volumetric_fog_albedo = Color(0.78, 0.8, 0.88)
	env.volumetric_fog_emission = Color(0.012, 0.012, 0.02)
	env.volumetric_fog_length = 260.0
	env.volumetric_fog_detail_spread = 1.6
	env.volumetric_fog_anisotropy = 0.55
	env.volumetric_fog_ambient_inject = 0.12
	env.volumetric_fog_sky_affect = 0.6
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.fog_enabled = true
	# дымка по глубине: вблизи воздух чистый, с 50 м даль уходит в цвет неба у горизонта
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = 50.0
	env.fog_depth_end = 520.0
	env.fog_depth_curve = 1.6
	env.fog_light_color = Color(0.34, 0.28, 0.38)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.4
	env.fog_density = 0.85
	env.fog_aerial_perspective = 0.85
	env.fog_sky_affect = 0.25
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.06
	var we := WorldEnvironment.new()
	we.name = "Env"
	we.environment = env
	add_child(we)


func _setup_rt() -> void:
	rt = RTEffect.new()
	if not rt.supported:
		print("bench: RT недоступен — ", rt.status)
		return
	var t0 := Time.get_ticks_msec()
	var sc: Array = city.rt_scene()
	rt.set_scene(sc[0], sc[1])
	rt.ao_rays = preset.get("rt_rays", 2)
	rt.light_data = city.rt_lights()
	rt.sun_dir = sun.global_transform.basis.z
	rt.sun_energy = sun.light_energy
	rt.sun_color = sun.light_color
	var comp := Compositor.new()
	comp.compositor_effects = [rt]
	cam.compositor = comp
	# RT заменяет экранные AO и отражения
	var env := (get_node("Env") as WorldEnvironment).environment
	env.ssao_enabled = false
	env.ssr_enabled = false
	print("bench: RT — сеток %d, экземпляров %d, подготовка %d мс" % [sc[0].size(), sc[1].size(), Time.get_ticks_msec() - t0])


func _setup_sun() -> void:
	# Солнце уже за горизонтом: слабый холодный свет неба сверху-сбоку, тени мягкие
	sun = DirectionalLight3D.new()
	var dir_to_light := Vector3(SUN_DIR.x * 0.6, 0.55, SUN_DIR.z * 0.6 + 0.3).normalized()
	add_child(sun)
	sun.look_at_from_position(Vector3.ZERO, -dir_to_light, Vector3.UP)
	sun.light_color = Color(0.62, 0.68, 0.9)
	sun.light_energy = 0.8
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 300.0
	sun.light_volumetric_fog_energy = 0.2
	sun.shadow_blur = 3.0
	sun.light_angular_distance = 9.0


func _setup_overlay() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.07, 0.75)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(14)
	panel.add_theme_stylebox_override("panel", sb)
	panel.position = Vector2(16, 16)
	overlay = Label.new()
	overlay.add_theme_font_size_override("font_size", 15)
	overlay.add_theme_color_override("font_color", Color(0.93, 0.93, 0.93))
	panel.add_child(overlay)
	layer.add_child(panel)


func _process(_delta: float) -> void:
	if finished:
		return
	if prewarm_left > 0:
		var k := PREWARM_FRAMES - prewarm_left
		_place_camera(float(k) / float(PREWARM_FRAMES - 1))
		city.update_shadows(cam.global_transform)
		fx.update(0.0)
		if overlay != null:
			overlay.text = "ProLoot Bench\nПодготовка шейдеров… %d%%" % int(100.0 * k / PREWARM_FRAMES)
		prewarm_left -= 1
		if prewarm_left == 0:
			start_us = Time.get_ticks_usec()
			last_us = start_us
			overlay_t = 0.0
		return
	var now := Time.get_ticks_usec()
	var dt_ms := (now - last_us) / 1000.0
	last_us = now
	var elapsed := (now - start_us) / 1e6

	# Время маршрута: по кадрам (самопроверка) или по часам
	var t: float
	if opts.at >= 0.0:
		t = opts.at
	elif opts.frames > 0:
		t = float(frame) / maxf(1.0, float(opts.frames - 1))
	else:
		t = clampf((elapsed - WARMUP_SEC) / opts.duration, 0.0, 1.0)
	_place_camera(t)
	if frame % 4 == 0:
		city.update_shadows(cam.global_transform)
	# Ветер зависит от времени прогона: в режиме кадров — от номера кадра, иначе от часов
	fx.update(float(frame) / 60.0 if opts.frames > 0 else elapsed)

	var measuring: bool = opts.frames > 0 or elapsed >= WARMUP_SEC
	if measuring and frame > 0:
		times.append(dt_ms)
		graph_acc += dt_ms
		graph_n += 1
		graph_t += dt_ms / 1000.0
		if graph_t >= 0.5:
			graph.append(1000.0 * graph_n / graph_acc)
			graph_acc = 0.0
			graph_n = 0
			graph_t = 0.0
	frame += 1
	window_frames += 1

	if overlay != null and elapsed - overlay_t >= 0.25:
		var fps := window_frames / maxf(0.001, elapsed - overlay_t)
		var vram := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1073741824.0
		var rt_on: bool = rt != null and rt.active
		var rt_txt := ""
		if rt_on:
			rt_txt = " · трассировка лучей"
		elif opts.rt and (rt == null or not rt.supported):
			rt_txt = " · лучи недоступны: " + (rt.status if rt != null else "нет данных")
		overlay.text = "ProLoot Bench · %s%s\n%.0f FPS   %.1f мс\n%s\nВидеопамять: %.1f ГБ\nОбъектов в кадре: %d" % [
			RenderingServer.get_current_rendering_driver_name(), rt_txt,
			fps, 1000.0 / maxf(fps, 0.001),
			RenderingServer.get_video_adapter_name(), vram,
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)]
		overlay_t = elapsed
		window_frames = 0

	var shoot: bool = (frame >= opts.frames - 1) if (opts.at >= 0.0 and opts.frames > 0) else (t >= opts.shot_at)
	if opts.screenshot != "" and not shot_done and shoot:
		shot_done = true
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png(opts.screenshot)

	var done: bool = (opts.frames > 0 and frame >= opts.frames) or (opts.frames == 0 and t >= 1.0)
	if done or Input.is_key_pressed(KEY_ESCAPE):
		finished = true
		_finish(not done)


func _place_camera(t: float) -> void:
	var p := _sample(path, t)
	var target: Vector3
	if look.size() == path.size():
		target = _sample(look, t)
	else:
		target = _sample(path, minf(1.0, t + 0.01)) + Vector3(0, -0.6, 0)
	cam.global_position = p
	if target.distance_squared_to(p) > 1e-4:
		cam.look_at(target, Vector3.UP)


func _sample(pts: PackedVector3Array, t: float) -> Vector3:
	# Сплайн Катмулла — Рома по опорным точкам
	var n := pts.size()
	var f := clampf(t, 0.0, 1.0) * (n - 1)
	var i := mini(int(f), n - 2)
	var u := f - i
	var p0 := pts[maxi(i - 1, 0)]
	var p1 := pts[i]
	var p2 := pts[i + 1]
	var p3 := pts[mini(i + 2, n - 1)]
	var u2 := u * u
	var u3 := u2 * u
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * u + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u3)


func _finish(aborted: bool) -> void:
	var r := {
		"app": "ProLoot Bench", "version": ProjectSettings.get_setting("application/config/version", "0.1.0"),
		"api": RenderingServer.get_current_rendering_driver_name(), "adapter": RenderingServer.get_video_adapter_name(),
		"vendor": RenderingServer.get_video_adapter_vendor(), "preset": opts.preset,
		"render_height": preset.render_height, "aborted": aborted, "frames": times.size(),
		"particles": fx.count,
		"rt": rt != null and rt.active, "rt_requested": opts.rt,
		"rt_status": rt.status if rt != null else ("не включены" if not opts.rt else "нет данных"),
		"vram_used_mb": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0),
	}
	if times.size() > 0:
		var total := 0.0
		for x in times:
			total += x
		var sorted_t := times.duplicate()
		sorted_t.sort()
		var n := sorted_t.size()
		r["fps_avg"] = snappedf(1000.0 * n / total, 0.01)
		r["fps_1low"] = snappedf(_low(sorted_t, 0.01), 0.01)
		r["fps_01low"] = snappedf(_low(sorted_t, 0.001), 0.01)
		r["frame_ms_median"] = snappedf(sorted_t[n / 2], 0.001)
		r["fps_min"] = snappedf(1000.0 / sorted_t[n - 1], 0.01)
		r["fps_max"] = snappedf(1000.0 / sorted_t[0], 0.01)
		r["score"] = int(round(r["fps_avg"] * 100.0))
		r["fps_graph"] = Array(graph)
	var text := JSON.stringify(r, "  ")
	print(text)
	if opts.out != "":
		var f := FileAccess.open(opts.out, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
	if opts.from_launcher:
		var args := PackedStringArray()
		if OS.has_feature("editor"):
			args.append_array(["--path", ProjectSettings.globalize_path("res://")])
		args.append_array(["--", "--launcher-result", opts.out])
		OS.create_process(OS.get_executable_path(), args)
	get_tree().quit(0 if not aborted else 2)


func _low(sorted_t: PackedFloat64Array, share: float) -> float:
	# Средний FPS по самой медленной доле кадров
	var n := sorted_t.size()
	var k := maxi(1, int(n * share))
	var s := 0.0
	for i in range(n - k, n):
		s += sorted_t[i]
	return 1000.0 * k / s
