## AI 单拍决策输出（纯数据契约）。
##
## 负责：
## - 作为 AiBrainBase.decide() 的统一返回值，隔开"大脑怎么想"与"AiInput 怎么执行"
## - 附带可选的调试展示字段，让 F3 调试视图（AiDebugOverlay）对规则大脑与未来的
##   RL 大脑一视同仁
##
## 不负责：
## - 执行位移或冲刺（由 AiInput 缓存并转交给 Player）
class_name AiAction
extends RefCounted

## 期望运动朝向（通常为单位向量或 Vector2.ZERO）。
## use_steering = true 时由 AiInput 经 AiFlightController 自动抵消惯性侧漂；
## use_steering = false 时直接作为原始推力交给 Player（便于 RL 做裸推力对照实验）。
var move_direction: Vector2 = Vector2.ZERO
## 本拍是否希望触发一次冲刺。
var wants_dash: bool = false
## 是否启用共享飞控层（惯性速度补偿 + 边界向心牵引）。
var use_steering: bool = true
## 启用飞控层时是否叠加微弱向心牵引（冲刺锁头拍可置 false 以保证精确对准）。
var apply_center_pull: bool = true
## 飞控层惯性抵消系数覆盖（< 0 使用 AiFlightController 默认 0.72；RL 可设更低值保留高速弧线动量）。
var velocity_cancel_scale: float = -1.0

## —— 以下为可选调试字段，仅供 F3 可视化（AiDebugOverlay）使用 ——

## 当前大脑的状态/意图标签（如 "APPROACH" 或 "RL"）。
var state_label: String = ""
## 是否有可供绘制的导航目标点与预测接触点（端到端 RL 大脑可置 false）。
var has_debug_points: bool = false
## 导航目标点（世界坐标）。
var target_point: Vector2 = Vector2.ZERO
## 预测接触点（世界坐标）。
var contact_point: Vector2 = Vector2.ZERO
