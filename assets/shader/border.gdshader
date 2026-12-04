// 来源：自写（原版来源不可考，按 ROADMAP 0.2 重写，未沿用原实现）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 场地四周边界：斜向滚动的警示条纹。
// 用在场地最外圈的 ColorRect 上，中间被内嵌 16px 的背景盖住，只露出边框一圈。
shader_type canvas_item;

// 条纹间隙颜色。
uniform vec4 color_gap : source_color = vec4(0.0, 0.0, 0.0, 1.0);
// 条纹本体颜色。
uniform vec4 color_stripe : source_color = vec4(1.0, 0.0, 0.0, 1.0);
// 条纹密度：横跨屏幕的条纹周期数。
uniform float divisions = 8.0;
// 间隙占比的倒数：1.0 = 全间隙，2.0 = 间隙占一半，越大条纹越细。
uniform float stripe_bias = 2.5;
// 滚动速度，单位：周期/秒。
uniform float speed = 0.1;
// 条纹方向，单位：弧度（相对 UV 的 x 轴）。
uniform float angle = 0.7854; // 45 度

void fragment() {
	vec2 dir = vec2(cos(angle), sin(angle));
	// 沿条纹法线方向的相位，随时间向一个方向滚动
	float phase = dot(UV, dir) * divisions - speed * TIME;
	// 相位小数部分落在前 1/stripe_bias 的是间隙，其余是条纹
	float gap = step(fract(phase), 1.0 / stripe_bias);
	COLOR = mix(color_stripe, color_gap, gap);
}
