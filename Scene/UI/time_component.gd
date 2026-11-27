## 对局计时组件：限时模式倒计时，纯净模式正计时。
##
## 负责：
## - 限时模式：倒计时归零时发出 gameover
## - 纯净模式：每秒发出 add_one_second，用来显示"已经打了多久"
##
## 不负责：
## - 时间怎么显示（Main 订阅信号后自己格式化）
## - 归零之后做什么（Main 收到 gameover 后决定）
##
## 约束：内部两个 Timer 互斥，choose_game_mode 只会启动其中一个。
extends Node

## 限时模式下剩余秒数，供 Main 每帧读取显示。
var left_time: int = 0

## 纯净模式：每过一秒发一次。
signal add_one_second

## 限时模式：倒计时归零时发一次。
signal gameover

## 是否在倒计时。false 时走正计时分支。
var _is_counting_down: bool = false

@onready var one_second: Timer = %OneSecond
@onready var count_down: Timer = %CountDown


func _ready() -> void:
	one_second.timeout.connect(_on_one_second_timeout)
	count_down.timeout.connect(_on_count_down)


func _process(_delta: float) -> void:
	if not _is_counting_down:
		return

	# time_left 是 float，向下取整再交给 UI，避免显示成 1.999 秒。
	left_time = floori(count_down.time_left)


## 由 Main 在对局开始时调用，决定走哪条计时分支。
func choose_game_mode(mode: int, duration_seconds: int) -> void:
	if mode == GameMode.PURE:
		# 纯净模式没有时限，只累计已用时间。
		one_second.start()
	else:
		count_down.start(duration_seconds)
		_is_counting_down = true


func _on_one_second_timeout() -> void:
	add_one_second.emit()


func _on_count_down() -> void:
	gameover.emit()
