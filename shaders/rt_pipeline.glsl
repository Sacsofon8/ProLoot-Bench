#[raygen]
#version 460
// ProLoot Bench: трассировка лучей конвейером Vulkan Ray Tracing (raygen / miss / closest hit).
// Затенение окружающим светом (RTAO) и отражения поверх готового кадра, до прозрачных объектов и неба.
// Godot 4.7 даёт из ray tracing только конвейер: ray query в вычислительных шейдерах не включается.
#extension GL_EXT_ray_tracing : require

layout(rgba16f, set = 0, binding = 0) uniform restrict image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D nr_tex;
layout(set = 0, binding = 3) uniform accelerationStructureEXT tlas;
layout(set = 0, binding = 4, std430) restrict readonly buffer Albedo {
	vec4 albedo[];
};
// Фонари для освещения точек, куда попал отражённый луч: по две vec4 на источник
// (позиция и радиус; цвет и сила)
layout(set = 0, binding = 6, std430) restrict readonly buffer Lights {
	vec4 lights[];
};
layout(set = 0, binding = 5, std140) uniform Params {
	mat4 inv_proj;       // клип (GL) → вид
	mat4 cam;            // вид → мир
	vec4 sun_dir;        // xyz — направление на солнце, w — сила
	vec4 sun_color;
	vec4 sky_zenith;
	vec4 sky_horizon;
	vec4 settings;       // x — радиус AO, y — лучей AO, z — сила отражений, w — номер кадра
	vec4 size;           // ширина, высота, сила AO, дальность отражений
	vec4 extra;          // x — число фонарей, y — лучей тени к фонарю в точке отражения
} p;

// Результат луча: расстояние до попадания (−1 — промах) и номер сетки
struct Hit {
	float t;
	int id;
};
layout(location = 0) rayPayloadEXT Hit hit;

uint hash(uint x) {
	x ^= x >> 16; x *= 0x7feb352dU;
	x ^= x >> 15; x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

float rnd(inout uint s) {
	s = hash(s);
	return float(s) / 4294967295.0;
}

vec3 cosine_dir(vec3 n, inout uint s) {
	float u = rnd(s), v = rnd(s);
	float r = sqrt(u), phi = 6.2831853 * v;
	vec3 t = normalize(abs(n.y) < 0.99 ? cross(n, vec3(0, 1, 0)) : cross(n, vec3(1, 0, 0)));
	vec3 b = cross(n, t);
	return normalize(t * (r * cos(phi)) + b * (r * sin(phi)) + n * sqrt(max(0.0, 1.0 - u)));
}

bool occluded(vec3 o, vec3 d, float tmax) {
	// первое попадание обрывает луч, шейдер попадания не нужен: промах сбросит t в −1
	hit.t = 1.0;
	traceRayEXT(tlas, gl_RayFlagsTerminateOnFirstHitEXT | gl_RayFlagsOpaqueEXT | gl_RayFlagsSkipClosestHitShaderEXT,
			0xFF, 0, 1, 0, o, 0.02, d, tmax, 0);
	return hit.t >= 0.0;
}

vec3 sky(vec3 d) {
	float h = clamp(d.y, 0.0, 1.0);
	return mix(p.sky_horizon.rgb, p.sky_zenith.rgb, sqrt(h));
}

void main() {
	ivec2 px = ivec2(gl_LaunchIDEXT.xy);
	ivec2 sz = ivec2(p.size.xy);
	if (px.x >= sz.x || px.y >= sz.y) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / vec2(sz);
	float depth = texelFetch(depth_tex, px, 0).r;
	if (depth <= 0.0) {
		return; // небо: в Godot глубина обратная, дальняя плоскость — 0
	}
	// Обратная глубина Vulkan → NDC OpenGL, ось Y перевёрнута
	vec4 ndc = vec4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, (1.0 - depth) * 2.0 - 1.0, 1.0);
	vec4 vpos = p.inv_proj * ndc;
	vpos /= vpos.w;
	vec3 wpos = (p.cam * vec4(vpos.xyz, 1.0)).xyz;
	vec3 cam_pos = p.cam[3].xyz;

	vec4 nr = texelFetch(nr_tex, px, 0);
	vec3 vn = normalize(nr.xyz * 2.0 - 1.0);
	float rough = nr.w;
	if (rough > 0.5) {
		rough = 1.0 - rough;
	}
	rough = clamp(rough / (127.0 / 255.0), 0.0, 1.0);
	vec3 n = normalize(mat3(p.cam) * vn);
	vec3 o = wpos + n * 0.03;

	uint seed = hash(uint(px.x) * 1973U + uint(px.y) * 9277U + uint(p.settings.w) * 26699U);
	vec4 col = imageLoad(color_image, px);

	// RTAO: доля закрытых лучей в полусфере вокруг нормали
	int rays = int(p.settings.y);
	float hits = 0.0;
	for (int i = 0; i < rays; i++) {
		if (occluded(o, cosine_dir(n, seed), p.settings.x)) {
			hits += 1.0;
		}
	}
	float ao = 1.0 - p.size.z * hits / float(max(rays, 1));
	col.rgb *= ao;

	// Отражения для гладких поверхностей: один луч с разбросом по шероховатости
	if (rough < 0.65 && p.settings.z > 0.0) {
		vec3 v = normalize(wpos - cam_pos);
		vec3 r = normalize(reflect(v, n) + (vec3(rnd(seed), rnd(seed), rnd(seed)) - 0.5) * rough * 0.6);
		if (dot(r, n) < 0.0) {
			r = reflect(r, n);
		}
		hit.t = -1.0;
		traceRayEXT(tlas, gl_RayFlagsOpaqueEXT, 0xFF, 0, 1, 0, o, 0.02, r, p.size.w, 0);
		vec3 refl;
		if (hit.t >= 0.0) {
			float t = hit.t;
			int id = hit.id;
			vec4 a = albedo[id];
			vec3 hp = o + r * t;
			vec3 hn = -r;   // нормаль в точке попадания неизвестна — считаем поверхность обращённой к лучу
			// небо и слабый свет неба сверху
			vec3 lit = a.rgb * (sky(vec3(0, 1, 0)) * 0.5 + p.sun_color.rgb * p.sun_dir.w * 0.15);
			// фонари: затухание по радиусу; тень трассируем к самому яркому из ближайших
			int nl = int(p.extra.x);
			float best = 0.0;
			vec3 best_dir = vec3(0.0);
			float best_dist = 0.0;
			vec3 best_c = vec3(0.0);
			for (int i = 0; i < nl; i++) {
				vec4 lp = lights[i * 2];
				vec3 d = lp.xyz - hp;
				float dist = length(d);
				if (dist > lp.w) {
					continue;
				}
				vec4 lc = lights[i * 2 + 1];
				float att = pow(max(1.0 - dist / lp.w, 0.0), 2.0) / (1.0 + dist * dist * 0.05);
				vec3 c = lc.rgb * lc.w * att * max(dot(hn, d / dist), 0.25);
				float lum = dot(c, vec3(0.3, 0.6, 0.1));
				if (lum > best) {
					best = lum;
					best_dir = d / dist;
					best_dist = dist;
					best_c = c;
				}
				lit += a.rgb * c;
			}
			if (best > 0.0 && p.extra.y > 0.0) {
				vec3 jit = (vec3(rnd(seed), rnd(seed), rnd(seed)) - 0.5) * 0.25;
				if (occluded(hp + hn * 0.05, normalize(best_dir * best_dist + jit), best_dist - 0.2)) {
					lit -= a.rgb * best_c * 0.85;
				}
			}
			// светящиеся окна и лампы: a.w — сила свечения
			lit += a.rgb * a.w;
			refl = mix(lit, p.sky_horizon.rgb * 0.4, clamp(t / p.size.w, 0.0, 1.0) * 0.5);
		} else {
			refl = sky(r);
		}
		float f0 = 0.04;
		float fres = f0 + (1.0 - f0) * pow(1.0 - clamp(dot(-v, n), 0.0, 1.0), 5.0);
		float k = p.settings.z * fres * (1.0 - rough) * (1.0 - rough);
		col.rgb = mix(col.rgb, refl, clamp(k, 0.0, 1.0));
	}
	imageStore(color_image, px, col);
}

