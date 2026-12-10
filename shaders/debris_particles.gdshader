// ProLoot Bench: листья и обрывки бумаги, которые гоняет ветер.
// Ветер общий для всей сцены (plb_wind: направление, сила, порыв, время), поэтому каждый прогон одинаков.
//
// В воздухе лист не падает камнем: он планирует, раскачиваясь из стороны в сторону, и в середине размаха
// проседает быстрее, чем на краях. Сильный порыв подхватывает его и переворачивает.
// На земле лист лежит плашмя. Средний порыв тащит его рывками, приподнимая край, сильный — снова поднимает
// в воздух. Без ветра лист лежит на месте, а не катится.
// Стены и предметы — через поле высот (GPUParticlesCollisionHeightField3D): о стену лист тормозит,
// на крыше ящика или машины остаётся лежать.
//
// USERDATA1: x — 1 на земле, 0 в воздухе; y — высота, на которой лежит; z — сторона (0 или π); w — фаза волочения.
shader_type particles;
render_mode disable_force, disable_velocity;

uniform vec3 area_min = vec3(-160.0, 0.0, -50.0);
uniform vec3 area_size = vec3(320.0, 4.0, 100.0);
uniform float leaf_size = 0.12;
uniform float paper_size = 0.32;
global uniform vec4 plb_wind;

