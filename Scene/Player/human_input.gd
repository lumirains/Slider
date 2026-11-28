## 人类玩家的输入源：把键盘/手柄翻译成 InputSource 契约的回答。
##
## 负责：
## - 按 player_id 取 project.godot [input] 里对应的一组动作（move_*1/2、dash1/2）
## - get_movement_direction：Input.get_axis 的直译
## - wants_dash：把"刚按下冲刺"缓存成待处理标志，被轮询消费一次即清零
##
## 不负责：
## - 不决定冲刺方向、不推进位移——实体拿走答案自己处理
## - 不知道自己挂在哪个玩家下面
##
## 约束：
## - 本项目里唯一读 Input 单例的游戏输入（玩家实体不许再碰）
## - 一次按下只消费一次。is_action_just_pressed 以渲染帧为单位，而一个渲染帧
##   可能跑多个物理帧：直接在 _physics_process 里轮询会把同一个按下读成多次。
##   所以在收到输入的当帧缓存，wants_dash() 消费一次即清零——这同时修掉了
##   旧版在 _input 里按事件触发时"一帧多个事件重复触发"的问题
class_name HumanInput
extends InputSource

## 玩家编号（1 或 2），决定读哪一组输入动作。由 main.add_player 注入。
@export var player_id: int = 1

# 输入动作名。在 _ready 里按 player_id 拼一次固定下来，
# 避免每帧去拼字符串（每帧都会产生新的 String，白给 GC 压力）。
var _move_left: StringName
var _move_right: StringName
var _move_up: StringName
var _move_down: StringName
var _dash_action: StringName

# "冲刺刚被按下"的待处理标志。见文件头约束。
var _dash_pending: bool = false


func _ready() -> void:
	_bind_input_actions()


# 每个输入事件都问一次 Input。just_pressed 在整个渲染帧内都为真，
# 同一帧来多少个事件也只会置一次标志，天然幂等。
func _input(_event: InputEvent) -> void:
	if Input.is_action_just_pressed(_dash_action):
		_dash_pending = true


func get_movement_direction() -> Vector2:
	return Vector2(
		Input.get_axis(_move_left, _move_right),
		Input.get_axis(_move_up, _move_down),
	)


func wants_dash() -> bool:
	var wants := _dash_pending
	_dash_pending = false
	return wants


## 把输入动作名按玩家编号拼好存起来。动作名定义在 project.godot 的 [input] 里。
func _bind_input_actions() -> void:
	assert(player_id == 1 or player_id == 2,
			"player_id 只认 1 或 2（project.godot 的 [input] 里只有这两组动作）")
	var suffix := str(player_id)
	_move_left = StringName("move_left" + suffix)
	_move_right = StringName("move_right" + suffix)
	_move_up = StringName("move_up" + suffix)
	_move_down = StringName("move_down" + suffix)
	_dash_action = StringName("dash" + suffix)
