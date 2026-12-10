// ProLoot Bench: мокрая земля после дождя.
// Рельеф параллаксом по карте высот (камни мостовой объёмные), вода затекает в швы между камнями,
// а в низинах шумовой маски собираются лужи с гладкой зеркальной поверхностью и лёгкой рябью от ветра.
// UV берутся из мировых координат XZ: материал рассчитан на горизонтальные поверхности.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D arm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D height_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D puddle_noise : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_noise : hint_normal, filter_linear_mipmap, repeat_enable;

uniform float tile = 2.5;              // метров на повтор текстуры
uniform float height_scale = 0.05;     // глубина рельефа, м
uniform int pom_steps = 24;
uniform float rough_mul = 1.0;
uniform float wetness = 0.8;           // насколько мокрая поверхность вне луж
uniform float puddles = 0.5;           // доля площади под лужами, 0..1
uniform float puddle_scale = 0.045;    // повторов маски луж на метр
uniform float gap_water = 0.6;         // вода в швах
uniform vec3 water_tint : source_color = vec3(0.06, 0.06, 0.055);

global uniform vec4 plb_wind;          // xy — направление и сила ветра, z — порыв, w — время

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = wpos.xz / tile;
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	// Направление на камеру в мире; касательное пространство горизонтали: T = +X, B = −Z, N = +Y
	vec3 v = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	vec3 vt = vec3(v.x, -v.z, v.y);

	// Параллакс с перекрытием: шагаем от верха рельефа вниз, пока не упрёмся в камень
	float steps = mix(float(pom_steps), 6.0, clamp(vt.z, 0.0, 1.0));
	float layer = 1.0 / steps;
	vec2 shift = vt.xy / max(vt.z, 0.12) * (height_scale / tile);
	vec2 duv = vec2(shift.x, -shift.y) * layer;
	vec2 cuv = uv;
	float cur = 1.0;
	float h = textureGrad(height_tex, cuv, dx, dy).r;
	float prev_h = h;
	for (int i = 0; i < 48; i++) {
		if (float(i) >= steps || cur <= h) {
			break;
		}
		prev_h = h;
		cuv -= duv;
		cur -= layer;
		h = textureGrad(height_tex, cuv, dx, dy).r;
	}
	// уточнение между двумя последними шагами
	float after = h - cur;
	float before = prev_h - (cur + layer);
	float w = after / (after - before + 1e-5);
	cuv = mix(cuv, cuv + duv, clamp(w, 0.0, 1.0));
	h = textureGrad(height_tex, cuv, dx, dy).r;

	vec3 albedo = textureGrad(albedo_tex, cuv, dx, dy).rgb;
	vec3 arm = textureGrad(arm_tex, cuv, dx, dy).rgb;
	vec3 nm = textureGrad(normal_tex, cuv, dx, dy).rgb * 2.0 - 1.0;

	// Маска луж: крупный шум; там, где уровень воды выше камня, — вода
	float n = texture(puddle_noise, wpos.xz * puddle_scale).r;
	float level = (n - (1.0 - puddles)) * 2.2;
	float water = smoothstep(0.0, 0.05, level - h);
	float gaps = smoothstep(0.35, 0.12, h) * gap_water;
	float wet = clamp(max(wetness, max(water, gaps)), 0.0, 1.0);

	// Мокрый материал темнее и глаже; в луже — тёмная вода с почти зеркальной поверхностью
	albedo *= mix(1.0, 0.5, wet);
	albedo = mix(albedo, albedo * water_tint * 4.0, water * 0.85);
	float rough = arm.g * rough_mul;
	rough = mix(rough, rough * 0.35, wet);
	rough = mix(rough, 0.03, max(water, gaps * 0.6));

	vec2 wind_dir = plb_wind.xy;
	float t = plb_wind.w;
	vec2 rip_uv = wpos.xz * 0.7 + wind_dir * t * 0.25;
	vec3 rip = texture(ripple_noise, rip_uv).rgb * 2.0 - 1.0;
	vec3 rip2 = texture(ripple_noise, wpos.xz * 1.9 - wind_dir.yx * t * 0.4).rgb * 2.0 - 1.0;
	vec3 flat_n = normalize(vec3((rip.xy + rip2.xy) * (0.04 + 0.08 * plb_wind.z), 1.0));
	vec3 ts_n = normalize(mix(nm, flat_n, water));
	ts_n = normalize(mix(ts_n, vec3(0.0, 0.0, 1.0), gaps * 0.5));
	vec3 wn = normalize(vec3(ts_n.x, ts_n.z, -ts_n.y));

	ALBEDO = albedo;
	ROUGHNESS = clamp(rough, 0.02, 1.0);
	METALLIC = 0.0;
	SPECULAR = mix(0.5, 0.6, water);
	AO = mix(arm.r, 1.0, water);
	AO_LIGHT_AFFECT = 0.4;
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
}