const float PI = 3.14159265;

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
	return ry * rz * rx;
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
		// большая часть уже лежит на земле, остальные в воздухе
		bool airborne = hash(s + 12u) < 0.3;
		float g = ground_at(p);
		p.y = airborne ? g + 0.5 + r.y * area_size.y : g + 0.006;
		float kind = hash(s + 3u);
		float frame = kind < 0.74 ? floor(hash(s + 4u) * 10.0) : (kind < 0.96 ? 10.0 + floor(hash(s + 5u) * 4.0) : 14.0 + floor(hash(s + 6u) * 2.0));
		// CUSTOM: x — кадр атласа и скорость вращения, y — фаза, z — курс, w — угол кувырка
		float face = hash(s + 13u) < 0.5 ? 0.0 : PI;
		CUSTOM = vec4(frame + hash(s + 7u) * 0.9, hash(s + 8u), hash(s + 9u) * 6.283, face);
		USERDATA1 = vec4(airborne ? 0.0 : 1.0, g, face, 0.0);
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
	float phase = CUSTOM.y;
	bool paper = frame >= 10.0 && frame < 14.0;
	bool scrap = frame >= 14.0;
	vec2 wd = plb_wind.xy;
	float ws = length(wd);
	vec2 wn = ws > 0.0 ? wd / ws : vec2(1.0, 0.0);

	// Порыв — волна, бегущая по ветру, плюс разброс по частицам: соседние листья срываются не одновременно
	float wave = sin(dot(p.xz, wn) * 0.08 - t * 0.9 + phase * 1.5);
	float gust = clamp(0.35 + 0.45 * wave + 0.6 * plb_wind.z, 0.0, 1.6);
	float gl = gust + (phase - 0.5) * 0.35;
	float thr_fly = paper ? 0.8 : (scrap ? 0.9 : 1.0);
	float thr_slide = paper ? 0.45 : 0.6;
	float g0 = ground_at(p);
	float yaw = CUSTOM.z;
	float bank = 0.0;
	float lift_edge = 0.0;

	if (USERDATA1.x > 0.5) {
		// ── На земле ──
		float rest = max(USERDATA1.y, g0);
		bool on_prop = USERDATA1.y > g0 + 0.05;
		if (gl > thr_fly) {
			// порыв поднимает в воздух
			USERDATA1.x = 0.0;
			VELOCITY = vec3(wn.x * ws * 0.35, 0.9 + (gl - thr_fly) * 2.5, wn.y * ws * 0.35);
			p.y = rest + 0.03;
		} else if (gl > thr_slide && !on_prop) {
			// волочение рывками: скорость зависит от силы порыва, край листа приподнимается
			float s = ws * (gl - thr_slide) * (paper ? 0.45 : 0.25);
			vec2 v = wn * s + vec2(-wn.y, wn.x) * sin(t * 1.7 + phase * 20.0) * s * 0.3;
			VELOCITY.xz = mix(VELOCITY.xz, v, min(1.0, 4.0 * DELTA));
			VELOCITY.y = 0.0;
			USERDATA1.w += length(VELOCITY.xz) * DELTA * 4.0;
			lift_edge = abs(sin(USERDATA1.w)) * min(1.0, s) * 0.35;
			yaw += DELTA * (spin - 0.55) * length(VELOCITY.xz) * 0.6;
			p.xz += VELOCITY.xz * DELTA;
			p.y = ground_at(p) + 0.006;
			USERDATA1.y = ground_at(p);
		} else {
			// штиль: лежит на месте
			VELOCITY = vec3(0.0);
			p.y = rest + 0.006;
		}
		CUSTOM.w = USERDATA1.z;
	} else {
		// ── В воздухе: планирование с раскачкой ──
		float h = p.y - g0;
		float fall = paper ? 0.38 : (scrap ? 0.5 : 0.62);
		float sw_freq = paper ? 2.1 : 2.9;
		float swing = sin(t * sw_freq + phase * 40.0);
		vec2 heading = vec2(cos(yaw), sin(yaw));
		vec2 side = vec2(-heading.y, heading.x);
		vec2 carry = wn * ws * (0.4 + 0.6 * gust);
		carry += vec2(sin(p.z * 0.31 + t * 1.3 + phase * 9.0), cos(p.x * 0.27 + t * 1.1 + phase * 7.0)) * ws * 0.15;
		vec2 target_xz = carry + side * swing * (paper ? 0.8 : 0.5);
		float lift = max(0.0, gl - thr_fly + 0.15) * ws * (paper ? 0.55 : 0.35) * (1.0 - smoothstep(1.5, 7.0, h));
		float target_y = -fall * (0.3 + 1.4 * (1.0 - abs(swing))) + lift;
		float drag = paper ? 1.6 : 2.2;
		VELOCITY.xz += (target_xz - VELOCITY.xz) * min(1.0, drag * DELTA);
		VELOCITY.y += (target_y - VELOCITY.y) * min(1.0, 3.0 * DELTA);
		bank = swing * (paper ? 0.75 : 0.5);
		float speed = length(VELOCITY.xz);
		yaw += DELTA * (spin - 0.55) * (0.6 + speed * 0.3);
		// кувырок только в сильный порыв, в спокойном воздухе лист выравнивается плашмя
		float tumble_rate = max(0.0, speed - ws * 0.7) * spin * 3.0 + max(0.0, gl - 1.1) * spin * 6.0;
		CUSTOM.w += DELTA * tumble_rate;
		float flat_w = round(CUSTOM.w / PI) * PI;
		CUSTOM.w = mix(CUSTOM.w, flat_w, min(1.0, DELTA * (tumble_rate > 0.1 ? 0.2 : 1.5)));
		p += VELOCITY * DELTA;
		// приземление на мостовую или тротуар
		float g1 = ground_at(p);
		if (p.y <= g1 + 0.006 && VELOCITY.y <= 0.0) {
			p.y = g1 + 0.006;
			USERDATA1 = vec4(1.0, g1, round(CUSTOM.w / PI) * PI, 0.0);
			CUSTOM.w = USERDATA1.z;
			VELOCITY = vec3(0.0);
		}
	}

	if (COLLIDED) {
		if (COLLISION_NORMAL.y > 0.6) {
			if (USERDATA1.x < 0.5 && VELOCITY.y <= 0.05) {
				// легли на ящик, машину или крышу (на земле поле высот совпадает с мостовой — его пропускаем)
				p += COLLISION_NORMAL * COLLISION_DEPTH;
				USERDATA1 = vec4(1.0, p.y - 0.006, round(CUSTOM.w / PI) * PI, 0.0);
				CUSTOM.w = USERDATA1.z;
				VELOCITY = vec3(0.0);
			}
		} else {
			// стена: без отскока, лист прижимает и тормозит
			p += COLLISION_NORMAL * COLLISION_DEPTH;
			VELOCITY -= COLLISION_NORMAL * dot(VELOCITY, COLLISION_NORMAL);
			VELOCITY.xz *= 0.5;
		}
	}
	// уносит за край — возвращается с другой стороны
	p.x = area_min.x + mod(p.x - area_min.x, area_size.x);
	p.z = clamp(p.z, area_min.z, area_min.z + area_size.z);

	CUSTOM.z = yaw;
	float sz = paper ? paper_size : leaf_size;
	if (scrap) sz = 0.1;
	// плашмя: квад повёрнут на −90° вокруг X; z-угол — крен при раскачке и приподнятый край при волочении
	vec3 ang = vec3(-PI * 0.5 + CUSTOM.w + lift_edge, yaw, bank);
	mat3 b = rot(ang) * sz;
	TRANSFORM = mat4(vec4(b[0], 0.0), vec4(b[1], 0.0), vec4(b[2], 0.0), vec4(p, 1.0));
	ACTIVE = true;
}
