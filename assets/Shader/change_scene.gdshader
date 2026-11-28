// 来源：自写。原型是 Balatro 转场 shader 的移植版，因风格不合与分辨率问题
//       已按用户要求完全重写，未沿用原型代码。
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 转场：黑洞吞噬。
// progress 由 change_scene.gd 驱动：
//   0.0  画面原样透出（shader 是恒等拷贝，肉眼不可见）
//   0->1 画面被中心黑洞拉扯、旋转、吞没；视界外的吸积盘亮圈收拢
//   1.0  全屏纯黑，可以安全切场景；反向播放即揭幕
// 坐标全部基于 UV 并做宽高比校正，任何分辨率下黑洞都是正圆。
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;

// 演出进度。
uniform float progress : hint_range(0.0, 1.0) = 0.0;
// 黑洞中心，屏幕比例坐标。
uniform vec2 hole_center = vec2(0.5, 0.5);
// 吞没后的颜色。
uniform vec4 hole_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
// 吸积盘亮边颜色。
uniform vec4 rim_color : source_color = vec4(0.2, 0.75, 0.9, 1.0);

void fragment() {
	// 宽高比校正：x 方向按屏幕比例放大，圆在拉伸后仍是圆
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 aspect = vec2(px.y / px.x, 1.0);
	vec2 p = (UV - hole_center) * aspect;
	float r = length(p);
	float max_r = length(aspect * vec2(0.5, 0.5));

	// 视界半径随进度扩张；平方让吞没感集中在后半段爆发
	float horizon = max_r * 1.5 * progress * progress;

	// 引力透镜：越靠近视界，画面被拉向中心越狠（1/r 型偏折）
	float pull = progress * 0.12 / max(r, 0.05);
	// 吸积盘拖拽：靠中心的画面绕洞旋转，同样随 1/r 增强
	float swirl = progress * 0.8 / max(r, 0.12);
	float c = cos(swirl);
	float s = sin(swirl);
	p = mat2(vec2(c, s), vec2(-s, c)) * p;
	p *= max(1.0 - pull, 0.0);

	vec2 uv = p / aspect + hole_center;
	vec3 screen = texture(screen_tex, clamp(uv, vec2(0.002), vec2(0.998))).rgb;

	// 吸积盘：贴着视界外沿的窄亮圈，往内缘混入白热色
	float rim_band = progress
		* smoothstep(horizon, horizon + 0.04, r)
		* (1.0 - smoothstep(horizon + 0.06, horizon + 0.28, r));
	vec3 rim = mix(rim_color.rgb, vec3(1.0), 0.45) * rim_band * (0.5 + 0.9 * progress);

	vec3 col = screen * (1.0 - rim_band);
	col = mix(col, hole_color.rgb, step(r, horizon));
	col += rim;

	// 尾段整体压黑，保证 progress = 1 时绝对全黑，遮住切场景那一帧
	col *= 1.0 - smoothstep(0.85, 1.0, progress);

	COLOR = vec4(col, 1.0);
}
