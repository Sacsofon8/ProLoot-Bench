extends Control
## Лаунчер: выбор параметров прогона и последний результат.
## Запуск теста — новый процесс с нужным графическим API (его нельзя сменить на лету), лаунчер закрывается.
## После прогона бенчмарк снова открывает лаунчер с файлом результата.

const Presets := preload("res://scripts/presets.gd")

const BG := Color(0.071, 0.075, 0.082)
const PANEL := Color(0.106, 0.11, 0.122)
const LINE := Color(1, 1, 1, 0.08)
const TEXT := Color(0.93, 0.93, 0.94)
const MUTED := Color(0.6, 0.61, 0.64)
const ACCENT := Color(0.98, 0.8, 0.2)

var preset_box: OptionButton
var api_box: OptionButton
var rt_box: CheckBox
var particles: HSlider
var particles_lbl: Label
var vram: HSlider
var vram_lbl: Label
var duration_box: OptionButton
var display_box: OptionButton
var apis: Array[String] = []
var result_path := ""


func setup(result_file: String) -> void:
	result_path = result_file


func _ready() -> void:
	position = Vector2.ZERO
	size = get_viewport_rect().size
	get_viewport().size_changed.connect(func(): size = get_viewport_rect().size)
	var bg := ColorRect.new()
	bg.color = BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	center.add_child(row)
	row.add_child(_settings_panel())
	var res := _result_panel()
	if res != null:
		row.add_child(res)
	_on_preset(preset_box.selected)
	_on_api(api_box.selected)


