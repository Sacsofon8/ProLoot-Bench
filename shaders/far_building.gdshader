// ProLoot Bench: дальние корпуса — тёмный кирпич и редкие огни окон по сетке этажей.
// Геометрия — простые коробки; окна рисуются процедурно по мировым координатам, в дымке читаются огоньками.
shader_type spatial;
render_mode diffuse_burley;

uniform vec3 wall : source_color = vec3(0.16, 0.085, 0.06);
uniform vec3 warm : source_color = vec3(1.0, 0.68, 0.38);
uniform vec3 cool : source_color = vec3(0.7, 0.85, 1.0);
uniform float lit = 0.1;
uniform float glow = 2.5;

varying vec3 wpos;
varying vec3 wnrm;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	ALBEDO = wall;
	ROUGHNESS = 0.85;
	if (abs(wnrm.y) < 0.5) {
		// координата вдоль стены и высота: модуль 3 × 3 м, окно 1.6 × 1.8 м посередине
		float u = abs(wnrm.x) > 0.5 ? wpos.z : wpos.x;
		vec2 cell = vec2(u, wpos.y) / 3.0;
		vec2 f = fract(cell);
		vec2 id = floor(cell);
		float win = step(0.23, f.x) * step(f.x, 0.77) * step(0.25, f.y) * step(f.y, 0.85) * step(1.0, id.y);
		float h = hash(vec3(id, floor(u / 41.0) + sign(wnrm.x + wnrm.z) * 7.0));
		float on = step(1.0 - lit, h);
		vec3 tone = h > 1.0 - lit * 0.4 ? cool : warm;
		ALBEDO = mix(wall, vec3(0.02), win);
		ROUGHNESS = mix(0.85, 0.1, win);
		EMISSION = tone * on * win * glow * (0.6 + 0.4 * fract(h * 13.0));
	}
}
