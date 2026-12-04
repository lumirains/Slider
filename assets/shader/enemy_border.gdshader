// 来源：自写（原版来源不可考，按 ROADMAP 0.2 溯源失败后重写，未沿用原实现）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 敌人外圈粒子专用：把每个粒子小方块画成"中心镂空、边缘发光"的小环，
// 再按角度切成虚线段并随时间旋转。众多粒子绕敌人在轨道上运动，
// 拼出来的整体效果是一圈旋转的碎环。
shader_type canvas_item;

// 虚线密度：绕一圈的明暗段数。
uniform float frequency = 8.0;
// 虚线旋转速度（弧度/秒量级）。
uniform float phase_speed = 5.0;
// 虚线颜色。
uniform vec4 color : source_color = vec4(1.0);

void fragment() {
	vec2 pos = UV - vec2(0.5);
	float angle = atan(pos.y, pos.x);

	// 角度方向的虚线：sin 过阈值留亮段，phase 随时间转
	float wave = step(0.5, 0.5 + 0.5 * sin(frequency * angle + TIME * phase_speed));

	// 径向只保留外缘一圈，中心镂空
	float rim = smoothstep(0.3, 0.48, length(pos));

	COLOR = vec4(color.rgb, color.a * wave * rim);
}