func _panel(width: int) -> VBoxContainer:
	var pc := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.border_color = LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.set_content_margin_all(24)
	pc.add_theme_stylebox_override("panel", sb)
	pc.custom_minimum_size = Vector2(width, 0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	pc.add_child(v)
	return v


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _field(parent: VBoxContainer, title: String, control: Control) -> void:
	var h := HBoxContainer.new()
	var l := _label(title, 15, MUTED)
	l.custom_minimum_size = Vector2(170, 0)
	h.add_child(l)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(control)
	parent.add_child(h)


func _settings_panel() -> Control:
	var v := _panel(520)
	v.add_child(_label("ProLoot Bench", 28, TEXT))
	v.add_child(_label("Заводской квартал вечером после дождя", 15, MUTED))
	v.add_child(HSeparator.new())

	preset_box = OptionButton.new()
	for id in Presets.ALL:
		preset_box.add_item(Presets.ALL[id].name)
		preset_box.set_item_metadata(preset_box.item_count - 1, id)
	preset_box.select(1)
	preset_box.item_selected.connect(_on_preset)
	_field(v, "Пресет", preset_box)

	api_box = OptionButton.new()
	match OS.get_name():
		"Windows":
			# Vulkan по умолчанию: в Godot 4.7 он быстрее и стабильнее DirectX 12, и только на нём есть лучи
			apis = ["vulkan", "d3d12"]
		"macOS":
			apis = ["metal", "vulkan"]
		_:
			apis = ["vulkan"]
	var names := {"d3d12": "DirectX 12", "vulkan": "Vulkan", "metal": "Metal"}
	for a in apis:
		api_box.add_item(names[a])
	api_box.item_selected.connect(_on_api)
	_field(v, "Графический API", api_box)

	rt_box = CheckBox.new()
	rt_box.text = "Трассировка лучей (Vulkan, RTX 20+ / RX 6000+ / Arc)"
	rt_box.toggled.connect(_on_rt)
	_field(v, "Лучи", rt_box)

	var ph := HBoxContainer.new()
	particles = HSlider.new()
	particles.min_value = 0
	particles.max_value = 80000
	particles.step = 1000
	particles.custom_minimum_size = Vector2(220, 0)
	particles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	particles_lbl = _label("", 15, TEXT)
	particles_lbl.custom_minimum_size = Vector2(70, 0)
	particles.value_changed.connect(func(x): particles_lbl.text = "%d" % x)
	ph.add_child(particles)
	ph.add_child(particles_lbl)
	_field(v, "Листья и бумага", ph)

	var vh := HBoxContainer.new()
	vram = HSlider.new()
	vram.min_value = 0
	vram.max_value = 16
	vram.step = 1
	vram.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vram_lbl = _label("", 15, TEXT)
	vram_lbl.custom_minimum_size = Vector2(70, 0)
	vram.value_changed.connect(func(x): vram_lbl.text = "+%d ГБ" % x)
	vh.add_child(vram)
	vh.add_child(vram_lbl)
	_field(v, "Доп. видеопамять", vh)

	duration_box = OptionButton.new()
	for d in [30, 60, 120]:
		duration_box.add_item("%d с" % d)
		duration_box.set_item_metadata(duration_box.item_count - 1, d)
	duration_box.select(1)
	_field(v, "Длительность", duration_box)

	display_box = OptionButton.new()
	for d in ["Полный экран", "Окно 1920 × 1080", "Окно 2560 × 1440"]:
		display_box.add_item(d)
	_field(v, "Экран", display_box)

	v.add_child(HSeparator.new())
	var start := Button.new()
	start.text = "Запустить тест"
	start.custom_minimum_size = Vector2(0, 44)
	var sb := StyleBoxFlat.new()
	sb.bg_color = ACCENT
	sb.set_corner_radius_all(10)
	start.add_theme_stylebox_override("normal", sb)
	var sbh := sb.duplicate()
	sbh.bg_color = ACCENT.lightened(0.15)
	start.add_theme_stylebox_override("hover", sbh)
	start.add_theme_stylebox_override("pressed", sb)
	start.add_theme_color_override("font_color", Color(0.08, 0.08, 0.08))
	start.add_theme_color_override("font_hover_color", Color(0.08, 0.08, 0.08))
	start.add_theme_font_size_override("font_size", 17)
	start.pressed.connect(_start)
	v.add_child(start)
	v.add_child(_label("Esc во время теста — прервать", 13, MUTED))
	return v.get_parent()


func _result_panel() -> Control:
	if result_path == "" or not FileAccess.file_exists(result_path):
		return null
	var d = JSON.parse_string(FileAccess.get_file_as_string(result_path))
	if not d is Dictionary:
		return null
	var v := _panel(360)
	v.add_child(_label("Последний результат", 15, MUTED))
	v.add_child(_label("%d" % int(d.get("score", 0)), 44, ACCENT))
	v.add_child(_label("баллов", 15, MUTED))
	v.add_child(HSeparator.new())
	var rows := [
		["Средний FPS", "%.1f" % float(d.get("fps_avg", 0))],
		["1% low", "%.1f" % float(d.get("fps_1low", 0))],
		["0.1% low", "%.1f" % float(d.get("fps_01low", 0))],
		["Пресет", str(d.get("preset", ""))],
		["API", str(d.get("api", ""))],
		["Лучи", "да" if d.get("rt", false) else ("нет — " + str(d.get("rt_status", "")) if d.get("rt_requested", false) else "выключены")],
		["Частицы", "%d" % int(d.get("particles", 0))],
		["Видеокарта", str(d.get("adapter", ""))],
	]
	for r in rows:
		var h := HBoxContainer.new()
		var a := _label(r[0], 15, MUTED)
		a.custom_minimum_size = Vector2(130, 0)
		h.add_child(a)
		var b := _label(r[1], 15, TEXT)
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(b)
		v.add_child(h)
	if d.get("aborted", false):
		v.add_child(_label("Тест прерван", 14, Color(0.95, 0.45, 0.4)))
	return v.get_parent()


func _on_preset(i: int) -> void:
	var p: Dictionary = Presets.ALL[preset_box.get_item_metadata(i)]
	particles.value = p.get("debris", 8000)
	vram.value = p.get("vram_gb", 0.0)
	particles_lbl.text = "%d" % particles.value
	vram_lbl.text = "+%d ГБ" % vram.value


func _on_api(i: int) -> void:
	# Трассировка работает только на Vulkan: при другом API галочка снимается
	if apis[i] != "vulkan" and rt_box.button_pressed:
		rt_box.set_pressed_no_signal(false)


func _on_rt(on: bool) -> void:
	# Включили лучи — переключаемся на Vulkan
	if on and apis[api_box.selected] != "vulkan":
		var vk := apis.find("vulkan")
		if vk >= 0:
			api_box.select(vk)


func _start() -> void:
	var out := ProjectSettings.globalize_path("user://last_result.json")
	var args := PackedStringArray()
	if OS.has_feature("editor"):
		args.append_array(["--path", ProjectSettings.globalize_path("res://")])
	args.append_array(["--rendering-driver", apis[api_box.selected], "--"])
	args.append_array(["--preset", preset_box.get_item_metadata(preset_box.selected)])
	args.append_array(["--duration", str(duration_box.get_item_metadata(duration_box.selected))])
	args.append_array(["--particles", str(int(particles.value)), "--vram-gb", str(int(vram.value))])
	args.append_array(["--out", out, "--from-launcher"])
	if rt_box.button_pressed:
		args.append("--rt")
	match display_box.selected:
		1:
			args.append_array(["--windowed", "--size", "1920x1080"])
		2:
			args.append_array(["--windowed", "--size", "2560x1440"])
	OS.create_process(OS.get_executable_path(), args)
	get_tree().quit()
