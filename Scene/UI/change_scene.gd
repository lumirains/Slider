## 转场遮罩：画面被黑洞吞没 → 通知外面的代码可以换场景了 → 反向播放揭幕并自我销毁。
##
## 时间线（由 change_scene.tscn 上的 Timer 与这里的 Tween 共同决定）：
## 0.0s  progress 0 -> 1，黑洞吞没全屏（0.3 秒）
## 0.3s  发出 change_scene_ready，调用方在这里切换场景
## 0.8s  Timer 触发，progress 1 -> 0，揭幕（0.3 秒）
## 1.1s  queue_free
##
## 为什么用信号通知，而不是让调用方 await 一个固定秒数：
## "屏幕已经盖满"这个时刻由动画决定，把 0.3 这个数字抄到四个调用点，
## 以后改动画时长就会漏改。信号只描述事实，不描述时长。
##
## 注意：本节点挂在 root 上（见 scene_loader.gd），所以换场景不会把它带走。
class_name SceneTransitionOverlay
extends CanvasLayer

## 单段转场动画的时长，单位秒。吞没与揭幕各用一遍。
const ANIMATION_DURATION: float = 0.3

@onready var color_rect: ColorRect = %ColorRect
@onready var timer: Timer = %Timer
## @onready 按声明顺序初始化，所以这里能拿到上面刚就绪的 color_rect。
@onready var _material: ShaderMaterial = color_rect.material

## 遮罩已经完全不透明、可以安全切换场景时发出。只发一次。
signal change_scene_ready


func _ready() -> void:
	timer.timeout.connect(_hide)

	# progress = 0 时 shader 是恒等拷贝，画面原样透出，不需要额外初始化。
	_show()


## progress 推到 1：黑洞吞没全屏，然后通知调用方。
func _show() -> void:
	var tween := create_tween()
	tween.tween_method(_set_progress, 0.0, 1.0, ANIMATION_DURATION).set_ease(Tween.EASE_IN)

	await tween.finished
	change_scene_ready.emit()


## progress 拉回 0：揭幕，然后销毁自己。
func _hide() -> void:
	var tween := create_tween()
	tween.tween_method(_set_progress, 1.0, 0.0, ANIMATION_DURATION).set_ease(Tween.EASE_OUT)

	await tween.finished
	queue_free()


## 写 shader 的 progress uniform。
## 必须走 set_shader_parameter，不能用 tween_property("shader_parameter/progress")：
## 后者依赖运行时属性表，遮罩刚被实例化的那一帧查不到这个属性，
## tween 会报错中断，change_scene_ready 永远不发出，SceneLoader 就挂死了
## （2026-11-28 实际发生过：遮罩没被释放，全屏 ColorRect 还会吃掉所有鼠标输入，
## 表现为游戏冻死在菜单上）。
func _set_progress(value: float) -> void:
	_material.set_shader_parameter("progress", value)
