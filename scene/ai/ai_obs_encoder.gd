## RL 观测与动作编解码器：在 AiSnapshot / AiAction 与神经网络向量之间做无状态变换。
##
## 负责：
## - encode：将只读快照转为固定 20 维相对坐标系浮点向量（平移与旋转不变）
## - decode_action：将 Discrete(18) 离散动作索引还原为世界空间的 AiAction
##
## 不负责：
## - 神经网络推理（rl_brain.gd）
## - 惯性速度抵消与向心牵引（由 AiFlightController 统一完成）
class_name AiObsEncoder
extends RefCounted

const OBS_DIM: int = 24
const ACTION_COUNT: int = 18

const DIST_NORM: float = 800.0
const SPEED_NORM: float = 1100.0

## 8 个相对 to_opp 的朝向角（索引 8 表示顺当前速度方向全速直线滑行，鼓励高速狗斗）。
const RELATIVE_ANGLES: Array[float] = [
	0.0,
	deg_to_rad(30.0),
	deg_to_rad(75.0),
	deg_to_rad(120.0),
	PI,
	deg_to_rad(-120.0),
	deg_to_rad(-75.0),
	deg_to_rad(-30.0),
]


## 计算以"自己 -> 对手"为正前方的单位基准向量。
static func forward_axis(snap: AiSnapshot) -> Vector2:
	var to_opp := snap.opponent_position - snap.self_position
	var dist := to_opp.length()
	if dist > 0.001:
		return to_opp / dist
	if snap.self_facing.length_squared() > 0.001:
		return snap.self_facing.normalized()
	return Vector2.RIGHT


## 将快照编码为 20 维相对观测向量（训练端与 RlBrain 推理端共用同一实现）。
static func encode(snap: AiSnapshot, arena: Rect2) -> PackedFloat32Array:
	var obs := PackedFloat32Array()
	obs.resize(OBS_DIM)

	var to_opp := snap.opponent_position - snap.self_position
	var dist := to_opp.length()
	var fwd := forward_axis(snap)
	var right := Vector2(-fwd.y, fwd.x)

	obs[0] = clampf(dist / DIST_NORM, 0.0, 1.0)
	obs[1] = clampf(snap.self_velocity.dot(fwd) / SPEED_NORM, -3.5, 3.5)
	obs[2] = clampf(snap.self_velocity.dot(right) / SPEED_NORM, -3.5, 3.5)
	obs[3] = clampf(snap.opponent_velocity.dot(fwd) / SPEED_NORM, -3.5, 3.5)
	obs[4] = clampf(snap.opponent_velocity.dot(right) / SPEED_NORM, -3.5, 3.5)

	var self_face := snap.self_facing.normalized() if snap.self_facing.length_squared() > 0.001 else Vector2.UP
	var opp_face := snap.opponent_facing.normalized() if snap.opponent_facing.length_squared() > 0.001 else Vector2.UP
	obs[5] = self_face.dot(fwd)
	obs[6] = self_face.dot(right)
	obs[7] = opp_face.dot(-fwd)
	obs[8] = opp_face.dot(-right)

	obs[9] = clampf(snap.self_dash_cooldown / Player.DASH_COOLDOWN_DURATION, 0.0, 1.0)
	obs[10] = 1.0 if snap.self_is_invulnerable else 0.0
	obs[11] = clampf(snap.opponent_dash_cooldown / Player.DASH_COOLDOWN_DURATION, 0.0, 1.0)
	obs[12] = 1.0 if snap.opponent_is_invulnerable else 0.0

	if arena.size.x > 1.0 and arena.size.y > 1.0:
		obs[13] = clampf((snap.self_position.x - arena.position.x) / arena.size.x, 0.0, 1.0)
		obs[14] = clampf((arena.end.x - snap.self_position.x) / arena.size.x, 0.0, 1.0)
		obs[15] = clampf((snap.self_position.y - arena.position.y) / arena.size.y, 0.0, 1.0)
		obs[16] = clampf((arena.end.y - snap.self_position.y) / arena.size.y, 0.0, 1.0)
	else:
		obs[13] = 0.5
		obs[14] = 0.5
		obs[15] = 0.5
		obs[16] = 0.5

	if snap.has_powerup:
		var to_orb := snap.powerup_position - snap.self_position
		obs[17] = 1.0
		obs[18] = clampf(to_orb.dot(fwd) / DIST_NORM, -1.5, 1.5)
		obs[19] = clampf(to_orb.dot(right) / DIST_NORM, -1.5, 1.5)
	else:
		obs[17] = 0.0
		obs[18] = 0.0
		obs[19] = 0.0

	obs[20] = 1.0 if snap.self_is_lethal else 0.0
	obs[21] = 1.0 if snap.opponent_is_lethal else 0.0
	obs[22] = 1.0 if snap.self_has_super_dash else 0.0
	obs[23] = 1.0 if snap.opponent_has_super_dash else 0.0

	return obs


## 将离散动作索引 [0..17] 解码为 AiAction。
static func decode_action(action_id: int, snap: AiSnapshot, use_steering: bool = true) -> AiAction:
	var clamped := clampi(action_id, 0, ACTION_COUNT - 1)
	var dir_idx := clamped % 9
	var wants_dash := clamped >= 9

	var action := AiAction.new()
	if dir_idx == 8:
		# 索引 8：顺当前速度方向全速巡航/直线掠袭（静止时朝对手方向起步），移除原地刹停诱因
		if snap.self_velocity.length_squared() > 16.0:
			action.move_direction = snap.self_velocity.normalized()
		else:
			action.move_direction = forward_axis(snap)
	else:
		action.move_direction = forward_axis(snap).rotated(RELATIVE_ANGLES[dir_idx])
	action.wants_dash = wants_dash
	action.use_steering = use_steering
	action.apply_center_pull = not wants_dash
	# 低惯性抵消（0.20）：保留轻柔纠偏同时避免离散动作切换触发高频反向刹车，维持 550~850px/s 高速弧线
	action.velocity_cancel_scale = 0.20
	action.state_label = "RL_DASH" if wants_dash else "RL"
	action.has_debug_points = false
	return action
