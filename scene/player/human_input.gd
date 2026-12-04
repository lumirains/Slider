## 人类玩家的输入源：把键盘/手柄/鼠标翻译成 InputSource 契约的回答。
##
## 负责：
## - 按 player_id 取 project.godot [input] 里对应的一组动作（move_*1/2、dash1/2）
## - 支持鼠标操控（仅 1P）：移动鼠标切换为朝鼠标方向推进，左键或右键触发冲刺；
##   按下键盘/手柄方向键时无缝切回键鼠/手柄方向输入
## - wants_dash：把"刚按下冲刺"缓存成待处理标志，被轮询消费一次即清零
##
## 不负责：
## - 不决定冲刺方向、不推进位移——实体拿走答案自己处理
## - 不隐藏/显示系统鼠标（由 Main / ModeChoose / PauseMenu 按场景阶段统一管理）
class_name HumanInput
extends InputSource

## 鼠标离飞船小于此距离（px）时输出零方向，避免到达光标位置后原地抽搐。
const MOUSE_DEADZONE: float = 12.0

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
# 是否当前由鼠标位置引导移动方向（移动鼠标开启，按下键盘/手柄方向键关闭）。
var _use_mouse_aim: bool = false
# 宿主玩家节点引用，用于在世界坐标系下读取鼠标位置。
var _owner_player: Node2D = null


func _ready() -> void:
	_bind_input_actions()
	_owner_player = get_parent() as Node2D


# 每个输入事件都问一次 Input。just_pressed 在整个渲染帧内都为真，
# 同一帧来多少个事件也只会置一次标志，天然幂等。
func _input(event: InputEvent) -> void:
	if Input.is_action_just_pressed(_dash_action):
		_dash_pending = true

	if player_id != 1:
		return

	if event is InputEventMouseMotion:
		_use_mouse_aim = true
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			_dash_pending = true


func get_movement_direction() -> Vector2:
	var axis := Vector2(
		Input.get_axis(_move_left, _move_right),
		Input.get_axis(_move_up, _move_down),
	)
	if axis.length_squared() > 0.0001:
		_use_mouse_aim = false
		return axis

	if player_id == 1 and _use_mouse_aim and is_instance_valid(_owner_player):
		var to_mouse := _owner_player.get_global_mouse_position() - _owner_player.global_position
		if to_mouse.length() > MOUSE_DEADZONE:
			return to_mouse.normalized()

	return Vector2.ZERO


func wants_dash() -> bool:
	var wants := _dash_pending
	_dash_pending = false
	return wants


## 当前是否正由鼠标控制移动朝向（供自定义四芒星光标决定跟随鼠标还是贴附船头）。
func is_using_mouse() -> bool:
	return _use_mouse_aim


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
