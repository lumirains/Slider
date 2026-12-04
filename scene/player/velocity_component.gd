## 运动学组件：把"想去哪"变成"实际速度"，并驱动 CharacterBody2D 位移。
##
## 负责：
## - 按加速度把当前速度平滑逼近目标速度
## - 调用 move_and_slide 推进位移，并把碰撞后的速度回写到自身
##
## 不负责：
## - 读取输入（由持有者算出方向后传入）
## - 冲刺等特殊状态（由持有者直接改写 velocity）
##
## 约束：
## - 只在 _physics_process 中调用，delta 必须来自物理帧，否则不同帧率下手感不一致
class_name VelocityComponent
extends Node

## 速度上限，单位 px/s。
## 调到 400 以下会失去滑行感；900 以上容易穿过 16px 宽的边界。
@export var max_speed: float = 800.0

## 加速度系数，越大越跟手。它是指数平滑的系数，不是每帧固定增量。
@export var acceleration: float = 1.0

## 当前速度，单位 px/s。位移结束后会被 move_and_slide 的结果覆盖。
var velocity: Vector2 = Vector2.ZERO


## 把速度朝 direction * max_speed 逼近。
## accel_scale / speed_scale 允许持有者在特殊状态（如冲刺冷却）下临时缩放机动性。
## delta 必须来自物理帧，调用点只在 _physics_process。
func accelerate_in_direction(direction: Vector2, delta: float,
		accel_scale: float = 1.0, speed_scale: float = 1.0) -> void:
	var desired_velocity := direction * (max_speed * speed_scale)
	# 用 1 - exp(-a*dt) 而不是固定系数：固定系数在 144Hz 下会明显更"滑"。
	velocity = velocity.lerp(desired_velocity, 1.0 - exp(-acceleration * accel_scale * delta))


## 推进一帧位移。碰撞后的实际速度会回写到 velocity。
func move(character_body: CharacterBody2D) -> void:
	character_body.velocity = velocity
	character_body.move_and_slide()
	velocity = character_body.velocity
