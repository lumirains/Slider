// 来源：自写（底部拔河进度条多增益叠加华丽流光 Shader）
// 许可：MIT（随本仓库）
//
// 支持三种增益同时叠加：
// - super_dash_amt > 0：金黄斜向高速能量流光波
// - shield_amt > 0：冰青晶格脉冲高亮边框
// - overdrive_amt > 0：霓虹紫红等离子闪电干涉纹
shader_type canvas_item;

uniform float super_dash_amt : hint_range(0.0, 1.0) = 0.0;
uniform float shield_amt : hint_range(0.0, 1.0) = 0.0;
uniform float overdrive_amt : hint_range(0.0, 1.0) = 0.0;
uniform float segment_width = 200.0;

void fragment() {
	vec3 glow = vec3(0.0);
	float alpha = 0.0;
	float px = UV.x * max(segment_width, 1.0);
	float py = UV.y;

	// 1. 超频冲刺：金黄斜向高速扫光条纹
	if (super_dash_amt > 0.01) {
		float stripe = sin((px * 0.14 - py * 6.5) - TIME * 11.0);
		float band = smoothstep(0.45, 0.96, stripe);
		vec3 gold = vec3(1.0, 0.88, 0.28);
		glow += gold * band * 0.95 * super_dash_amt;
		alpha = max(alpha, band * 0.78 * super_dash_amt);
	}

	// 2. 金身护盾：冰青上下脉冲能量护盾边 + 流动星点
	if (shield_amt > 0.01) {
		float edge = smoothstep(0.24, 0.0, py) + smoothstep(0.76, 1.0, py);
		float shimmer = 0.65 + 0.35 * sin(px * 0.18 + TIME * 8.0);
		vec3 cyan = vec3(0.38, 0.96, 1.0);
		float mask = clamp(edge * shimmer + 0.18 * shimmer, 0.0, 1.0);
		glow += cyan * mask * 1.1 * shield_amt;
		alpha = max(alpha, mask * 0.85 * shield_amt);
	}

	// 3. 暴走超频：紫红高频等离子波干涉闪电
	if (overdrive_amt > 0.01) {
		float w1 = sin(px * 0.22 + TIME * 14.0 + sin(py * 12.0) * 1.6);
		float w2 = cos(px * 0.15 - TIME * 10.5 - py * 8.0);
		float bolt = smoothstep(0.62, 0.98, abs(w1 * w2));
		vec3 magenta = vec3(1.0, 0.28, 0.78);
		glow += mix(magenta, vec3(1.0), bolt * 0.45) * bolt * 1.15 * overdrive_amt;
		alpha = max(alpha, bolt * 0.82 * overdrive_amt);
	}

	COLOR = vec4(clamp(glow, 0.0, 1.0), clamp(alpha, 0.0, 0.92));
}
