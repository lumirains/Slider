## 对局内自定义四芒星鼠标光标：替代隐藏的系统光标，方便人类玩家定位鼠标方向。
##
## 负责：
## - 在有人类玩家参与的对局中跟随鼠标位置绘制高对比度四芒星图标
## - 缓慢自转 + 左右键点击冲刺时轻微缩放弹跳反馈
## - 暂停（get_tree().paused）时自动隐藏，恢复系统光标时避免双重光标
##
## 不负责：
## - 修改 Input.mouse_mode（由 Main / ModeChoose / PauseMenu 统一管理）
## - 处理游戏输入逻辑（由 HumanInput 负责）
class_name MouseCursor
extends CanvasLayer

## 四芒星外尖半径与内凹半径（px）。
const OUTER_RADIUS: float = 13.0
const INNER_RADIUS: float = 3.6
## 缓慢自转角速度（rad/s）。
const ROTATION_SPEED: float = 0.85
## 浅暖白填充色与深色描边色（深色星空下高对比度）。
const FILL_COLOR := Color(0.98, 0.96, 0.92, 0.95)
const OUTLINE_COLOR := Color(0.10, 0.08, 0.14, 0.92)
const CORE_COLOR := Color(1.0, 0.35, 0.36, 0.95)

var _star_node: _StarReticle = null
var _active: bool = false


func _ready() -> void:
	layer = 4
	process_mode = Node.PROCESS_MODE_ALWAYS
	_star_node = _StarReticle.new()
	add_child(_star_node)
	visible = false


func set_active(enabled: bool) -> void:
	_active = enabled
	_sync_visibility()


func _process(delta: float) -> void:
	_sync_visibility()
	if not visible:
		return
	_star_node.global_position = get_viewport().get_mouse_position()
	_star_node.step(delta)


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			_star_node.pulse()


func _sync_visibility() -> void:
	visible = _active and not get_tree().paused


class _StarReticle extends Node2D:
	var _angle: float = 0.0
	var _pulse_scale: float = 1.0

	func step(delta: float) -> void:
		_angle = fmod(_angle + ROTATION_SPEED * delta, TAU)
		_pulse_scale = lerpf(_pulse_scale, 1.0, 1.0 - exp(-14.0 * delta))
		queue_redraw()

	func pulse() -> void:
		_pulse_scale = 1.42
		queue_redraw()

	func _draw() -> void:
		var pts := PackedVector2Array()
		pts.resize(8)
		for i in range(8):
			var r := (OUTER_RADIUS if i % 2 == 0 else INNER_RADIUS) * _pulse_scale
			var a := _angle + float(i) * (PI * 0.25)
			pts[i] = Vector2(cos(a) * r, sin(a) * r)

		var outline_pts := PackedVector2Array(pts)
		outline_pts.append(pts[0])
		draw_colored_polygon(pts, FILL_COLOR)
		draw_polyline(outline_pts, OUTLINE_COLOR, 1.8, true)
		draw_circle(Vector2.ZERO, 2.2 * _pulse_scale, CORE_COLOR)
