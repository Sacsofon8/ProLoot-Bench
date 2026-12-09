#[compute]
#version 460
// ProLoot Bench: трассировка лучей через ray query (Vulkan).
// Затенение окружающим светом (RTAO) и отражения поверх готового кадра, до прозрачных объектов и неба.
#extension GL_EXT_ray_query : require

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform restrict image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D nr_tex;
layout(set = 0, binding = 3) uniform accelerationStructureEXT tlas;
layout(set = 0, binding = 4, std430) restrict readonly buffer Albedo {
	vec4 albedo[];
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
} p;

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
	rayQueryEXT q;
	rayQueryInitializeEXT(q, tlas, gl_RayFlagsTerminateOnFirstHitEXT | gl_RayFlagsOpaqueEXT, 0xFF, o, 0.02, d, tmax);
	while (rayQueryProceedEXT(q)) {
	}
	return rayQueryGetIntersectionTypeEXT(q, true) != gl_RayQueryCommittedIntersectionNoneEXT;
}

vec3 sky(vec3 d) {
	float h = clamp(d.y, 0.0, 1.0);
	return mix(p.sky_horizon.rgb, p.sky_zenith.rgb, sqrt(h));
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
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
		rayQueryEXT q;
		rayQueryInitializeEXT(q, tlas, gl_RayFlagsOpaqueEXT, 0xFF, o, 0.02, r, p.size.w);
		while (rayQueryProceedEXT(q)) {
		}
		vec3 refl;
		if (rayQueryGetIntersectionTypeEXT(q, true) != gl_RayQueryCommittedIntersectionNoneEXT) {
			float t = rayQueryGetIntersectionTEXT(q, true);
			int id = rayQueryGetIntersectionInstanceCustomIndexEXT(q, true);
			vec3 a = albedo[id].rgb;
			vec3 hp = o + r * t;
			float lit = occluded(hp - r * 0.05, p.sun_dir.xyz, 300.0) ? 0.0 : 1.0;
			refl = a * (sky(vec3(0, 1, 0)) * 0.6 + p.sun_color.rgb * p.sun_dir.w * lit * 0.5);
			refl = mix(refl, p.sky_horizon.rgb, clamp(t / p.size.w, 0.0, 1.0) * 0.6);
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
