## 人类玩家的纯鼠标输入源：把鼠标位置与左右键点击翻译成 InputSource 契约的回答。
##
## 负责：
## - 飞船始终朝鼠标位置推进（小于死区距离则输出零向量避免抽搐）
## - 左键或右键按下触发一次冲刺（缓存标志，消费一次即清零）
##
## 不负责：
## - 不隐藏/显示系统鼠标（由 Main / ModeChoose / PauseMenu 按场景阶段统一管理）
class_name HumanInput
extends InputSource

## 鼠标离飞船小于此距离（px）时输出零方向，避免到达光标位置后原地抽搐。
const MOUSE_DEADZONE: float = 12.0

## 玩家编号（单机模式下固定为 1）。由 main.add_player 注入。
@export var player_id: int = 1

var _dash_pending: bool = false
var _owner_player: Node2D = null


func _ready() -> void:
	_owner_player = get_parent() as Node2D


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			_dash_pending = true


func get_movement_direction() -> Vector2:
	if not is_instance_valid(_owner_player):
		return Vector2.ZERO
	var to_mouse := _owner_player.get_global_mouse_position() - _owner_player.global_position
	if to_mouse.length() > MOUSE_DEADZONE:
		return to_mouse.normalized()
	return Vector2.ZERO


func wants_dash() -> bool:
	var wants := _dash_pending
	_dash_pending = false
	return wants
