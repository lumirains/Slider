// 来源：自写（底部拔河进度条常驻霓虹能量槽 + 多增益融合特效 Shader）
// 许可：MIT（随本仓库）
//
// 平时即为每段色块提供：顶部玻璃高光、立体渐变与柔和流动能量波；
// 持有增益时在像素级叠加：
// - super_dash_amt > 0：金黄高速斜向能量箭纹
// - shield_amt > 0：冰青能量护盾亮框与闪烁波
// - overdrive_amt > 0：霓虹紫红等离子双波闪电
shader_type canvas_item;

uniform vec4 base_color : source_color = vec4(1.0, 0.2, 0.25, 1.0);
uniform float flash_amt : hint_range(0.0, 1.0) = 0.0;
uniform float leader_amt : hint_range(0.0, 1.0) = 0.0;
uniform float super_dash_amt : hint_range(0.0, 1.0) = 0.0;
uniform float shield_amt : hint_range(0.0, 1.0) = 0.0;
uniform float overdrive_amt : hint_range(0.0, 1.0) = 0.0;
uniform float segment_width = 200.0;

void fragment() {
	float px = UV.x * max(segment_width, 1.0);
	float py = UV.y;

	// 基础立体霓虹能量槽：顶部亮玻璃反射 + 中部饱和发光芯 + 底部微压暗
	float top_gloss = smoothstep(0.32, 0.0, py) * 0.42;
	float bottom_shade = mix(0.76, 1.08, 1.0 - smoothstep(0.45, 1.0, py));
	float flow_speed = mix(2.6, 6.2, leader_amt);
	float flow = 0.5 + 0.5 * sin(px * 0.045 - TIME * flow_speed);
	vec3 col = base_color.rgb * bottom_shade;
	col += mix(base_color.rgb, vec3(1.0), 0.55) * (top_gloss + flow * (0.10 + 0.16 * leader_amt));

	// 1. 超频冲刺：金黄高速斜向能量流光条纹
	if (super_dash_amt > 0.01) {
		float stripe = sin((px * 0.16 - py * 7.5) - TIME * 13.0);
		float band = smoothstep(0.35, 0.94, stripe);
		vec3 gold = vec3(1.0, 0.90, 0.30);
		col = mix(col, mix(gold, vec3(1.0), 0.35), band * 0.82 * super_dash_amt);
	}

	// 2. 金身护盾：冰青高亮护盾框 + 晶格脉冲
	if (shield_amt > 0.01) {
		float edge = smoothstep(0.28, 0.0, py) + smoothstep(0.72, 1.0, py);
		float shimmer = 0.65 + 0.35 * sin(px * 0.20 + TIME * 9.0);
		vec3 cyan = vec3(0.40, 0.98, 1.0);
		col += cyan * (edge * 0.95 + 0.22) * shimmer * shield_amt;
	}

	// 3. 暴走超频：紫红等离子双波闪电干涉
	if (overdrive_amt > 0.01) {
		float w1 = sin(px * 0.24 + TIME * 15.0 + sin(py * 13.0) * 1.8);
		float w2 = cos(px * 0.16 - TIME * 11.0 - py * 9.0);
		float bolt = smoothstep(0.55, 0.96, abs(w1 * w2));
		vec3 magenta = vec3(1.0, 0.28, 0.80);
		col += mix(magenta, vec3(1.0), bolt * 0.5) * bolt * 1.15 * overdrive_amt;
	}

	// 击杀瞬间整段高亮闪白
	col = mix(col, vec3(1.0), flash_amt * 0.78);
	COLOR = vec4(clamp(col, 0.0, 1.0), 1.0);
}
