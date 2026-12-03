## 对局计时组件：纯 1v1 模式下每秒递增正计时。
##
## 负责：
## - 每秒发出 add_one_second，用来显示"已经打了多久"
##
## 不负责：
## - 时间怎么显示（Main 订阅信号后自己格式化）
class_name TimeComponent
extends Node

## 每过一秒发一次。
signal add_one_second

@onready var one_second: Timer = %OneSecond


func _ready() -> void:
	one_second.timeout.connect(_on_one_second_timeout)


## 由 Main 在对局开始时调用，启动每秒正计时。
func start_timer() -> void:
	one_second.start()


func _on_one_second_timeout() -> void:
	add_one_second.emit()
