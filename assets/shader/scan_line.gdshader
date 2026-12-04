// 来源：自写（原版来源不可考，为满足 MIT 许可已完全重写，未沿用原实现）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 斜向扫光高光带：按设定角度与速度周期性掠过屏幕的柔和亮带，
// 带边缘透视衰减。保留原有 uniform 接口，兼容四个背景/菜单场景。
shader_type canvas_item;
render_mode blend_premul_alpha;

uniform float Line_Smoothness : hint_range(0.0, 0.1) = 0.045;
uniform float Line_Width : hint_range(0.0, 0.2) = 0.09;
uniform float Brightness = 1.6;
uniform float Rotation_deg : hint_range(-90.0, 90.0) = 30.0;
uniform float Distortion : hint_range(1.0, 2.0) = 1.6;
uniform float Speed = 0.18;
uniform float Position : hint_range(0.0, 1.0) = 0.0;
uniform float Position_Min = 0.25;
uniform float Position_Max = 0.5;
uniform float Alpha : hint_range(0.0, 1.0) = 0.28;

void fragment() {
	vec2 centered = UV - vec2(0.5);

	// 边缘衰减因子：屏幕中心为 1，向四边收窄，产生轻微弧面扫光感
	float edge_dist = max(abs(centered.x), abs(centered.y));
	float edge_weight = max(1.0 - edge_dist * Distortion, 0.0);

	// 按角度投影到扫光法线轴
	float rad = radians(Rotation_deg);
	float projected_x = centered.x * cos(rad) - centered.y * sin(rad) + 0.5;

	// 周期性扫过 [-2.0, 2.0]，留出扫光间隙
	float base_phase = mix(Position_Min, Position_Max, Position);
	float sweep = mix(-2.0, 2.0, fract(TIME * Speed + base_phase));

	float dist = sqrt(abs(projected_x + sweep) * edge_weight);
	float smooth_w = clamp(Line_Smoothness, 0.001, 1.0);
	float band = 1.0 - smoothstep(Line_Width - smooth_w, Line_Width + smooth_w, dist);
	// 柔和衰减曲线，避免亮带过曝发白
	band = pow(band, 1.8);

	float intensity = clamp(band * Brightness * 0.5, 0.0, Alpha);
	COLOR = vec4(COLOR.rgb * intensity, intensity);
}
