// ProLoot Bench: листья и обрывки бумаги, которые гоняет ветер.
// Ветер общий для всей сцены (plb_wind: направление, сила порыва, время), поэтому каждый прогон одинаков.
// Порывы бегут волной вдоль ветра: лёгкая бумага взлетает раньше листьев, на земле предметы ложатся плашмя
// и ждут следующего порыва. Стены и предметы — через поле высот (GPUParticlesCollisionHeightField3D).
shader_type particles;
render_mode disable_force, disable_velocity;

uniform vec3 area_min = vec3(-160.0, 0.0, -50.0);
uniform vec3 area_size = vec3(320.0, 4.0, 100.0);
uniform float leaf_size = 0.12;
uniform float paper_size = 0.32;
global uniform vec4 plb_wind;

float hash(uint x) {
	x ^= x >> 16u; x *= 0x7feb352du;
	x ^= x >> 15u; x *= 0x846ca68bu;
	x ^= x >> 16u;
	return float(x) / 4294967295.0;
}

float ground_at(vec3 p) {
	// мостовая на нуле, тротуары на 12 см
	float az = abs(p.z);
	return (az > 4.75 && az < 7.0 && p.x < 150.0) ? 0.12 : 0.0;
}

mat3 rot(vec3 a) {
	float cx = cos(a.x), sx = sin(a.x), cy = cos(a.y), sy = sin(a.y), cz = cos(a.z), sz = sin(a.z);
	mat3 rx = mat3(vec3(1, 0, 0), vec3(0, cx, sx), vec3(0, -sx, cx));
	mat3 ry = mat3(vec3(cy, 0, -sy), vec3(0, 1, 0), vec3(sy, 0, cy));
	mat3 rz = mat3(vec3(cz, sz, 0), vec3(-sz, cz, 0), vec3(0, 0, 1));
	return ry * rx * rz;
}

void start() {
	if (RESTART_POSITION) {
		uint s = INDEX * 7919u + 17u;
		vec3 r = vec3(hash(s), hash(s + 1u), hash(s + 2u));
		vec3 p = area_min + r * area_size;
		// 60 % — на проезде и тротуарах, остальное — во дворах за первым рядом корпусов
		float zone = hash(s + 11u);
		if (zone < 0.6) {
			p.z = (r.z * 2.0 - 1.0) * 6.8;
		} else {
			float side = zone < 0.8 ? 1.0 : -1.0;
			p.z = side * (25.5 + r.z * 19.0);
		}
		p.y = ground_at(p) + r.y * r.y * area_size.y;
		float kind = hash(s + 3u);
		float frame = kind < 0.74 ? floor(hash(s + 4u) * 10.0) : (kind < 0.96 ? 10.0 + floor(hash(s + 5u) * 4.0) : 14.0 + floor(hash(s + 6u) * 2.0));
		// CUSTOM: x — кадр атласа, y — фаза, z — курс, w — угол кувырка
		CUSTOM = vec4(frame + hash(s + 7u) * 0.9, hash(s + 8u), hash(s + 9u) * 6.283, hash(s + 10u) * 6.283);
		TRANSFORM = mat4(1.0);
		TRANSFORM[3].xyz = p;
		VELOCITY = vec3(0.0);
	}
}

void process() {
	vec3 p = TRANSFORM[3].xyz;
	float t = plb_wind.w;
	float frame = floor(CUSTOM.x);
	float spin = fract(CUSTOM.x) + 0.1;
	bool paper = frame >= 10.0;
	vec2 wd = plb_wind.xy;
	float ws = length(wd);
	vec2 wn = ws > 0.0 ? wd / ws : vec2(1.0, 0.0);

	// Порыв — волна, бегущая по ветру, плюс медленный шум; у каждой частицы своя фаза
	float wave = sin(dot(p.xz, wn) * 0.08 - t * 0.9 + CUSTOM.y * 1.5);
	float gust = clamp(0.35 + 0.45 * wave + 0.6 * plb_wind.z, 0.0, 1.6);
	vec3 wind = vec3(wn.x, 0.0, wn.y) * ws * (0.35 + gust);
	wind += vec3(sin(p.z * 0.31 + t * 1.3 + CUSTOM.y * 9.0), 0.0, cos(p.x * 0.27 + t * 1.1 + CUSTOM.y * 7.0)) * ws * 0.3;
	float g0 = ground_at(p);
	float h = p.y - g0;
	// подъём: в порыв лёгкие предметы срывает с земли, в воздухе они порхают
	float lift_thr = paper ? 0.55 : 0.75;
	float lift = max(0.0, gust - lift_thr) * ws * (paper ? 0.9 : 0.55);
	wind.y = lift * (1.0 - smoothstep(4.0, 14.0, h)) + sin(t * 2.3 + CUSTOM.y * 31.0) * 0.35 * gust;
	float drag = paper ? 1.4 : 2.2;
	VELOCITY += (wind - VELOCITY) * min(1.0, drag * DELTA);
	VELOCITY.y -= (paper ? 1.1 : 1.5) * DELTA * 3.0;
	VELOCITY.y = max(VELOCITY.y, paper ? -0.9 : -1.4);

	bool grounded = h < 0.015 && VELOCITY.y <= 0.05;
	if (grounded) {
		p.y = g0 + 0.008;
		VELOCITY.y = max(VELOCITY.y, 0.0);
		if (gust < lift_thr) {
			VELOCITY.xz *= 0.82;   // трение: на земле без порыва почти не двигается
		}
	}
	if (COLLIDED) {
		p += COLLISION_NORMAL * COLLISION_DEPTH;
		VELOCITY -= COLLISION_NORMAL * dot(VELOCITY, COLLISION_NORMAL) * 1.3;
		VELOCITY *= 0.7;
	}
	p += VELOCITY * DELTA;
	// уносит за край — возвращается с другой стороны
	p.x = area_min.x + mod(p.x - area_min.x, area_size.x);
	p.z = clamp(p.z, area_min.z, area_min.z + area_size.z);

	// Кувырок в полёте, на земле ложится плашмя
	float speed = length(VELOCITY);
	CUSTOM.w += DELTA * spin * (2.0 + speed * 3.0) * (grounded ? 0.0 : 1.0);
	CUSTOM.z += DELTA * spin * speed * 0.6;
	vec3 ang = grounded ? vec3(-1.5708, CUSTOM.z, 0.0) : vec3(CUSTOM.w, CUSTOM.z, CUSTOM.w * 0.7 + CUSTOM.y * 6.0);
	float sz = paper ? paper_size : leaf_size;
	if (frame >= 14.0) sz = 0.1;
	mat3 b = rot(ang) * sz;
	TRANSFORM = mat4(vec4(b[0], 0.0), vec4(b[1], 0.0), vec4(b[2], 0.0), vec4(p, 1.0));
	ACTIVE = true;
}
