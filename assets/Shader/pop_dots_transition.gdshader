// 来源：自写（低饱和复古褪色波普圆点转场，45° 网点网格 + 对角波浪扫屏）
// 许可：MIT（随本仓库）
// 修改：——（原创实现）
//
// 波普圆点转场遮罩：
// - 直接响应 ColorRect.modulate.a（COLOR.a，0→1 渐入满屏遮盖，1→0 渐出退场），
//   完全兼容现有 change_scene.gd 的 Tween 时序
// - 45° 经典波普网点晶格 + SCREEN_PIXEL_SIZE 宽高比校正，任意分辨率下均为正圆
// - 4 色低饱和复古波普色板（褪色珊瑚红 / 雾霭青 / 复古芥末黄 / 灰薰衣草紫），
//   叠加油墨褪色漂白感与轻微单点明暗抖动，呈现复古孔版印刷质感
shader_type canvas_item;

// 编辑器预览进度（运行时保持 1.0，由 ColorRect.modulate.a 驱动实际进退场）。
uniform float preview_progress : hint_range(0.0, 1.0) = 1.0;
// 纵向网点密度（越大圆点越细密）。
uniform float dot_density : hint_range(10.0, 80.0) = 34.0;
// 对角波浪展开宽度：越大，前后圆点大小梯度越明显。
uniform float wave_spread : hint_range(0.05, 1.0) = 0.50;
// 网点网格旋转角（度），45° 为经典波普/漫画半调网点排列。
uniform float grid_angle_deg : hint_range(-90.0, 90.0) = 45.0;
// 波浪推进方向（度），30° 为左上→右下对角扫屏。
uniform float wave_angle_deg : hint_range(-180.0, 180.0) = 30.0;
// 复古褪色程度：适度降低饱和度并向暖灰纸色微提，营造旧印刷褪色感。
uniform float fade_amount : hint_range(0.0, 0.7) = 0.26;
// 边缘细描边厚度（归一化半径占比）。
uniform float rim_width : hint_range(0.0, 0.12) = 0.04;

// 低饱和复古波普四色色板（呼应 1P 红、2P 青、经典波普黄与背景灰紫）。
uniform vec4 palette_1 : source_color = vec4(0.68, 0.36, 0.38, 1.0);
uniform vec4 palette_2 : source_color = vec4(0.32, 0.56, 0.62, 1.0);
uniform vec4 palette_3 : source_color = vec4(0.72, 0.61, 0.39, 1.0);
uniform vec4 palette_4 : source_color = vec4(0.45, 0.39, 0.57, 1.0);
// 褪色纸基色（偏暖灰米白，用于模拟晒旧/褪色感）。
uniform vec4 paper_fade_color : source_color = vec4(0.56, 0.54, 0.52, 1.0);
// 圆点成长时的复古深墨细边色。
uniform vec4 rim_color : source_color = vec4(0.14, 0.12, 0.18, 1.0);

// 无 sin 的稳定 2D 标量哈希，返回 [0, 1)。
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// 按单元格编号挑一个复古低饱和波普色，并叠加轻微单点明暗与褪色感。
vec3 pick_vintage_pop_color(vec2 cell_id) {
	// 用规则错位 + 哈希微扰，让相邻圆点色彩分布错落且不过度杂乱。
	float h = hash21(cell_id);
	int idx = int(mod(cell_id.x + cell_id.y * 2.0 + floor(h * 4.0), 4.0));

	vec3 c = palette_1.rgb;
	if (idx == 1) {
		c = palette_2.rgb;
	} else if (idx == 2) {
		c = palette_3.rgb;
	} else if (idx == 3) {
		c = palette_4.rgb;
	}

	// 单点轻微油墨浓淡变化（±7%）。
	float ink_jitter = 0.93 + 0.14 * hash21(cell_id + vec2(17.3, 9.1));
	c *= ink_jitter;

	// 复古褪色处理：略降饱和度 + 混入一点旧纸暖灰。
	float luma = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(c, vec3(luma), fade_amount * 0.55);
	c = mix(c, paper_fade_color.rgb, fade_amount * 0.45);
	return c;
}

void fragment() {
	float progress = clamp(COLOR.a * preview_progress, 0.0, 1.0);
	if (progress <= 0.001) {
		COLOR = vec4(0.0);
	} else {
		// 宽高比校正：保证任意分辨率下圆点始终是正圆。
		float aspect = SCREEN_PIXEL_SIZE.y / max(SCREEN_PIXEL_SIZE.x, 1e-6);
		vec2 p = UV - vec2(0.5);
		p.x *= aspect;

		// 旋转到 45° 波普网点晶格空间。
		float g_rad = radians(grid_angle_deg);
		float gc = cos(g_rad);
		float gs = sin(g_rad);
		vec2 grid_p = vec2(p.x * gc - p.y * gs, p.x * gs + p.y * gc) * dot_density;
		vec2 cell_id = floor(grid_p);
		vec2 cell_uv = fract(grid_p) - vec2(0.5);

		// 用单元中心计算波浪相位，保证单颗圆点内部半径一致。
		vec2 cell_center_grid = (cell_id + vec2(0.5)) / dot_density;
		vec2 cell_center_p = vec2(
			cell_center_grid.x * gc + cell_center_grid.y * gs,
			-cell_center_grid.x * gs + cell_center_grid.y * gc
		);
		vec2 cell_uv_screen = vec2(cell_center_p.x / max(aspect, 1e-6), cell_center_p.y) + vec2(0.5);

		float w_rad = radians(wave_angle_deg);
		vec2 w_dir = vec2(cos(w_rad), sin(w_rad));
		float proj = dot(cell_uv_screen - vec2(0.5), w_dir);
		float max_proj = 0.5 * (abs(w_dir.x) + abs(w_dir.y));
		float wave = clamp(proj / max(max_proj, 1e-5) * 0.5 + 0.5, 0.0, 1.0);

		float local_p = clamp(progress * (1.0 + wave_spread) - wave * wave_spread, 0.0, 1.0);
		float eased = local_p * local_p * (3.0 - 2.0 * local_p);

		// 单格对角半长为 sqrt(0.5) ≈ 0.7071，最大半径取 0.75 确保满屏严密遮盖。
		float radius = eased * 0.75;
		float dist = length(cell_uv);
		float aa = max(fwidth(dist), 0.015);

		float mask = 1.0 - smoothstep(radius - aa, radius + aa, dist);
		if (local_p <= 0.001) {
			mask = 0.0;
		}

		vec3 dot_col = pick_vintage_pop_color(cell_id);

		// 成长过程带一圈细腻的复古深墨描边，合拢满屏后柔和淡去。
		float rim_fade = smoothstep(0.02, 0.14, local_p) * (1.0 - smoothstep(0.68, 0.92, local_p));
		float inner_edge = smoothstep(radius - rim_width - aa, radius - rim_width + aa, dist);
		float rim_mask = mask * inner_edge * rim_fade;

		vec3 final_rgb = mix(dot_col, rim_color.rgb, rim_mask * 0.75);

		COLOR = vec4(final_rgb, mask);
	}
}
