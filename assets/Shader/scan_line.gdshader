// 来源：自写（原版来源不可考，按 ROADMAP 0.2 溯源失败后重写，未沿用原实现）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 斜向来回扫过整屏的一条柔光带，纯装饰。
// 叠在背景之上、UI 之下，用 premul alpha 做出"扫过时提亮"的效果。
shader_type canvas_item;
render_mode blend_premul_alpha;

// 光带法线方向，单位：度。0 = 竖直扫动，90 = 水平扫动。
uniform float angle_deg : hint_range(-90.0, 90.0) = 30.0;
// 一次完整往返扫动的时长，单位：秒。
uniform float speed = 2.5;
// 光带半宽（UV 空间，0..1）。
uniform float width : hint_range(0.02, 0.5) = 0.09;
// 亮度增益：>1 时中心过曝成纯白。
uniform float brightness = 3.0;
// 整体强度上限。
uniform float alpha : hint_range(0.0, 1.0) = 0.6;

void fragment() {
	float rad = radians(angle_deg);
	vec2 dir = vec2(sin(rad), cos(rad)); // 垂直于光带的方向

	// 三角波 0 -> 1 -> 0，光带沿法线来回扫
	float cycle = abs(fract(TIME / speed) * 2.0 - 1.0);
	float band_center = mix(-0.7, 0.7, cycle);

	// 像素到光带中心的距离，在半宽内平滑衰减
	float d = abs(dot(UV - vec2(0.5), dir) - band_center);
	float band = smoothstep(width, width * 0.15, d);

	// 靠近屏幕边缘压暗，避免光带扫到边框时生硬
	float vignette = 1.0 - smoothstep(0.3, 0.7, length(UV - vec2(0.5)));

	float intensity = band * brightness * vignette * alpha;
	COLOR = vec4(vec3(1.0) * intensity, intensity); // premul alpha：rgb 乘过 a
}
