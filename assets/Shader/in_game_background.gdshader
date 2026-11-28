// 来源：自写。原型是 Shadertoy mtfBRr（Leon Denise）的移植版，其未标明确许可
//       （Shadertoy 默认 CC BY-NC-SA 3.0 与 MIT 目标冲突），按 ROADMAP 0.1 重写，
//       未沿用原型代码。
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 菜单与对局共用的流动背景：暗色雾层缓慢漂移。
// 数学：value noise 叠三层做分形，再把噪声自己当偏移场（domain warp），
// 直线等值线被搅成流动的雾纹，最后按亮度在两色之间渐变。
// 漂移用 cos/sin 圆周运动实现，输入有界，长时间挂机不会掉精度。
shader_type canvas_item;

// 图案密度：横跨屏幕的噪声单元数。
uniform float scale : hint_range(1.0, 16.0) = 5.0;
// 漂移速度。
uniform float speed : hint_range(0.0, 1.0) = 0.1;
// 图案谷底颜色。
uniform vec3 color_dark : source_color = vec3(0.1, 0.08, 0.25);
// 图案峰顶颜色。
uniform vec3 color_light : source_color = vec3(0.25, 0.2, 0.5);

// 无 sin 的 2D 格点哈希，返回 [0, 1]。
// 不用 fract(sin(...)*43758) 这类写法：大坐标下 GPU 的 sin 参数归约精度会崩，
// 表现为画面上成片的方块伪影（上一版实际踩过）。
float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.13);
	p3 += dot(p3, p3.yzx + 3.333);
	return fract((p3.x + p3.y) * p3.z);
}

// 每层八度之间旋转一次坐标。不旋转的话各层噪声网格互相平行，
// 叠起来会出现对齐的方块纹理。
const mat2 OCTAVE_ROT = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));

// 三层分形叠加，返回约 [0, 0.875]。
float fbm(vec2 p) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		sum += hash(p) * amp;
		p = OCTAVE_ROT * p * 2.13 + vec2(11.7, 5.3);
		amp *= 0.5;
	}
	return sum;
}

void fragment() {
	float t = TIME * speed;
	vec2 p = UV * scale;

	// 两组不同速率的圆周漂移，作为噪声的偏移场
	vec2 drift_a = vec2(cos(t * 0.9), sin(t * 0.7)) * 1.2;
	vec2 drift_b = vec2(sin(t * 0.5 + 2.0), cos(t * 0.6)) * 1.2;

	// 域扭曲：拿两次 fbm 当偏移（居中后放大），等值线随之扭动
	vec2 warp = vec2(fbm(p + drift_a), fbm(p.yx + drift_b));
	float n = fbm(p + (warp - 0.44) * 3.0 + drift_a * 0.5);

	float v = smoothstep(0.25, 0.75, n);
	COLOR = vec4(mix(color_dark, color_light, v), 1.0);
}
