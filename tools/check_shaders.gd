extends SceneTree
## Проверка шейдера лучей без видеокарты: SPIR-V собирается при импорте, здесь выводим ошибки и размер стадий.

func _init() -> void:
	var sf := load("res://shaders/rt_pipeline.glsl") as RDShaderFile
	if sf == null:
		print("check: rt_pipeline.glsl не загрузился")
		quit(1)
		return
	var sp := sf.get_spirv()
	var ok := true
	for st in [RenderingDevice.SHADER_STAGE_RAYGEN, RenderingDevice.SHADER_STAGE_MISS, RenderingDevice.SHADER_STAGE_CLOSEST_HIT]:
		var err := sp.get_stage_compile_error(st)
		print("check: стадия %d — %d байт SPIR-V%s" % [st, sp.get_stage_bytecode(st).size(), (", ошибка: " + err) if err != "" else ""])
		if err != "" or sp.get_stage_bytecode(st).is_empty():
			ok = false
	print("check: ", "OK" if ok else "FAIL")
	quit(0 if ok else 1)
