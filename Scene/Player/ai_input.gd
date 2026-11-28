## AI 输入源（桩）：占住 2P 的 InputSource 位置，让单人模式的接线先跑通。
##
## 负责：
## - 按 InputSource 契约回答"想去哪、想不想冲刺"，本阶段固定回答待机
##
## 不负责：
## - 任何游戏行为：现在只会站着不动、永远不冲刺
## - 感知、决策、行动、难度——真 AI 在 ROADMAP 第 3 节实现
##
## 约束：
## - 只实现 InputSource 契约，不读 Input 单例、不引用任何场景节点
## - 第 3 节实现真 AI 时，对手、边界、可拾取物等引用由 main.add_player 注入
##   （ROADMAP 第 2 节），不许从树上全局查找（TASTE 反模式 2）
class_name AiInput
extends InputSource


## 桩回答：哪儿都不去。真 AI 在 ROADMAP 第 3 节实现。
func get_movement_direction() -> Vector2:
	return Vector2.ZERO


## 桩回答：永远不冲刺。真 AI 在 ROADMAP 第 3 节实现。
func wants_dash() -> bool:
	return false
