## Option 菜单动态操控演练卡片：直接复用游戏本体的 Body/Head GPUParticles2D 粒子，
## 搭配迷你矢量鼠标图标、四芒星与可实时按键亮起的 SPACE / ESC 键帽。
class_name ControlsGuide
extends PanelContainer

const DEMO_FONT := preload("res://assets/fonts/SpaceMono-Bold.ttf")

var _canvas: _DemoCanvas = null


func refresh_player_color() -> void:
	if _canvas != null:
		_canvas.refresh_player_color()


func _ready() -> void:
	custom_minimum_size = Vector2(460, 440)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.04, 0.10, 0.74)
	style.border_color = Color(0.92, 0.88, 0.96, 0.34)
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.content_margin_left = 20
	style.content_margin_right = 20
	style.content_margin_top = 18
	style.content_margin_bottom = 18
	add_theme_stylebox_override("panel", style)

	_canvas = _DemoCanvas.new()
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_canvas)


class _DemoCanvas extends Control:
	const ACCENT_RED := Color(1.0, 0.24, 0.28, 0.95)
	const ACCENT_CYAN := Color(0.22, 0.84, 0.94, 0.95)
	const LINE_SOFT := Color(0.92, 0.88, 0.96, 0.76)
	const LINE_DIM := Color(0.92, 0.88, 0.96, 0.22)
	const TEXT_MAIN := Color(0.94, 0.92, 0.98, 0.90)
	const TEXT_SUB := Color(0.74, 0.72, 0.82, 0.80)

	const ARENA_TOP: float = 40.0
	const ARENA_HEIGHT: float = 216.0
	const DASH_COOLDOWN: float = 1.8
	const AUTO_DASH_INTERVAL: float = 4.2

	var _accent_color: Color = Color(1.0, 0.24, 0.28, 0.95)
	var _time: float = 0.0
	var _ship_pos: Vector2 = Vector2.ZERO
	var _ship_vel: Vector2 = Vector2.ZERO
	var _ship_facing: Vector2 = Vector2.RIGHT
	var _star_pos: Vector2 = Vector2.ZERO
	var _star_angle: float = 0.0
	var _star_scale: float = 1.0
	var _star_vel: float = 0.0
	var _ring_t: float = 1.0
	var _dash_timer: float = 0.0
	var _dash_cd: float = 0.0
	var _auto_dash_timer: float = 2.2
	var _lmb_flash: float = 0.0
	var _rmb_flash: float = 0.0
	var _space_flash: float = 0.0
	var _esc_flash: float = 0.0
	var _auto_dash_use_left: bool = true
	var _initialized: bool = false
	var _font: Font = ControlsGuide.DEMO_FONT

	var _arena_clip: Control = null
	var _ship_root: Node2D = null
	var _body_fx: GPUParticles2D = null
	var _head_fx: GPUParticles2D = null

	func _ready() -> void:
		_arena_clip = Control.new()
		_arena_clip.clip_contents = true
		_arena_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_arena_clip)

		_ship_root = Node2D.new()
		_ship_root.scale = Vector2(0.72, 0.72)
		_arena_clip.add_child(_ship_root)

		_body_fx = GPUParticles2D.new()
		_body_fx.amount = 56
		_body_fx.lifetime = 0.45
		_body_fx.randomness = 1.0
		_body_fx.fixed_fps = 60
		_ship_root.add_child(_body_fx)

		_head_fx = GPUParticles2D.new()
		_head_fx.amount = 28
		_head_fx.lifetime = 0.45
		_head_fx.randomness = 1.0
		_head_fx.fixed_fps = 60
		_head_fx.position = Vector2(0.0, -30.0)
		_ship_root.add_child(_head_fx)

		refresh_player_color()

	func refresh_player_color() -> void:
		var shift := Player.get_player1_hue_shift()
		_accent_color = Player.color_for_hue_shift(shift)
		if _body_fx != null:
			_body_fx.process_material = Player.create_body_material(shift)
		if _head_fx != null:
			_head_fx.process_material = Player.create_head_material(shift)
		queue_redraw()

	func _process(delta: float) -> void:
		_time += delta
		var arena := _arena_rect()
		_arena_clip.position = arena.position
		_arena_clip.size = arena.size

		if not _initialized and arena.size.x > 10.0:
			_ship_pos = arena.get_center() + Vector2(-60.0, 0.0)
			_star_pos = arena.get_center() + Vector2(60.0, 0.0)
			_initialized = true

		if _initialized:
			_step_simulation(delta, arena)

		_lmb_flash = maxf(_lmb_flash - delta * 3.5, 0.0)
		_rmb_flash = maxf(_rmb_flash - delta * 3.5, 0.0)
		_space_flash = maxf(_space_flash - delta * 3.5, 0.0)
		_esc_flash = maxf(_esc_flash - delta * 3.5, 0.0)
		queue_redraw()

	func _input(event: InputEvent) -> void:
		if not is_visible_in_tree():
			return
		if event is InputEventMouseButton and event.pressed:
			if event.button_index == MOUSE_BUTTON_LEFT:
				_lmb_flash = 1.0
				_trigger_demo_dash()
			elif event.button_index == MOUSE_BUTTON_RIGHT:
				_rmb_flash = 1.0
				_trigger_demo_dash()
		elif event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_SPACE:
				_space_flash = 1.0
			elif event.keycode == KEY_ESCAPE:
				_esc_flash = 1.0

	func _arena_rect() -> Rect2:
		return Rect2(8.0, ARENA_TOP, maxf(size.x - 16.0, 40.0), ARENA_HEIGHT)

	func _step_simulation(delta: float, arena: Rect2) -> void:
		var local_mouse := get_local_mouse_position()
		if arena.has_point(local_mouse):
			_star_pos = _star_pos.lerp(local_mouse, 1.0 - exp(-20.0 * delta))
		else:
			var c := arena.get_center()
			var rx := arena.size.x * 0.34
			var ry := arena.size.y * 0.32
			var orbit := c + Vector2(sin(_time * 1.15) * rx, sin(_time * 2.30) * ry)
			_star_pos = _star_pos.lerp(orbit, 1.0 - exp(-10.0 * delta))

		var was_cooling := _dash_cd > 0.0
		if _dash_timer > 0.0:
			_dash_timer = maxf(_dash_timer - delta, 0.0)
		elif _dash_cd > 0.0:
			_dash_cd = maxf(_dash_cd - delta, 0.0)
			if was_cooling and _dash_cd <= 0.0:
				_star_scale = 1.60
				_star_vel = 5.5
				_ring_t = 0.0

		_auto_dash_timer -= delta
		if _auto_dash_timer <= 0.0:
			_auto_dash_timer = AUTO_DASH_INTERVAL
			if _trigger_demo_dash():
				if _auto_dash_use_left:
					_lmb_flash = 1.0
				else:
					_rmb_flash = 1.0
				_auto_dash_use_left = not _auto_dash_use_left

		var to_star := _star_pos - _ship_pos
		if _dash_timer <= 0.0:
			var desired := (to_star.normalized() * 210.0) if to_star.length() > 8.0 else Vector2.ZERO
			_ship_vel = _ship_vel.lerp(desired, 1.0 - exp(-3.4 * delta))
		_ship_pos += _ship_vel * delta
		_ship_pos = _ship_pos.clamp(arena.position + Vector2(24, 24), arena.end - Vector2(24, 24))
		if _ship_vel.length() > 8.0:
			_ship_facing = _ship_vel.normalized()

		# 同步真实 GPUParticles2D 节点位置与船头朝向
		_ship_root.position = _ship_pos - arena.position
		_head_fx.position = _ship_facing * 28.0
		_head_fx.rotation = _ship_facing.angle() + PI * 0.5
		if _dash_timer > 0.0:
			_body_fx.speed_scale = 1.8
			_head_fx.speed_scale = 2.2
		elif _dash_cd > 0.0:
			var r := 1.0 - clampf(_dash_cd / DASH_COOLDOWN, 0.0, 1.0)
			_body_fx.speed_scale = lerpf(0.45, 0.9, r)
			_head_fx.speed_scale = 0.45
		else:
			_body_fx.speed_scale = 1.0
			_head_fx.speed_scale = 1.0

		var cd_ratio := clampf(_dash_cd / DASH_COOLDOWN, 0.0, 1.0)
		var rot_spd := lerpf(4.2, 6.8, 1.0 - cd_ratio) if _dash_cd > 0.0 else 0.95
		_star_angle = fmod(_star_angle + rot_spd * delta, TAU)
		var rest := 0.88 if _dash_cd > 0.0 else 1.0
		_star_vel += ((rest - _star_scale) * 240.0 - _star_vel * 14.0) * delta
		_star_scale = clampf(_star_scale + _star_vel * delta, 0.5, 2.0)
		if _ring_t < 1.0:
			_ring_t = minf(_ring_t + delta * 3.0, 1.0)

	func _trigger_demo_dash() -> bool:
		if _dash_timer > 0.0 or _dash_cd > 0.0:
			return false
		var dir := (_star_pos - _ship_pos).normalized() if _ship_pos.distance_to(_star_pos) > 4.0 else _ship_facing
		_ship_vel = dir * 460.0
		_ship_facing = dir
		_dash_timer = 0.14
		_dash_cd = DASH_COOLDOWN
		_star_scale = 1.28
		_star_vel = 2.0
		return true

	func _draw() -> void:
		var w := size.x
		var cx := w * 0.5
		var arena := _arena_rect()

		draw_string(_font, Vector2(0, 22), "CONTROLS  —  LIVE DEMO", HORIZONTAL_ALIGNMENT_CENTER, w, 16, TEXT_MAIN)
		draw_rect(arena, Color(0.03, 0.025, 0.07, 0.72), true)
		draw_rect(arena, LINE_DIM, false, 1.2, true)
		_draw_dashed_line(_ship_pos, _star_pos, Color(0.92, 0.88, 0.96, 0.16))
		_draw_star(_star_pos)

		# 底部：迷你胶囊鼠标图标 + 清晰文字说明
		var y0 := arena.end.y + 30.0
		_draw_mini_mouse(Vector2(36.0, y0 + 2.0))
		draw_string(_font, Vector2(64.0, y0 - 4.0), "MOVE   —   FOLLOW STAR", HORIZONTAL_ALIGNMENT_LEFT, w - 72.0, 14, TEXT_MAIN)
		var click_hi := maxf(_lmb_flash, _rmb_flash)
		var dash_col := _accent_color.lerp(Color.WHITE, 0.35 + click_hi * 0.5)
		draw_string(_font, Vector2(64.0, y0 + 18.0), "DASH (INVULN)   —   LMB / RMB",
				HORIZONTAL_ALIGNMENT_LEFT, w - 72.0, 14, dash_col)

		draw_line(Vector2(20, y0 + 36.0), Vector2(w - 20, y0 + 36.0), LINE_DIM, 1.0, true)
		_draw_keycap(Vector2(cx - 56.0, y0 + 66.0), Vector2(96.0, 30.0), "SPACE", _space_flash)
		_draw_keycap(Vector2(cx + 56.0, y0 + 66.0), Vector2(68.0, 30.0), "ESC", _esc_flash)
		draw_string(_font, Vector2(0, y0 + 102.0), "PAUSE / RETURN TO MENU",
				HORIZONTAL_ALIGNMENT_CENTER, w, 12, TEXT_SUB)

	## 精致迷你圆顶鼠标图标（代指鼠标，左右键柔和交替脉冲，点击实时亮起）。
	func _draw_mini_mouse(center: Vector2) -> void:
		var rx := 11.0
		var ry := 15.0
		var pts := PackedVector2Array()
		pts.resize(25)
		for i in range(25):
			var a := float(i) * (TAU / 24.0)
			pts[i] = center + Vector2(cos(a) * rx, sin(a) * ry)
		draw_colored_polygon(pts, Color(0.10, 0.09, 0.16, 0.88))

		var pl := maxf(_lmb_flash, 0.30 + 0.30 * sin(_time * 2.8))
		var pr := maxf(_rmb_flash, 0.30 + 0.30 * sin(_time * 2.8 + PI))
		var l_col := _accent_color.lerp(Color.WHITE, _lmb_flash * 0.5)
		l_col.a = 0.30 + 0.65 * pl
		var r_col := ACCENT_CYAN.lerp(Color.WHITE, _rmb_flash * 0.5)
		r_col.a = 0.30 + 0.65 * pr
		draw_circle(center + Vector2(-4.5, -5.5), 3.6, l_col)
		draw_circle(center + Vector2(4.5, -5.5), 3.6, r_col)

		draw_polyline(pts, LINE_SOFT, 1.6, true)
		draw_line(center + Vector2(-rx + 1.0, -1.0), center + Vector2(rx - 1.0, -1.0), LINE_SOFT, 1.2, true)
		draw_line(center + Vector2(0.0, -ry + 1.0), center + Vector2(0.0, -1.0), LINE_SOFT, 1.2, true)
		draw_line(center + Vector2(0.0, -9.5), center + Vector2(0.0, -4.5), TEXT_MAIN, 2.0, true)

	func _draw_star(center: Vector2) -> void:
		if _ring_t < 1.0:
			var ease_out := 1.0 - pow(1.0 - _ring_t, 3.0)
			var rr := lerpf(11.0, 28.0, ease_out)
			var rc := Color(1.0, 0.96, 0.86, (1.0 - _ring_t) * 0.85)
			draw_arc(center, rr, 0.0, TAU, 28, rc, 2.0 * (1.0 - _ring_t) + 0.5, true)

		if _dash_cd > 0.0:
			var p := 1.0 - clampf(_dash_cd / DASH_COOLDOWN, 0.0, 1.0)
			draw_arc(center, 15.0, -PI * 0.5, -PI * 0.5 + TAU * p, 24, Color(1.0, 0.82, 0.45, 0.78), 1.6, true)

		var pts := PackedVector2Array()
		pts.resize(8)
		for i in range(8):
			var r := (11.5 if i % 2 == 0 else 3.2) * _star_scale
			var a := _star_angle + float(i) * (PI * 0.25)
			pts[i] = center + Vector2(cos(a) * r, sin(a) * r)
		var line_pts := PackedVector2Array(pts)
		line_pts.append(pts[0])
		draw_colored_polygon(pts, Color(0.98, 0.96, 0.92, 0.94))
		draw_polyline(line_pts, Color(0.10, 0.08, 0.14, 0.90), 1.5, true)
		draw_circle(center, 2.0 * _star_scale, _accent_color if _dash_cd <= 0.0 else TEXT_SUB)

	func _draw_keycap(center: Vector2, cap_size: Vector2, label: String, flash: float) -> void:
		var rect := Rect2(center - cap_size * 0.5 + Vector2(0, flash * 2.0), cap_size)
		var bg := Color(0.14, 0.12, 0.22, 0.85).lerp(ACCENT_CYAN, flash * 0.45)
		draw_rect(rect, bg, true)
		draw_rect(rect, LINE_SOFT.lerp(Color.WHITE, flash), false, 1.5, true)
		draw_string(_font, Vector2(rect.position.x, rect.position.y + cap_size.y * 0.68),
				label, HORIZONTAL_ALIGNMENT_CENTER, cap_size.x, 12, TEXT_MAIN)

	func _draw_dashed_line(from: Vector2, to: Vector2, col: Color) -> void:
		var segs := 8
		for i in range(segs):
			if i % 2 == 0:
				draw_line(from.lerp(to, float(i) / float(segs)),
						from.lerp(to, float(i + 1) / float(segs)), col, 1.2, true)