#[miss]
#version 460
#extension GL_EXT_ray_tracing : require

layout(rgba16f, set = 0, binding = 0) uniform restrict image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D nr_tex;
layout(set = 0, binding = 3) uniform accelerationStructureEXT tlas;
layout(set = 0, binding = 4, std430) restrict readonly buffer Albedo {
	vec4 albedo[];
};
// Фонари для освещения точек, куда попал отражённый луч: по две vec4 на источник
// (позиция и радиус; цвет и сила)
layout(set = 0, binding = 6, std430) restrict readonly buffer Lights {
	vec4 lights[];
};
layout(set = 0, binding = 5, std140) uniform Params {
	mat4 inv_proj;       // клип (GL) → вид
	mat4 cam;            // вид → мир
	vec4 sun_dir;        // xyz — направление на солнце, w — сила
	vec4 sun_color;
	vec4 sky_zenith;
	vec4 sky_horizon;
	vec4 settings;       // x — радиус AO, y — лучей AO, z — сила отражений, w — номер кадра
	vec4 size;           // ширина, высота, сила AO, дальность отражений
	vec4 extra;          // x — число фонарей, y — лучей тени к фонарю в точке отражения
} p;

// Результат луча: расстояние до попадания (−1 — промах) и номер сетки
struct Hit {
	float t;
	int id;
};
layout(location = 0) rayPayloadInEXT Hit hit;

void main() {
	hit.t = -1.0;
}

#[closest_hit]
#version 460
#extension GL_EXT_ray_tracing : require

layout(rgba16f, set = 0, binding = 0) uniform restrict image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D nr_tex;
layout(set = 0, binding = 3) uniform accelerationStructureEXT tlas;
layout(set = 0, binding = 4, std430) restrict readonly buffer Albedo {
	vec4 albedo[];
};
// Фонари для освещения точек, куда попал отражённый луч: по две vec4 на источник
// (позиция и радиус; цвет и сила)
layout(set = 0, binding = 6, std430) restrict readonly buffer Lights {
	vec4 lights[];
};
layout(set = 0, binding = 5, std140) uniform Params {
	mat4 inv_proj;       // клип (GL) → вид
	mat4 cam;            // вид → мир
	vec4 sun_dir;        // xyz — направление на солнце, w — сила
	vec4 sun_color;
	vec4 sky_zenith;
	vec4 sky_horizon;
	vec4 settings;       // x — радиус AO, y — лучей AO, z — сила отражений, w — номер кадра
	vec4 size;           // ширина, высота, сила AO, дальность отражений
	vec4 extra;          // x — число фонарей, y — лучей тени к фонарю в точке отражения
} p;

// Результат луча: расстояние до попадания (−1 — промах) и номер сетки
struct Hit {
	float t;
	int id;
};
layout(location = 0) rayPayloadInEXT Hit hit;

void main() {
	hit.t = gl_HitTEXT;
	hit.id = gl_InstanceCustomIndexEXT;
}
