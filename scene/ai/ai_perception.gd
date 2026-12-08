## AI 感知：把注入的世界引用提炼成只读快照（AiSnapshot）。
##
## 负责：
## - build_snapshot：上帝视角全图感知双方位置/速度/朝向、对手冲刺威胁标记与可选可拾取物
## - 对手死亡或复活缺席窗口内，续写"最后目击位置"并把速度归零（防目标点退回 (0,0)）
## - 标记"自己是否处于对手冲刺路径上"（对手顶头高速冲来，或贴脸朝向我）
##
## 不负责：
## - 调用节奏：由 AiInput 按固定物理帧节拍问一次，本类自己不记时钟
## - 快照怎么解读、状态怎么切（AiBrain）
##
## 约束：
## - 本游戏是上帝视角的 1v1 对战，不设视野距离或背后盲区：对手存活在场即全程可见
## - 引用全部注入，不做任何按组/按名的全局查找：
##   自己 = 输入源挂在的那个玩家（构造时的父子关系），
##   对手 = 玩家容器里另一个 Player
## - 对手引用每拍现取、不缓存：复活会换新节点，缓存的引用会指到尸体
class_name AiPerception
extends RefCounted

## 记录朝向的最小速度，与 player.gd 记 _last_facing 用同一个数：
## 慢于此保持原朝向，避免刹停瞬间的方向抖动被当成转身。
const FACING_MIN_SPEED: float = 1.0

## 威胁判定：对手朝向与"对手→我"连线的最大夹角，弧度（约 28°）。
const THREAT_HALF_ANGLE: float = PI / 6.5
## 威胁判定的最大距离，单位 px。
const THREAT_DISTANCE: float = 460.0
## 对手速度达到它才算高速威胁：普通巡航上限 1100，冲刺 2200（player.gd 常量）。
## 只盯高速有个副作用——对手慢速逼近时不报警，这是刻意的：
## 全都报警会让 AI 永远在后退。贴脸那条线兜住近身的情况。
const THREAT_SPEED: float = 1250.0
## 贴脸威胁距离：对手再慢，贴这么近且正对着我就是威胁，单位 px。
const POINT_BLANK_DISTANCE: float = 150.0

var _owner: Player
var _players_container: Node2D
var _powerups_container: Node2D = null

# 感知的记忆：对手死亡/缺席窗口内，快照靠它们续写"最后目击"。
var _last_opponent_position: Vector2 = Vector2.ZERO
var _last_opponent_velocity: Vector2 = Vector2.ZERO
var _last_opponent_facing: Vector2 = Vector2.UP


## 注入引用。仅由 AiInput._ready 调用。
func set_up(owner_player: Player, players_container: Node2D, powerups_container: Node2D = null) -> void:
	_owner = owner_player
	_players_container = players_container
	_powerups_container = powerups_container


func build_snapshot(now: float) -> AiSnapshot:
	var snap := AiSnapshot.new()
	snap.time = now

	snap.self_position = _owner.global_position
	snap.self_velocity = _owner.velocity
	snap.self_max_speed = _owner.velocity_component.max_speed
	snap.self_is_dead = _owner.is_dead()
	snap.self_dash_cooldown = _owner.get_dash_cooldown_left()
	snap.self_is_lethal = _owner.is_lethal()
	snap.self_is_invulnerable = _owner.is_invulnerable()
	snap.self_has_super_dash = _owner.has_buff(Powerup.Type.SUPER_DASH)
	snap.self_facing = _owner.get_facing()

	var opponent := _find_opponent()
	if opponent != null:
		_observe_opponent(opponent, snap)
	else:
		_observe_absent_opponent(snap)

	var orb := _nearest_powerup()
	if orb != null:
		snap.has_powerup = true
		snap.powerup_position = orb.global_position
		snap.powerup_distance = snap.self_position.distance_to(orb.global_position)

	return snap


