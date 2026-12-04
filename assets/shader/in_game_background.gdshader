// 来源：自写（原版为 Shadertoy mtfBRr 移植，为满足 MIT 许可已完全重写，未沿用原实现）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 对局与菜单背景：无晶格三向等角谐波域扭曲场，生成层次丰富且完全平滑的流动等高线色带。
// 保留全部 9 个 uniform 接口，兼容 back_ground / main_menu / mode_choose / option_menu 四个场景。
shader_type canvas_item;

uniform vec2 R = vec2(0.8, 0.6);
uniform float scale = 0.5;
uniform float speed = 1.0;
uniform vec3 direction = vec3(1.0, 1.0, 0.0);
uniform float distortion = 0.5;
uniform float layers = 2.0;
uniform float shades = 3.0;
uniform int steps = 6;
uniform vec3 tint = vec3(0.459, 0.765, 1.0);

// 三方向 120° 对称平滑波叠加：无网格方向感、C∞ 连续、幅值饱满（约 [-1.5, 1.5]）。
float tri_wave(vec2 p) {
	float w1 = sin(p.x) * cos(p.y);
	float w2 = sin(-0.5 * p.x + 0.866025 * p.y) * cos(-0.866025 * p.x - 0.5 * p.y);
	float w3 = sin(-0.5 * p.x - 0.866025 * p.y) * cos(0.866025 * p.x - 0.5 * p.y);
	return w1 + w2 + w3;
}

// 多层旋转域扭曲场：基础频率从 2.0 起步，确保在 scale=0.5 / layers=2.0 下
// 屏幕内有丰富、舒展的多层流动等高线，且完全无拼接缝。
float smooth_contour_field(vec2 uv) {
	mat2 rot = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	vec2 drift = length(direction.xy) > 0.001 ? normalize(direction.xy) : vec2(1.0, 0.0);

	float total = 0.0;
	float amp = 0.5;
	float freq = 2.0;
	vec2 p = uv;

	const int MAX_STEPS = 12;
	for (int i = 0; i < MAX_STEPS; i++) {
		if (i >= steps) {
			break;
		}
		vec2 flow = drift * (TIME * speed * 0.35 * freq);
		vec2 q = p * freq + flow;
		// 用上一层场值驱动平滑涡旋扭曲，形成有机流动的等高线卷曲
		q += vec2(cos(total * 1.8 + q.y * 0.5), sin(total * 1.8 - q.x * 0.5)) * (distortion * 1.1);

		total += tri_wave(q) * amp;

		p = rot * p;
		freq *= 1.9;
		amp *= 0.5;
	}
	return total;
}

void fragment() {
	vec2 p = (2.0 * UV - R) / max(R.y, 0.001);
	float field = smooth_contour_field(p * scale);

	float band = fract(field * layers);
	float shade_steps = max(shades, 1.0);
	float ridge = floor(pow(band, 4.0) * shade_steps + 0.5) / shade_steps;

	vec3 base_color = tint * mix(0.6, 0.82, band);
	vec3 color = mix(base_color, vec3(0.3, 0.3, 0.5), ridge);
	COLOR = vec4(color, 1.0);
}
