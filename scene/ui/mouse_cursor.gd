## 对局内自定义四芒星鼠标光标：兼具方向指示与冲刺冷却 Juicy 反馈。
##
## 负责：
## - 鼠标操控时跟随鼠标位置；键盘/手柄操控时平滑贴附在 1P 船头
## - 冲刺冷却期间加速旋转并绘制充能进度弧；冷却完成瞬间触发弹簧 Bounce + 扩散波纹 + 闪光
## - 暂停（get_tree().paused）或纯 AI 看海模式自动隐藏
class_name MouseCursor
extends CanvasLayer

## 四芒星外尖半径与内凹半径（px）。
const OUTER_RADIUS: float = 13.0
const INNER_RADIUS: float = 3.6
## 平时与冷却期间的旋转角速度（rad/s）：充能期间从快转逐渐加速到极速，就绪瞬间 Bounce 定格。
const IDLE_ROTATION_SPEED: float = 0.95
const COOLDOWN_ROT_MIN: float = 11.0
const COOLDOWN_ROT_MAX: float = 18.5
## 键盘模式贴附船头的平滑插值速率（1/s）。
const DOCK_LERP_SPEED: float = 22.0

const FILL_COLOR := Color(0.98, 0.96, 0.92, 0.95)
const COOLDOWN_FILL_COLOR := Color(0.82, 0.80, 0.86, 0.80)
const OUTLINE_COLOR := Color(0.10, 0.08, 0.14, 0.92)
const CORE_READY_COLOR := Color(1.0, 0.35, 0.36, 0.98)
const CORE_COOLDOWN_COLOR := Color(0.55, 0.55, 0.62, 0.85)
const ARC_COLOR := Color(1.0, 0.82, 0.45, 0.78)
const RING_COLOR := Color(1.0, 0.96, 0.86, 0.92)

## 玩家容器引用（由 Main 注入），用于追踪 1P 船头位置与冲刺冷却。
var players_container: Node2D = null

var _star_node: _StarReticle = null
var _active: bool = false
var _was_cooling: bool = false
var _has_pos: bool = false


func _ready() -> void:
	layer = 4
	process_mode = Node.PROCESS_MODE_ALWAYS
	_star_node = _StarReticle.new()
	add_child(_star_node)
	visible = false


func set_active(enabled: bool) -> void:
	_active = enabled
	_was_cooling = false
	_has_pos = false
	_sync_visibility()


func _process(delta: float) -> void:
	_sync_visibility()
	if not visible:
		return

	var p1 := _find_human_player()
	var use_mouse := true
	var cooldown_left := 0.0
	if p1 != null:
		if p1.input_source is HumanInput:
			use_mouse = (p1.input_source as HumanInput).is_using_mouse()
		cooldown_left = p1.get_dash_cooldown_left()

	var is_cooling := cooldown_left > 0.0
	if _was_cooling and not is_cooling and p1 != null and not p1.is_dead():
		_star_node.trigger_ready_bounce()
	_was_cooling = is_cooling

	if not use_mouse and (p1 == null or p1.is_dead()):
		_star_node.visible = false
		return
	_star_node.visible = true

	var target_pos: Vector2
	if use_mouse:
		target_pos = get_viewport().get_mouse_position()
		_star_node.global_position = target_pos
	else:
		target_pos = p1.head.get_global_transform_with_canvas().origin
		if not _has_pos:
			_star_node.global_position = target_pos
		else:
			var t := 1.0 - exp(-DOCK_LERP_SPEED * delta)
			_star_node.global_position = _star_node.global_position.lerp(target_pos, t)
	_has_pos = true

	var cd_ratio := clampf(cooldown_left / Player.DASH_COOLDOWN_DURATION, 0.0, 1.0)
	_star_node.step(delta, is_cooling, cd_ratio)


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			_star_node.trigger_click_kick()


