## 转场遮罩：把屏幕染成纯色 → 通知外面的代码可以换场景了 → 淡出并自我销毁。
##
## 时间线（由 change_scene.tscn 上的 Timer 与这里的 Tween 共同决定）：
## 0.0s   出现，波普圆点从透明膨胀到满屏（0.5 秒）
## 0.5s   发出 change_scene_ready，调用方在这里切换场景
## 0.95s  Timer 触发，波普圆点收缩退回透明（0.5 秒）
## 1.45s  queue_free
##
## 为什么用信号通知，而不是让调用方 await 一个固定秒数：
## "屏幕已经盖满"这个时刻由动画决定，把 0.3 这个数字抄到四个调用点，
## 以后改动画时长就会漏改。信号只描述事实，不描述时长。
##
## 注意：本节点挂在 root 上（见 scene_loader.gd），所以换场景不会把它带走。
class_name SceneTransitionOverlay
extends CanvasLayer

## 八个随机波浪扫屏方向（度）：覆盖四正方向与四对角方向。
const WAVE_ANGLES_DEG: Array[float] = [
	0.0, 45.0, 90.0, 135.0, 180.0, -135.0, -90.0, -45.0,
]

@onready var color_rect: ColorRect = %ColorRect
@onready var timer: Timer = %Timer

## 遮罩已经完全不透明、可以安全切换场景时发出。只发一次。
signal change_scene_ready


func _ready() -> void:
	timer.timeout.connect(_hide)

	if color_rect.material is ShaderMaterial:
		(color_rect.material as ShaderMaterial).set_shader_parameter(
				"wave_angle_deg", WAVE_ANGLES_DEG.pick_random())

	# 初始必须是全透明，否则第一帧会闪一下纯色。
	color_rect.modulate = Color(1, 1, 1, 0)
	_show()


## 渐入到满屏，然后通知调用方。
func _show() -> void:
	var tween := create_tween()
	tween.tween_property(color_rect, "modulate", Color(1, 1, 1, 1), 0.5)\
		.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)

	await tween.finished
	change_scene_ready.emit()


## 渐出到透明，然后销毁自己。
func _hide() -> void:
	var tween := create_tween()

	# 第一段耗时 0，作用是立刻把进度对齐到满屏，
	# 防止渐入动画被打断时残留中间值。
	tween.tween_property(color_rect, "modulate", Color(1, 1, 1, 1), 0.0)
	tween.tween_property(color_rect, "modulate", Color(1, 1, 1, 0), 0.5)\
		.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)

	await tween.finished
	queue_free()
