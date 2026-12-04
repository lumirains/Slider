// 来源：自写（原版为 Balatro 源码移植，为满足 MIT 许可并修复分辨率问题已完全重写）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 转场遮罩：四层景深暗红/湖青星云涡流 + 双层紫电/亮青闪电电弧（C1 方案）。
// - 采用 2D Simplex 噪声 + 无 sin 哈希，彻底消除方形晶格分块感
// - 底层深空远雾 + 被中层云气半遮挡的深层紫电（带次表面紫光透射）
// - 中层带同阶梯度浮雕光照与投影的暗红/湖青立体云流（无中心奇点汇聚）
// - 前景半透明流丝 + 锐利亮青色闪电电弧，整体流速舒缓沉稳
// - 用 SCREEN_PIXEL_SIZE 自动校正宽高比，保留 COLOR.a 兼容渐入/渐出。
shader_type canvas_item;

uniform float move_speed = 0.18;
uniform float warp_bias : hint_range(0.0, 1.0) = 0.30;
uniform float lightning_intensity : hint_range(0.0, 2.0) = 1.0;

uniform vec4 color_bg : source_color = vec4(0.025, 0.025, 0.045, 1.0);
uniform vec4 color_far : source_color = vec4(0.07, 0.08, 0.13, 1.0);
uniform vec4 color_ember : source_color = vec4(0.40, 0.13, 0.21, 1.0);
uniform vec4 color_teal : source_color = vec4(0.08, 0.28, 0.38, 1.0);
uniform vec4 color_wisp : source_color = vec4(0.74, 0.68, 0.80, 1.0);
uniform vec4 color_violet_arc : source_color = vec4(0.65, 0.22, 1.0, 1.0);
uniform vec4 color_cyan_arc : source_color = vec4(0.05, 0.86, 1.0, 1.0);

// 无 sin 的 FP32 安全哈希，输出单位梯度向量
vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	vec2 h = fract((p3.xx + p3.yz) * p3.zy) * 2.0 - 1.0;
	return normalize(h + vec2(1e-5, -1e-5));
}

// 2D Simplex 噪声（三角晶格，各向同性平滑，彻底避免方形分块感）
float simplex_noise(vec2 p) {
	const float K1 = 0.366025404; // (sqrt(3) - 1) / 2
	const float K2 = 0.211324865; // (3 - sqrt(3)) / 6

	vec2 i = floor(p + (p.x + p.y) * K1);
	vec2 a = p - i + (i.x + i.y) * K2;
	vec2 o = (a.x > a.y) ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
	vec2 b = a - o + K2;
	vec2 c = a - 1.0 + 2.0 * K2;

	vec3 h = max(0.5 - vec3(dot(a, a), dot(b, b), dot(c, c)), 0.0);
	vec3 n = h * h * h * h * vec3(
		dot(a, hash22(i)),
		dot(b, hash22(i + o)),
		dot(c, hash22(i + vec2(1.0)))
	);
	return clamp(dot(n, vec3(70.0)) * 0.5 + 0.5, 0.0, 1.0);
}

float fbm(vec2 p, int octaves) {
	float val = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		if (i >= octaves) {
			break;
		}
		val += amp * simplex_noise(p);
		p = vec2(p.x * 1.6 - p.y * 1.2 + 1.7, p.x * 1.2 + p.y * 1.6 + 9.2);
		amp *= 0.5;
	}
	return val;
}

// 域扭曲零等值线距离场 -> 返回 vec2(电弧亮芯, 等离子辉光)
vec2 lightning_arc(vec2 p, float freq, float jitter_amp, float t_shift) {
	vec2 j = vec2(
		fbm(p * freq * 1.7 + vec2(t_shift, -t_shift), 4) - 0.5,
		fbm(p * freq * 1.7 + vec2(5.7, 2.3 + t_shift), 4) - 0.5
	) * jitter_amp;
	float dist = abs(fbm(p * freq + j, 4) - 0.5);
	float core = pow(clamp(0.014 / (dist + 0.008) - 0.25, 0.0, 1.5), 1.6);
	float halo = pow(clamp(0.055 / (dist + 0.035) - 0.35, 0.0, 1.0), 1.5);
	return vec2(core, halo);
}