func _find_human_player() -> Player:
	if players_container == null or not is_instance_valid(players_container):
		return null
	for child in players_container.get_children():
		if child is Player and child.player_id == 1:
			return child
	return null


func _sync_visibility() -> void:
	visible = _active and not get_tree().paused


class _StarReticle extends Node2D:
	var _angle: float = 0.0
	var _rot_speed: float = IDLE_ROTATION_SPEED
	var _scale_val: float = 1.0
	var _scale_vel: float = 0.0
	var _flash: float = 0.0
	var _ring_progress: float = 1.0
	var _is_cooling: bool = false
	var _cd_ratio: float = 0.0

	func step(delta: float, is_cooling: bool, cd_ratio: float) -> void:
		_is_cooling = is_cooling
		_cd_ratio = cd_ratio

		var target_rot := lerpf(COOLDOWN_ROT_MIN, COOLDOWN_ROT_MAX, 1.0 - cd_ratio) if is_cooling else IDLE_ROTATION_SPEED
		_rot_speed = lerpf(_rot_speed, target_rot, 1.0 - exp(-12.0 * delta))
		_angle = fmod(_angle + _rot_speed * delta, TAU)

		# 欠阻尼二阶弹簧：提供 Q 弹的过冲回弹（Bounce）。
		var rest_scale := 0.88 if is_cooling else 1.0
		var stiffness := 260.0
		var damping := 14.0
		var accel := (rest_scale - _scale_val) * stiffness - _scale_vel * damping
		_scale_vel += accel * delta
		_scale_val = clampf(_scale_val + _scale_vel * delta, 0.45, 2.2)

		_flash = maxf(_flash - delta * 3.8, 0.0)
		if _ring_progress < 1.0:
			_ring_progress = minf(_ring_progress + delta * 3.2, 1.0)
		queue_redraw()

	func trigger_click_kick() -> void:
		_scale_val = 1.28
		_scale_vel = 2.5

	func trigger_ready_bounce() -> void:
		_scale_val = 1.65
		_scale_vel = 6.0
		_flash = 1.0
		_ring_progress = 0.0

	func _draw() -> void:
		if _ring_progress < 1.0:
			var ease_out := 1.0 - pow(1.0 - _ring_progress, 3.0)
			var ring_r := lerpf(OUTER_RADIUS * 0.9, OUTER_RADIUS * 2.5, ease_out)
			var ring_col := RING_COLOR
			ring_col.a *= (1.0 - _ring_progress)
			draw_arc(Vector2.ZERO, ring_r, 0.0, TAU, 32, ring_col, 2.2 * (1.0 - _ring_progress) + 0.6, true)

		if _is_cooling:
			var progress := 1.0 - _cd_ratio
			draw_arc(Vector2.ZERO, OUTER_RADIUS + 4.0, -PI * 0.5, -PI * 0.5 + TAU * progress,
					28, ARC_COLOR, 1.8, true)

		var pts := PackedVector2Array()
		pts.resize(8)
		for i in range(8):
			var r := (OUTER_RADIUS if i % 2 == 0 else INNER_RADIUS) * _scale_val
			var a := _angle + float(i) * (PI * 0.25)
			pts[i] = Vector2(cos(a) * r, sin(a) * r)

		var base_fill := COOLDOWN_FILL_COLOR if _is_cooling else FILL_COLOR
		var fill := base_fill.lerp(Color.WHITE, _flash)
		var outline_pts := PackedVector2Array(pts)
		outline_pts.append(pts[0])
		draw_colored_polygon(pts, fill)
		draw_polyline(outline_pts, OUTLINE_COLOR, 1.8, true)

		var core_col := (CORE_COOLDOWN_COLOR if _is_cooling else CORE_READY_COLOR).lerp(Color.WHITE, _flash)
		var core_r := (1.8 if _is_cooling else 2.4) * _scale_val
		draw_circle(Vector2.ZERO, core_r, core_col)
