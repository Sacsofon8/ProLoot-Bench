// Отрисовка листьев и бумаги: кадр атласа 4 × 4 из INSTANCE_CUSTOM.x, двусторонний, на просвет.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	float f = floor(INSTANCE_CUSTOM.x);
	vec2 cell = vec2(mod(f, 4.0), floor(f / 4.0));
	UV = (UV + cell) / 4.0;
}

void fragment() {
	vec4 c = texture(atlas, UV);
	if (c.a < 0.5) {
		discard;
	}
	ALBEDO = c.rgb * 0.8;
	ROUGHNESS = 0.75;
	BACKLIGHT = c.rgb * 0.35;
}