void fragment() {
	float aspect = SCREEN_PIXEL_SIZE.y / max(SCREEN_PIXEL_SIZE.x, 1e-6);
	vec2 p = UV - vec2(0.5);
	p.x *= aspect;

	float r2 = dot(p, p);
	float r = sqrt(r2);
	float t = TIME * move_speed;

	// 无中心奇点的平滑轨道涡流
	float rot_ang = 1.65 / (1.0 + r2 * 1.8) + 0.35 * sin(p.x * 1.6 - p.y * 1.2);
	float cs = cos(rot_ang);
	float sn = sin(rot_ang);
	vec2 q = vec2(p.x * cs - p.y * sn, p.x * sn + p.y * cs);
	q /= (1.0 + warp_bias * (r2 / (r2 + 0.35)));

	// 1. 远景深空雾霭（缓慢漂移）
	float far_n = fbm(q * 1.3 + vec2(0.06 * t, -0.04 * t), 3);
	float far_mask = smoothstep(0.28, 0.78, far_n);

	// 2. 深层紫色闪电（位于中层云气后方，舒缓游走）
	vec2 bg_arc = lightning_arc(q + vec2(1.4, -0.7), 2.1, 1.25, 0.12 * t);
	float pocket_bg = smoothstep(0.38, 0.64, fbm(q * 1.4 + vec2(-0.08 * t + 2.1, 0.06 * t + 1.4), 3));
	float bg_core = bg_arc.x * pocket_bg * lightning_intensity;
	float bg_halo = bg_arc.y * pocket_bg * lightning_intensity;

	// 3. 中层立体星云（暗红/湖青双色调 + 同阶梯度浮雕光照 + 底层投影）
	vec2 w1 = vec2(
		fbm(q * 2.0 + vec2(0.09 * t, -0.07 * t), 3) - 0.5,
		fbm(q * 2.0 + vec2(4.3 - 0.07 * t, 1.9 + 0.08 * t), 3) - 0.5
	);
	vec2 m_pos = q * 2.1 + 2.6 * w1;
	float mid_base = fbm(m_pos, 3);
	float mid_f = fbm(m_pos, 4);

	// 梯度差分严格使用同阶（3 阶）FBM，消除阶数错配导致的块状噪点
	float eps = 0.04;
	float mid_dx = fbm(m_pos + vec2(eps, 0.0), 3) - mid_base;
	float mid_dy = fbm(m_pos + vec2(0.0, eps), 3) - mid_base;
	float relief = clamp((mid_dx * 0.75 - mid_dy * 0.65) * 14.0 + 0.5, 0.0, 1.0);
	float shadow = smoothstep(0.32, 0.72, fbm(m_pos + vec2(-0.18, 0.14), 3));

	float mid_density = smoothstep(0.34, 0.74, mid_f);
	float tone_mix = smoothstep(0.32, 0.68, w1.x + 0.5 + 0.25 * q.x);
	vec3 mid_col = mix(color_ember.rgb, color_teal.rgb, tone_mix);
	vec3 mid_lit = mid_col * (0.48 + 0.72 * relief);

	// 4. 前景半透明丝绒流丝
	vec2 f_pos = q * 3.4 + vec2(2.2 * w1.y + 0.12 * t, -2.2 * w1.x - 0.09 * t);
	float fg_n = fbm(f_pos, 4);
	float filament = pow(clamp(1.0 - abs(fg_n * 2.0 - 1.0), 0.0, 1.0), 3.6) * smoothstep(0.35, 0.75, mid_f + 0.15);

	// 5. 前景锐利亮青色闪电电弧（舒缓流动）
	vec2 fg_arc = lightning_arc(q + 0.65 * w1 + vec2(4.2, 3.1), 2.4, 1.40, -0.15 * t);
	float pocket_fg = smoothstep(0.42, 0.66, fbm(q * 1.5 + vec2(0.10 * t + 7.4, -0.09 * t + 4.3), 3));
	float fg_core = fg_arc.x * pocket_fg * lightning_intensity;
	float fg_halo = fg_arc.y * pocket_fg * lightning_intensity;

	// 由远及近合成
	vec3 col_violet_core = mix(color_violet_arc.rgb, vec3(1.0), 0.72);
	vec3 col_cyan_core = mix(color_cyan_arc.rgb, vec3(1.0), 0.80);

	vec3 img = mix(color_bg.rgb, color_far.rgb, far_mask * 0.7);
	img += bg_halo * color_violet_arc.rgb * 0.75;
	img += bg_core * col_violet_core * 0.95;

	img *= (1.0 - 0.42 * shadow);
	img = mix(img, mid_lit, mid_density * 0.78);
	img += bg_halo * color_violet_arc.rgb * 0.34 * mid_density;

	img += filament * color_wisp.rgb * 0.38;
	img += fg_halo * color_cyan_arc.rgb * 0.72;
	img += fg_core * col_cyan_core * 1.15;

	float vig = 1.0 - 0.30 * smoothstep(0.35, 1.15, r);
	img *= vig;

	// 保留 ColorRect.modulate 的 alpha，确保 change_scene.gd 渐入/渐出动画生效
	COLOR = vec4(clamp(img, 0.0, 1.0), COLOR.a);
}
