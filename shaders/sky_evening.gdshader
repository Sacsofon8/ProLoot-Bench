// ProLoot Bench: небо вечера после дождя.
// Солнце только что село: у горизонта в его стороне тёплое зарево, к зениту глубокий синий.
// Рваные дождевые облака — слой шума на высоте, плывут по ветру и подсвечены снизу закатом и городом.
shader_type sky;
render_mode use_half_res_pass;

uniform vec3 zenith : source_color = vec3(0.035, 0.06, 0.13);
uniform vec3 mid : source_color = vec3(0.16, 0.18, 0.30);
uniform vec3 glow : source_color = vec3(1.0, 0.42, 0.18);
uniform vec3 city_glow : source_color = vec3(0.55, 0.32, 0.16);
uniform vec3 cloud_dark : source_color = vec3(0.05, 0.055, 0.08);
uniform vec3 cloud_lit : source_color = vec3(0.95, 0.45, 0.25);
uniform float coverage = 0.52;
uniform float energy = 1.0;
uniform vec3 sun_dir = vec3(0.96, 0.03, 0.28);

global uniform vec4 plb_wind;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 r = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 6; i++) {
		v += a * noise(p);
		p = r * p * 2.03 + 11.7;
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	vec3 s = normalize(sun_dir);
	float h = d.y;
	float toward = max(dot(normalize(vec3(d.x, 0.0, d.z)), normalize(vec3(s.x, 0.0, s.z))), 0.0);

	// Небо: синий градиент, зарево со стороны заката, тёплая засветка города у горизонта
	vec3 c = mix(mid, zenith, smoothstep(0.0, 0.6, h));
	float g = exp(-max(h, 0.0) * 9.0) * pow(toward, 3.0);
	c += glow * g * 1.6;
	c += city_glow * exp(-abs(h) * 22.0) * 0.5;
	// звёзды в разрывах у зенита
	if (!AT_CUBEMAP_PASS && h > 0.25) {
		vec2 sp = d.xz / (d.y + 0.2) * 420.0;
		float st = step(0.9985, hash(floor(sp)));
		c += vec3(st) * smoothstep(0.25, 0.6, h) * 0.6;
	}

	// Облака: проекция на плоскость на высоте, сдвиг по ветру
	if (h > 0.0) {
		vec2 p = d.xz / (h + 0.08) * 1.6;
		vec2 drift = plb_wind.xy * plb_wind.w * 0.012;
		float base = fbm(p + drift);
		float detail = fbm(p * 3.1 + drift * 1.8);
		float dens = smoothstep(coverage, coverage + 0.22, base * 0.75 + detail * 0.35);
		dens *= smoothstep(0.0, 0.08, h);
		// снизу облака подсвечены закатом со стороны солнца и городом
		float lit = g * 2.2 + exp(-h * 6.0) * 0.25;
		float thick = smoothstep(0.4, 0.9, base);
		vec3 cc = mix(cloud_lit * lit, cloud_dark, thick * 0.7);
		cc += cloud_dark;
		c = mix(c, cc, dens * 0.92);
	}
	// Ниже горизонта — тёмная дымка
	c = mix(c, mid * 0.35 + city_glow * 0.08, smoothstep(0.0, -0.12, h));
	COLOR = c * energy;
}
