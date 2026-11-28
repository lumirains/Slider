## 转场遮罩：把屏幕染成纯色 → 通知外面的代码可以换场景了 → 淡出并自我销毁。
##
## 时间线（由 change_scene.tscn 上的 Timer 与这里的 Tween 共同决定）：
## 0.0s  出现，从透明渐变到纯色（0.3 秒）
## 0.3s  发出 change_scene_ready，调用方在这里切换场景
## 0.8s  Timer 触发，淡回透明（0.3 秒）
## 1.1s  queue_free
##
## 为什么用信号通知，而不是让调用方 await 一个固定秒数：
## "屏幕已经盖满"这个时刻由动画决定，把 0.3 这个数字抄到四个调用点，
## 以后改动画时长就会漏改。信号只描述事实，不描述时长。
##
## 注意：本节点挂在 root 上（见 scene_loader.gd），所以换场景不会把它带走。
class_name SceneTransitionOverlay
extends CanvasLayer

@onready var color_rect: ColorRect = %ColorRect
@onready var timer: Timer = %Timer

## 遮罩已经完全不透明、可以安全切换场景时发出。只发一次。
signal change_scene_ready


func _ready() -> void:
	timer.timeout.connect(_hide)

	# 初始必须是全透明，否则第一帧会闪一下纯色。
	color_rect.modulate = Color(1, 1, 1, 0)
	_show()


## 渐入到纯色，然后通知调用方。
func _show() -> void:
	var tween := create_tween()
	tween.tween_property(color_rect, "modulate", Color(1, 1, 1, 1), 0.3)\
		.set_ease(Tween.EASE_IN)

	await tween.finished
	change_scene_ready.emit()


## 渐出到透明，然后销毁自己。
func _hide() -> void:
	var tween := create_tween()

	# 第一段耗时 0，作用是立刻把颜色对齐到"纯色"，
	# 防止渐入动画被打断时残留中间值。
	tween.tween_property(color_rect, "modulate", Color(1, 1, 1, 1), 0.0)
	tween.tween_property(color_rect, "modulate", Color(1, 1, 1, 0), 0.3)\
		.set_ease(Tween.EASE_OUT)

	await tween.finished
	queue_free()
