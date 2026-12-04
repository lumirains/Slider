## 输入契约：回答实体"想去哪、想不想冲刺"。
##
## 负责：
## - 定义 get_movement_direction / wants_dash 两个问题的形状
## - 默认回答"哪儿都不去、不想冲刺"，让没有注入输入源的实体安静待机
##
## 不负责：
## - 不读 Input 单例、不知道动作名。实现者只回答"想去哪"，别的都不知道；
##   读输入是对外系统的知识，封在具体实现（如 HumanInput）里
## - 不管答案怎么被消费（实体在 _physics_process 里自行决定轮询节奏）
##
## 约束：
## - wants_dash() 是"一次性回答"：一次按下只允许回答一次 true，
##   之后必须回到 false，直到下一次新按下
class_name InputSource
extends Node


## 想移动的方向。未归一化：摇杆推一半就只走一半。
func get_movement_direction() -> Vector2:
	return Vector2.ZERO


## 这一帧想不想冲刺。返回 true 即视为该意愿已被消费。
func wants_dash() -> bool:
	return false
