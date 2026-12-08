## AI 共享飞控层（底层运动控制器）：把大脑的"期望运动朝向"翻译成实际推力。
##
## 负责：
## - 惯性侧向速度抵消：VelocityComponent.acceleration = 1.0 惯性极大，
##   主动抵消部分当前滑行速度，让船头判定区更快甩向大脑期望的朝向
## - 轻柔向心牵引：非冲刺锁头时，偏离场地中心越远叠加越明显的回中分量，减少贴墙卡角
##
## 不负责：
## - 战术决策（目标点、绕侧、冲刺时机由 RuleBrain / RlBrain 各自决定）
## - 接触任何场景树节点（纯 RefCounted 数学变换，可供规则大脑与 RL 大脑共用）
class_name AiFlightController
extends RefCounted

## 惯性速度补偿系数：desired_vel - current_vel * 它。
const STEER_VELOCITY_CANCEL: float = 0.72
## 微弱向心游荡牵引强度：偏离场地中心越远拉力越明显（非冲刺锁头时生效）。
const CENTER_PULL_STRENGTH: float = 0.22


## 将大脑输出的期望朝向（单位向量或 Vector2.ZERO）翻译成供 VelocityComponent 消费的推力方向。
func compute_thrust(snap: AiSnapshot, desired_dir: Vector2, arena: Rect2,
		apply_center_pull: bool = true,
		cancel_scale: float = STEER_VELOCITY_CANCEL) -> Vector2:
	if desired_dir.length_squared() < 0.0001:
		return Vector2.ZERO

	var unit_dir := desired_dir.normalized()
	var desired_vel := unit_dir * snap.self_max_speed
	var eff_cancel := cancel_scale if cancel_scale >= 0.0 else STEER_VELOCITY_CANCEL
	var steer := desired_vel - snap.self_velocity * eff_cancel
	var thrust := steer.normalized() if steer.length() >= 1.0 else unit_dir

	if apply_center_pull and arena.size != Vector2.ZERO:
		var to_center := arena.get_center() - snap.self_position
		var half_diag := arena.size.length() * 0.5
		if half_diag > 1.0 and to_center.length() > 1.0:
			var edge_ratio := clampf(to_center.length() / half_diag, 0.0, 1.0)
			var pull := to_center.normalized() * (CENTER_PULL_STRENGTH * edge_ratio)
			var blended := thrust + pull
			if blended.length() > 0.01:
				thrust = blended.normalized()

	return thrust
