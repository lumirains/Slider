## AI 感知：把注入的世界引用提炼成只读快照（AiSnapshot）。
##
## 负责：
## - build_snapshot：双方状态、威胁标记、视野内最近可拾取物
## - 视野限制（距离 + 夹角）：对手超出视野就"没看见"，快照只留
##   最后目击位置——盲区是 AI 会被绕后欺骗的全部原因
## - 标记"自己是否处于对手冲刺路径上"（对手顶头高速冲来，或贴脸朝向我）
##
## 不负责：
## - 调用节奏：由 AiInput 每 6 个物理帧问一次，本类自己不记时钟
## - 快照怎么解读、状态怎么切（AiBrain）
##
## 约束：
## - 引用全部注入，不做任何按组/按名的全局查找（TASTE 反模式 2）：
##   自己 = 输入源挂在的那个玩家（构造时的父子关系），
##   对手 = 玩家容器里另一个 Player，可拾取物来自敌人容器
## - 对手引用每拍现取、不缓存：复活会换新节点，缓存的引用会指到尸体
class_name AiPerception
extends RefCounted

## 视野半径，单位 px。再远一律视为没看见。
const VIEW_DISTANCE: float = 640.0
## 视野半角，弧度，左右各 100°。头朝哪就看到哪，背后约 160° 全是盲区。
const VIEW_HALF_ANGLE: float = PI * 5.0 / 9.0
## 记录朝向的最小速度，与 player.gd 记 _last_facing 用同一个数：
## 慢于此保持原朝向，避免刹停瞬间的方向抖动被当成转身。
const FACING_MIN_SPEED: float = 1.0

## 威胁判定：对手朝向与"对手→我"连线的最大夹角，弧度。
const THREAT_HALF_ANGLE: float = PI / 6.0
## 威胁判定的最大距离，单位 px。
const THREAT_DISTANCE: float = 520.0
## 对手速度达到它才算真威胁：普通巡航上限 800，冲刺 1600（player.gd 常量）。
## 只盯高速有个副作用——对手慢速逼近时不报警，这是刻意的：
## 全都报警会让 AI 永远在后退。贴脸那条线兜住近身的情况。
const THREAT_SPEED: float = 900.0
## 贴脸威胁距离：对手再慢，贴这么近且朝向我就是威胁，单位 px。
const POINT_BLANK_DISTANCE: float = 140.0

var _owner: Player
var _players_container: Node2D
var _enemies_container: Node2D

# 感知的记忆：没看见的拍子里，快照靠它们续写"最后目击"。
var _self_facing: Vector2 = Vector2.UP
var _last_opponent_position: Vector2 = Vector2.ZERO
var _last_opponent_velocity: Vector2 = Vector2.ZERO
var _last_opponent_facing: Vector2 = Vector2.UP


## 注入引用。三个参数类型各不相同，且只有一个调用点（AiInput._ready），见文件头约束。
func set_up(owner_player: Player, players_container: Node2D, enemies_container: Node2D = null) -> void:
	_owner = owner_player
	_players_container = players_container
	_enemies_container = enemies_container


func build_snapshot(now: float) -> AiSnapshot:
	var snap := AiSnapshot.new()
	snap.time = now

	snap.self_position = _owner.global_position
	snap.self_velocity = _owner.velocity
	snap.self_max_speed = _owner.velocity_component.max_speed
	snap.self_is_dead = _owner.is_dead()
	_update_self_facing()
	snap.self_facing = _self_facing

	var opponent := _find_opponent()
	if opponent != null:
		_observe_opponent(opponent, snap)
	else:
		_observe_absent_opponent(snap)

	var pickup := _nearest_pickup()
	if pickup != null:
		snap.has_pickup = true
		snap.pickup_position = pickup.global_position
		snap.pickup_distance = snap.self_position.distance_to(snap.pickup_position)

	return snap


## 观察对手：活着且在视野内才更新"目击"；威胁标记只在看见时才有意义
## （看不见的人谈不上威胁——这正是被绕后的过程）。
func _observe_opponent(opponent: Player, snap: AiSnapshot) -> void:
	snap.opponent_is_alive = not opponent.is_dead()

	var position := opponent.global_position
	var velocity := opponent.velocity
	var seen := snap.opponent_is_alive and _is_in_view(position)

	if seen:
		_last_opponent_position = position
		_last_opponent_velocity = velocity
		if velocity.length() > FACING_MIN_SPEED:
			_last_opponent_facing = velocity.normalized()

	snap.opponent_seen = seen
	snap.opponent_position = _last_opponent_position
	# 记忆里的对手不会动：没看见就把速度归零，预测接触点随之退化成最后目击位置。
	snap.opponent_velocity = _last_opponent_velocity if seen else Vector2.ZERO
	snap.opponent_facing = _last_opponent_facing

	snap.in_opponent_dash_path = seen \
			and _is_on_opponent_dash_path(snap.self_position, position, velocity, _last_opponent_facing)


## 对手节点不在场（死亡 queue_free 后到复活的窗口）：与"活着但没看见"
## 同语义——快照续写最后目击位置、速度归零。少这一步，快照会停在
## 默认零值 (0,0)，决策就把目标点算到场地左上角（契约见 ai_snapshot.gd）。
func _observe_absent_opponent(snap: AiSnapshot) -> void:
	snap.opponent_is_alive = false
	snap.opponent_seen = false
	snap.opponent_position = _last_opponent_position
	snap.opponent_velocity = Vector2.ZERO
	snap.opponent_facing = _last_opponent_facing


## 自己的朝向跟随速度方向，慢速时保持原朝向（与 player.gd 同一规则）。
func _update_self_facing() -> void:
	if _owner.velocity.length() > FACING_MIN_SPEED:
		_self_facing = _owner.velocity.normalized()


## 本游戏固定两名玩家：容器里除自己以外的那个 Player 就是对手。
func _find_opponent() -> Player:
	for child in _players_container.get_children():
		if child is Player and child != _owner:
			return child
	return null


## 视野 = 距离 + 夹角。
func _is_in_view(target_position: Vector2) -> bool:
	var offset := target_position - _owner.global_position
	var distance := offset.length()
	if distance > VIEW_DISTANCE:
		return false
	# 重合时方向没有意义，直接算看见。
	if distance < 1.0:
		return true
	return absf(_self_facing.angle_to(offset)) <= VIEW_HALF_ANGLE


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


## 视野内最近的可拾取物（限时模式刷出的敌人，消散中的不算）。
## 敌人不会动也不会骗人，只按距离筛、不做夹角限制。
func _nearest_pickup() -> Node2D:
	if _enemies_container == null or not is_instance_valid(_enemies_container):
		return null

	var best: Node2D = null
	var best_distance := VIEW_DISTANCE

	for child in _enemies_container.get_children():
		if not (child is Enemy) or not child.is_collectible():
			continue
		var distance := _owner.global_position.distance_to(child.global_position)
		if distance <= best_distance:
			best = child
			best_distance = distance

	return best
