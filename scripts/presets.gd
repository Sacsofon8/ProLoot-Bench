extends RefCounted
## Пресеты качества: разрешение отрисовки и набор эффектов.

const ALL := {
	"medium": {
		"name": "1080p Средний", "render_height": 1080, "shadow_size": 4096, "msaa": Viewport.MSAA_DISABLED, "taa": true,
		"ssao": true, "ssil": false, "ssr": false, "sdfgi": false, "volumetric_fog": true,
		"lights": 60, "light_shadows": 4, "density": 0.6, "rt_rays": 1, "debris": 6000, "decals": 0.5, "pom": 12, "smoke": 0.5, "ssr_steps": 64, "probes": false, "lod_threshold": 2.0,
	},
	"high": {
		"name": "1080p Высокий", "render_height": 1080, "shadow_size": 8192, "msaa": Viewport.MSAA_DISABLED, "taa": true,
		"ssao": true, "ssil": true, "ssr": true, "sdfgi": true, "volumetric_fog": true,
		"lights": 120, "light_shadows": 16, "density": 1.0, "rt_rays": 2, "debris": 15000, "decals": 1.0, "pom": 24, "smoke": 1.0, "ssr_steps": 128, "probes": true, "lod_threshold": 1.0,
	},
	"ultra": {
		"name": "1440p Ультра", "render_height": 1440, "shadow_size": 8192, "msaa": Viewport.MSAA_DISABLED, "taa": true,
		"ssao": true, "ssil": true, "ssr": true, "sdfgi": true, "volumetric_fog": true,
		"lights": 180, "light_shadows": 32, "density": 1.0, "rt_rays": 4, "debris": 30000, "decals": 1.0, "pom": 32, "smoke": 1.5, "ssr_steps": 256, "probes": true, "lod_threshold": 0.5,
	},
	"4k": {
		"name": "4K Оптимизированный", "render_height": 2160, "shadow_size": 8192, "msaa": Viewport.MSAA_DISABLED, "taa": true,
		"ssao": true, "ssil": true, "ssr": true, "sdfgi": true, "volumetric_fog": true,
		"lights": 180, "light_shadows": 32, "density": 1.0, "rt_rays": 2, "debris": 30000, "decals": 1.0, "pom": 32, "smoke": 1.5, "ssr_steps": 192, "probes": true, "lod_threshold": 0.5,
	},
	"8k": {
		"name": "8K Оптимизированный", "render_height": 4320, "shadow_size": 8192, "msaa": Viewport.MSAA_DISABLED, "taa": true,
		"ssao": true, "ssil": true, "ssr": true, "sdfgi": true, "volumetric_fog": true,
		"lights": 180, "light_shadows": 48, "density": 1.0, "rt_rays": 1, "debris": 30000, "decals": 1.0, "pom": 32, "smoke": 1.5, "ssr_steps": 192, "probes": true, "lod_threshold": 0.5,
	},
	"extreme": {
		"name": "8K Экстрим · 16 ГБ", "render_height": 4320, "shadow_size": 8192, "msaa": Viewport.MSAA_DISABLED, "taa": true,
		"ssao": true, "ssil": true, "ssr": true, "sdfgi": true, "volumetric_fog": true,
		"lights": 180, "light_shadows": 64, "density": 1.0, "rt_rays": 1, "debris": 60000, "decals": 1.0, "pom": 48, "smoke": 2.0, "ssr_steps": 256, "probes": true, "lod_threshold": 0.5, "vram_gb": 12.0,
	},
}


static func get_preset(id: String) -> Dictionary:
	return ALL.get(id, ALL["high"])
