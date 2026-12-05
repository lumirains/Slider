// 来源：自写（原版为 godotshaders CC0 移植，按项目统一自写 MIT 要求完全重写）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 全屏 CRT 显示器后处理：曲面桶形畸变、边缘柔黑框、暗角、色散、
// 可选扫描线 / 荧光栅格 / 滚动干扰带 / 噪点 / VHS 退色与对比度。
// 保留原有 uniform 接口，完全兼容 fore_ground.tscn 现有参数。
shader_type canvas_item;

uniform sampler2D SCREEN_TEXTURE : hint_screen_texture, filter_linear_mipmap;

uniform bool overlay = false;

uniform float scanlines_opacity : hint_range(0.0, 1.0) = 0.4;
uniform float scanlines_width : hint_range(0.0, 0.5) = 0.25;
uniform float grille_opacity : hint_range(0.0, 1.0) = 0.3;
uniform vec2 resolution = vec2(640.0, 480.0);

uniform bool pixelate = true;

uniform bool roll = true;
uniform float roll_speed = 8.0;
uniform float roll_size : hint_range(0.0, 100.0) = 15.0;
uniform float roll_variation : hint_range(0.1, 5.0) = 1.8;
uniform float distort_intensity : hint_range(0.0, 0.2) = 0.05;

uniform float noise_opacity : hint_range(0.0, 1.0) = 0.4;
uniform float noise_speed = 5.0;
uniform float static_noise_intensity : hint_range(0.0, 1.0) = 0.06;

uniform float aberration : hint_range(-1.0, 1.0) = 0.03;
uniform float brightness = 1.4;
uniform bool discolor = true;

uniform float warp_amount : hint_range(0.0, 5.0) = 1.0;
uniform bool clip_warp = false;

uniform float vignette_intensity = 0.4;
uniform float vignette_opacity : hint_range(0.0, 1.0) = 0.5;
// 额外去色/降饱和度（0 = 正常，1 = 全灰），用于人类玩家等待复活期间的氛围压抑。
uniform float desaturate : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float smooth_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

// CRT 球面桶形畸变：四次径向偏移，中心平坦、四角微弯。
vec2 apply_barrel(vec2 uv) {
	vec2 d = uv - vec2(0.5);
	float r2 = dot(d, d);
	return uv + d * (r2 * r2 * warp_amount);
}

// 曲面边缘软遮罩，遮掉越界拉伸像素。
float compute_frame_mask(vec2 uv) {
	float corner = clamp(min(warp_amount, 0.08) * 2.0, 0.0001, 1.0);
	vec2 q = abs(uv * 2.0 - 1.0) - vec2(1.0 - corner);
	float d = length(max(q, vec2(0.0))) / corner;
	return 1.0 - smoothstep(0.96, 1.0, d);
}

// 四角柔和暗角。
float compute_vignette(vec2 uv) {
	vec2 s = clamp(uv * (1.0 - uv), vec2(0.0), vec2(1.0));
	float v = clamp(s.x * s.y * 15.0, 0.0, 1.0);
	return pow(v, vignette_intensity * vignette_opacity);
}

void fragment() {
	vec2 base_uv = overlay ? SCREEN_UV : UV;
	vec2 uv = apply_barrel(base_uv);
	vec2 sample_uv = pixelate ? (floor(uv * resolution) / resolution) : uv;

	// 滚动同步干扰带（仅在 roll 或 noise_opacity 开启时生效）
	float band = 0.0;
	vec2 roll_shift = vec2(0.0);
	if (roll || noise_opacity > 0.0) {
		float t = roll ? TIME : 0.0;
		float w1 = smoothstep(0.3, 0.9, sin(uv.y * roll_size - t * roll_speed));
		float w2 = smoothstep(0.3, 0.9, sin(uv.y * roll_size * roll_variation - t * roll_speed * roll_variation));
		band = w1 * w1 * w2;
		roll_shift = vec2(band * distort_intensity * (1.0 - base_uv.x), 0.0);
	}

	// RGB 分离采样 + 轻微色散
	vec2 ca = vec2(aberration * 0.1, 0.0);
	vec3 col;
	if (roll) {
		col.r = texture(SCREEN_TEXTURE, sample_uv + roll_shift * 0.8 + ca).r;
		col.g = texture(SCREEN_TEXTURE, sample_uv + roll_shift * 1.2 - ca).g;
		col.b = texture(SCREEN_TEXTURE, sample_uv + roll_shift).b;
	} else {
		col.r = texture(SCREEN_TEXTURE, sample_uv + ca).r;
		col.g = texture(SCREEN_TEXTURE, sample_uv - ca).g;
		col.b = texture(SCREEN_TEXTURE, sample_uv).b;
	}

	// 垂直 RGB 荧光栅格
	if (grille_opacity > 0.0) {
		float phase = uv.x * resolution.x * PI;
		vec3 mask = vec3(
			smoothstep(0.85, 0.95, abs(sin(phase))),
			smoothstep(0.85, 0.95, abs(sin(phase + 1.0472))),
			smoothstep(0.85, 0.95, abs(sin(phase + 2.0944)))
		);
		col = mix(col, col * mask, grille_opacity);
	}

	col = clamp(col * brightness, 0.0, 1.0);

	// 水平扫描线：直接按屏幕物理像素行（FRAGCOORD.y）4px 周期平滑余弦采样，
	// 保证左右 100% 水平贯通，彻底消除桶形畸变下屏幕中央的摩尔纹分裂。
	float scan = 1.0;
	if (scanlines_opacity > 0.0) {
		float wave = 0.5 + 0.5 * cos(FRAGCOORD.y * (TAU / 4.0));
		scan = smoothstep(scanlines_width, min(scanlines_width + 0.45, 1.0), wave);
		col = mix(col, col * scan, scanlines_opacity);
	}

	// 滚动噪点带：streak 仅按纵向 uv.y 采样，彻底消除 uv.x*2.0 在屏幕中央 x=0.5 处的硬接缝分裂
	if (noise_opacity > 0.0) {
		float streak = smoothstep(0.32, 0.68, smooth_noise(vec2(10.0, uv.y * 110.0 + TIME * noise_speed)));
		float grain = hash21(floor(vec2(base_uv.x * 640.0, FRAGCOORD.y)) + vec2(TIME * 37.0, 0.0));
		float n = band * streak * scan * clamp(grain + 0.35, 0.0, 1.0);
		col = clamp(mix(col, col + vec3(n), noise_opacity), 0.0, 1.0);
	}

	// 全屏静态雪花噪点
	if (static_noise_intensity > 0.0) {
		float grain = hash21(floor(uv * resolution) + fract(TIME) * 100.0);
		col = clamp(col + vec3(grain * static_noise_intensity), 0.0, 1.0);
	}

	// 边框与暗角
	float mask = compute_frame_mask(uv);
	col *= mask * compute_vignette(uv);

	// VHS 退色与对比度微调
	if (discolor) {
		float luma = (col.r + col.g + col.b) / 3.0;
		col = mix(col, vec3(luma), 0.5);
		float pivot = pow(0.5, 2.2);
		col = (col - vec3(pivot)) * 1.2 + vec3(pivot);
	}

	// 额外去色（人类被击杀等待复活期间降低饱和度）
	if (desaturate > 0.001) {
		float gray = dot(col, vec3(0.299, 0.587, 0.114));
		col = mix(col, vec3(gray), desaturate);
	}

	float out_alpha = clip_warp ? mask : 1.0;
	COLOR = vec4(col, out_alpha);
}