## 上帝视角观察对手：只要活着即全程可见；已进入死亡流程则按缺席语义续写最后目击位置。
func _observe_opponent(opponent: Player, snap: AiSnapshot) -> void:
	snap.opponent_is_alive = not opponent.is_dead()
	var seen := snap.opponent_is_alive

	var position := opponent.global_position
	var velocity := opponent.velocity

	if seen:
		_last_opponent_position = position
		_last_opponent_velocity = velocity
		# 直接读对手实体自身维护的真实朝向，防止混战切换静止目标时串台继承旧对手朝向。
		_last_opponent_facing = opponent.get_facing()

	snap.opponent_seen = seen
	snap.opponent_position = _last_opponent_position
	snap.opponent_velocity = _last_opponent_velocity if seen else Vector2.ZERO
	snap.opponent_facing = _last_opponent_facing
	snap.opponent_dash_cooldown = opponent.get_dash_cooldown_left() if seen else 0.0
	snap.opponent_is_lethal = opponent.is_lethal() if seen else false
	snap.opponent_is_invulnerable = opponent.is_invulnerable() if seen else false
	snap.opponent_has_super_dash = opponent.has_buff(Powerup.Type.SUPER_DASH) if seen else false

	# 只有对手当前致命，或者冲刺就绪随时可瞬间致命，才触发紧急冲刺路径闪避。
	var opponent_can_threaten := seen and (snap.opponent_is_lethal or snap.opponent_dash_cooldown <= 0.0)
	snap.in_opponent_dash_path = opponent_can_threaten \
			and _is_on_opponent_dash_path(snap.self_position, position, velocity, _last_opponent_facing)


## 对手节点不在场（死亡 queue_free 后到复活的窗口）：快照续写最后目击位置、
## 速度归零。少这一步，快照会停在默认零值 (0,0)，决策就把目标点算到场地左上角。
func _observe_absent_opponent(snap: AiSnapshot) -> void:
	snap.opponent_is_alive = false
	snap.opponent_seen = false
	snap.opponent_position = _last_opponent_position
	snap.opponent_velocity = Vector2.ZERO
	snap.opponent_facing = _last_opponent_facing
	snap.opponent_dash_cooldown = 0.0
	snap.opponent_is_lethal = false
	snap.opponent_is_invulnerable = false
	snap.opponent_has_super_dash = false


## 多目标选择（同时兼容 1v1 与多 AI 混战）：
## 1. 优先锁定正在威胁自己的存活对手（朝我冲刺或贴脸瞄准），保证混战中能及时躲避偷袭；
## 2. 否则锁定距离最近的存活对手（处于冲刺冷却虚弱期的目标给 0.78x 距离加权，鼓励收割）。
func _find_opponent() -> Player:
	var best_threat: Player = null
	var best_threat_dist := INF
	var best_target: Player = null
	var best_target_score := INF
	var self_pos := _owner.global_position

	for child in _players_container.get_children():
		if not (child is Player) or child == _owner:
			continue
		var candidate := child as Player
		if candidate.is_dead():
			continue

		var pos := candidate.global_position
		var vel := candidate.velocity
		var facing := candidate.get_facing()
		var dist := self_pos.distance_to(pos)

		var can_threaten := candidate.is_lethal() or candidate.get_dash_cooldown_left() <= 0.0
		if can_threaten and _is_on_opponent_dash_path(self_pos, pos, vel, facing):
			if dist < best_threat_dist:
				best_threat_dist = dist
				best_threat = candidate

		var score := dist * (0.78 if candidate.get_dash_cooldown_left() > 0.2 else 1.0)
		if score < best_target_score:
			best_target_score = score
			best_target = candidate

	if best_threat != null:
		return best_threat
	return best_target


## 自己是否在对手冲刺路径上：对手朝向大致指着我，并且高速冲来或已贴脸。
func _is_on_opponent_dash_path(self_position: Vector2, opponent_position: Vector2,
		opponent_velocity: Vector2, opponent_facing: Vector2) -> bool:
	var to_self := self_position - opponent_position
	var distance := to_self.length()
	if distance > THREAT_DISTANCE:
		return false

	var is_fast := opponent_velocity.length() >= THREAT_SPEED
	var is_point_blank := distance <= POINT_BLANK_DISTANCE
	if not is_fast and not is_point_blank:
		return false

	if distance < 1.0:
		return true

	return absf(opponent_facing.angle_to(to_self)) <= THREAT_HALF_ANGLE


## 查找场地中距离自己最近的可拾取增益球。
func _nearest_powerup() -> Powerup:
	if _powerups_container == null or not is_instance_valid(_powerups_container):
		return null
	var best: Powerup = null
	var best_dist := INF
	for child in _powerups_container.get_children():
		if not (child is Powerup):
			continue
		var orb := child as Powerup
		if not orb.is_collectible():
			continue
		var d := _owner.global_position.distance_to(orb.global_position)
		if d < best_dist:
			best = orb
			best_dist = d
	return best
