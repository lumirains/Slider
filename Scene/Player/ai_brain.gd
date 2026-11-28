## AI 决策：状态机。吃感知快照，吐"想去哪、想不想冲刺"。
##
## 负责：
## - APPROACH / STRAFE / CHARGE / RECOVER / EVADE / COLLECT 六个状态的
##   进入、退出与停留时间守门；所有切换集中在 _transition_to()，没有别处改状态
## - 每拍给出导航目标点、预测接触点与移动方向；冲刺意愿只在 CHARGE 里产生，
##   以"一次性待消费"标志交给 AiInput（契约见 input_source.gd）
## - 目标点 = 对手位置 + 对手速度 × 提前量，再叠加瞄准误差（3.4 核心难点：
##   头部朝向由速度方向决定，"瞄准"就是"往哪移动"，所以接触瞬间的移动方向
##   必须指向对手身体——全部状态的目标点都围绕这个接触点展开）
## - 发出 state_changed 信号（带 AI 时间轴时间戳），供决策日志回放决策链
##
## 不负责：
## - 位移与冲刺的执行：方向交给 velocity_component，冲刺由 player.gd 的
##   dash() 完成（AI 没有专属冲刺，wants_dash 只回答"想不想"）
## - 快照的采集与真伪（ai_perception.gd）
##
## 约束：
## - EVADE 是唯一不受"当前状态最短停留时间"限制的入口：被对手顶头瞄准时
##   多守一拍就可能死，所以任何状态（含停留期内）都能进 EVADE；
##   EVADE 自身仍有最短停留时间，防止它和其他状态来回抖动
## - COLLECT 只在限时模式存在（is_timed_mode 注入）
class_name AiBrain
extends RefCounted

## 状态切换时发出。from/to 是 State 枚举值，at_time 是 AI 时间轴
## （物理帧累计秒，与 AiInput._ai_time 同源）。决策日志靠它记行；
## 没有日志的消费方可以不连。
signal state_changed(from_state: int, to_state: int, at_time: float)

enum State {
	## 直追预测接触点。没见过对手时朝场地中心找。
	APPROACH,
	## 近距离但角度不佳，绕着对手兜圈子找进攻角度。
	STRAFE,
	## 决定冲了：距离够近且速度方向对准时在这里发出冲刺意愿。
	CHARGE,
	## 冲刺后的收尾：边退边侧移，最短停留同时是两次冲刺的冷却。
	RECOVER,
	## 对手顶头瞄着我：垂直于冲刺线闪避。
	EVADE,
	## 限时模式专有：去捡最近的敌人（撞到 +1 分）。
	COLLECT,
}

## 各状态最短停留时间，单位秒。决策每 0.1 秒重评一次（感知节拍），
## 没有下限就会在相邻状态间横跳。RECOVER 的 0.6 秒同时是冲刺冷却——
## 冲刺本身只要 0.2 秒（player.gd 的 DASH_BOOST/RECOVER 时长之和）。
const MIN_DWELL := {
	State.APPROACH: 0.4,
	State.STRAFE: 0.5,
	State.CHARGE: 0.15,
	State.RECOVER: 0.6,
	State.EVADE: 0.25,
	State.COLLECT: 0.6,
}

## 距对手小于它就不再直追，改绕圈找角度，单位 px。
const STRAFE_RANGE: float = 300.0
## 绕圈半径，单位 px。和冲刺触发距离同一量级，绕出来就能接冲刺。
const STRAFE_ORBIT_RADIUS: float = 240.0
## 冲刺的对准半角：自身朝向（=速度方向）与指向接触点连线的夹角小于它
## 才进 CHARGE、才发冲刺。冲刺方向取的是当前速度（player._dash_direction），
## 速度没对准就冲等于把头送偏。取 12° 是因为速度是指数平滑的，
## 转向慢，进 CHARGE 时一般已经基本对准。
const CHARGE_HALF_ANGLE: float = PI / 15.0
## CHARGE 里迟迟打不出冲刺就放弃退回 STRAFE，单位秒。
const CHARGE_GIVE_UP_TIME: float = 0.3
## RECOVER 撤退的目标距离，单位 px。
const RECOVER_DISTANCE: float = 420.0
## EVADE 朝垂直方向闪避的目标距离，单位 px。
const EVADE_LEAP: float = 260.0
## COLLECT 时对手逼到这个距离就放弃捡分回防，单位 px。
const PICKUP_ABANDON_DISTANCE: float = 200.0
## 目标点离自身小于它就输出零方向（到位了），避免在目标点两侧来回蹭。
const ARRIVE_THRESHOLD: float = 4.0

## 状态名表，给调试可视化（F3）用，键与 State 一一对应。
const STATE_NAMES := {
	State.APPROACH: "APPROACH",
	State.STRAFE: "STRAFE",
	State.CHARGE: "CHARGE",
	State.RECOVER: "RECOVER",
	State.EVADE: "EVADE",
	State.COLLECT: "COLLECT",
}

## 难度参数组，由 AiInput 注入；不给就是中等难度（字段默认值）。
var difficulty: AiDifficulty = AiDifficulty.new()
## 随机源：绕圈起手方向与瞄准误差从这里出。由 main 注入本局共用实例并播种
## （同 seed 同结果，ROADMAP 第 4 节）；不经 main 的用法（如 tests/ai_smoke.gd）
## 不注入，用自建的这个——new() 自带随机种子，每次运行都不同。
var rng := RandomNumberGenerator.new()
## 场地范围（世界坐标，已内收留白），由 AiInput 注入。目标点先夹回场内再算方向。
var arena: Rect2 = Rect2()
## 是否限时模式，由 AiInput 注入；只有它才有 COLLECT。
var is_timed_mode: bool = false

var _state: State = State.APPROACH
var _state_time: float = 0.0
## 决策时间轴：update 收到的 dt 累计，等于 AiInput 的 _ai_time。
## state_changed 信号的时间戳取它，同一局的两个 AI 可对齐。
var _elapsed_time: float = 0.0
var _dash_pending: bool = false
## 绕圈侧（±1），STRAFE / RECOVER / EVADE 共用：进了哪边就沿哪边走，
## 换状态不换边，避免"刚往左又立刻往右"。EVADE 撞墙时才会翻边。
var _orbit_side: float = 1.0
## 本拍的瞄准误差（弧度），每次 update 重掷——误差随感知节拍抖动，
## 没有一发永久的"偏置"，所以再准的难度也有手抖的瞬间。
var _aim_error: float = 0.0
## 对手是否曾被看见。从没见过时连"最后目击位置"都没有，只能去场地中心找。
var _ever_seen: bool = false

# 每拍的输出，由 _act 写入、AiInput 与调试可视化读取。
var _desired_direction: Vector2 = Vector2.ZERO
var _target_point: Vector2 = Vector2.ZERO
var _contact_point: Vector2 = Vector2.ZERO


## 每拍推进一次（调用节奏 = 感知节拍，由 AiInput 控制）。
func update(snap: AiSnapshot, dt: float) -> void:
	if snap.opponent_seen:
		_ever_seen = true

	_elapsed_time += dt
	_state_time += dt
	_roll_aim_error()
	_compute_contact_point(snap)
	_evaluate_transitions(snap)
	_act(snap)


func get_desired_direction() -> Vector2:
	return _desired_direction


func get_state_name() -> String:
	return STATE_NAMES[_state]


## 当前导航目标点（F3 可视化用）。
func get_target_point() -> Vector2:
	return _target_point


## 预测接触点：对手预计所在的位置（F3 可视化用）。
func get_contact_point() -> Vector2:
	return _contact_point


## 取走一次冲刺意愿。一次性回答：置一次 true，被消费即清零（input_source.gd 契约）。
func take_dash_request() -> bool:
	var wants := _dash_pending
	_dash_pending = false
	return wants


## 重掷本拍瞄准误差：±难度误差角内的均匀分布（弧度换算只在这里做一次）。
func _roll_aim_error() -> void:
	var half_span := deg_to_rad(difficulty.aim_error_degrees)
	_aim_error = rng.randf_range(-half_span, half_span)


## 预测接触点：对手位置 + 对手速度 × 提前量，整个瞄准方向再叠加误差角。
## 提前量按"距离 / 自身极速"估到达时间，乘难度里的提前量系数。
## 没看见对手时速度记零，预测点退化为最后目击位置。
func _compute_contact_point(snap: AiSnapshot) -> void:
	var lead_time := 0.0
	if snap.opponent_seen and snap.self_max_speed > 0.0:
		lead_time = snap.opponent_distance() / snap.self_max_speed * difficulty.lead_scale

	var aim_offset := snap.opponent_position + snap.opponent_velocity * lead_time - snap.self_position
	_contact_point = snap.self_position + aim_offset.rotated(_aim_error)


## 切换状态。全文件只有这里改 _state（ROADMAP 3.2：不在分支里零散改标志）。
func _transition_to(next: State) -> void:
	if next == _state:
		return

	var previous := _state
	_state = next
	_state_time = 0.0

	if next == State.STRAFE:
		# 绕圈侧随机起手：两次绕圈之间不总往同一边，人也摸不准。
		_orbit_side = 1.0 if rng.randf() < 0.5 else -1.0

	state_changed.emit(previous, next, _elapsed_time)


## 状态评估，顺序即优先级：威胁反射 > 停留时间守门 > 各状态自己的出路。
func _evaluate_transitions(snap: AiSnapshot) -> void:
	# 反射：对手顶头瞄着我，立刻闪，不等当前状态的停留时间（见文件头约束）。
	if snap.in_opponent_dash_path:
		_transition_to(State.EVADE)
		return

	if _state_time < MIN_DWELL[_state]:
		return

	match _state:
		State.EVADE:
			# 能走到这里说明威胁已消失（还在威胁的情形在上面被拦下了）。
			_transition_to(State.APPROACH)
		State.RECOVER:
			_transition_to(State.APPROACH)
		State.CHARGE:
			if _state_time > CHARGE_GIVE_UP_TIME:
				_transition_to(State.STRAFE)
		State.APPROACH, State.STRAFE:
			_reconsider_hunt(snap)
		State.COLLECT:
			if not snap.has_pickup or snap.opponent_distance() <= PICKUP_ABANDON_DISTANCE:
				_transition_to(State.APPROACH)


## APPROACH / STRAFE 的出路：捡分、冲刺、绕圈，或继续直追。
func _reconsider_hunt(snap: AiSnapshot) -> void:
	# 对手不在场：回 APPROACH 找人。从没见过就去场地中心（见 _state_target_point）；
	# 见过则压向最后目击位置——快照契约保证缺席时 opponent_* 续写记忆值，
	# 不会退回零值（ai_snapshot.gd / ai_perception.gd）。
	if not snap.opponent_is_alive:
		_transition_to(State.APPROACH)
		return

	if _try_collect(snap):
		return

	if snap.opponent_seen and _is_dash_opportunity(snap):
		_transition_to(State.CHARGE)
		return

	# 近距离但角度不佳就绕圈；进攻倾向越高，绕圈的距离上限越小（越不绕）。
	var strafe_range := STRAFE_RANGE * (1.0 - 0.5 * difficulty.aggression)
	if snap.opponent_seen and snap.opponent_distance() <= strafe_range:
		_transition_to(State.STRAFE)
	else:
		_transition_to(State.APPROACH)


## 限时模式才有捡分。进攻倾向换算成捡分意愿：越激进越舍不得离开对手。
## 可拾取物要"明显比对手近"才值得跑一趟。
func _try_collect(snap: AiSnapshot) -> bool:
	if not is_timed_mode or not snap.has_pickup:
		return false

	var collect_willingness := 1.0 - difficulty.aggression
	if snap.pickup_distance <= snap.opponent_distance() * collect_willingness:
		_transition_to(State.COLLECT)
		return true

	return false


## 距离够近且速度方向已对准接触点。冲刺方向取当前速度
## （player._dash_direction），没对准就冲等于把头送偏。
func _is_dash_opportunity(snap: AiSnapshot) -> bool:
	if snap.opponent_distance() > difficulty.dash_trigger_distance:
		return false

	var to_contact := _contact_point - snap.self_position
	if to_contact.length() < 1.0:
		return false

	return absf(snap.self_facing.angle_to(to_contact)) <= CHARGE_HALF_ANGLE


## 把当前状态翻译成"想去哪"。死亡时只想留在原地。
func _act(snap: AiSnapshot) -> void:
	if snap.self_is_dead:
		_desired_direction = Vector2.ZERO
		_target_point = snap.self_position
		return

	_target_point = _state_target_point(snap)

	var to_goal := _clamp_into_arena(_target_point) - snap.self_position
	_desired_direction = to_goal.normalized() if to_goal.length() > ARRIVE_THRESHOLD else Vector2.ZERO

	# 冲刺意愿只在 CHARGE 里产生（ROADMAP 3.3），发完立刻进 RECOVER。
	if _state == State.CHARGE:
		_try_fire_dash(snap)


func _state_target_point(snap: AiSnapshot) -> Vector2:
	match _state:
		State.APPROACH:
			# 从没见过对手就先去场地中心找；见过就压向预测接触点。
			if not _ever_seen:
				return _arena_center()
			return _contact_point
		State.STRAFE:
			return _strafe_point(snap)
		State.CHARGE:
			return _contact_point
		State.RECOVER:
			return _recover_point(snap)
		State.EVADE:
			return _evade_point(snap)
		State.COLLECT:
			return snap.pickup_position

	return _arena_center()


## 绕圈点：以对手为圆心，在垂直于"对手→我"的方向上取绕行位置。
func _strafe_point(snap: AiSnapshot) -> Vector2:
	var away := _away_from_opponent(snap)
	return snap.opponent_position + away.rotated(_orbit_side * PI / 2.0) * STRAFE_ORBIT_RADIUS


## 撤退点：沿"对手→我"方向退，同时往绕圈侧偏一点，退着退着就绕出来了。
func _recover_point(snap: AiSnapshot) -> Vector2:
	var away := _away_from_opponent(snap)
	var retreat := (away + away.orthogonal() * _orbit_side * 0.5).normalized()
	return snap.self_position + retreat * RECOVER_DISTANCE


## 闪避点：垂直于对手冲刺线跳出。优先选还能留在场内的那一侧，
## 两侧都出界就沿原侧走（目标点会被夹回场内，不会真的撞出去）。
func _evade_point(snap: AiSnapshot) -> Vector2:
	var away := _away_from_opponent(snap)
	var perp := away.orthogonal() * _orbit_side
	var leap := snap.self_position + perp * EVADE_LEAP

	if _arena_usable() and not arena.has_point(leap):
		var other := snap.self_position - perp * EVADE_LEAP
		if arena.has_point(other):
			_orbit_side = -_orbit_side
			return other

	return leap


## 冲刺只在 CHARGE 且对准时发（ROADMAP 3.3）。RECOVER 的最短停留
## 就是下一次冲刺的冷却，这里不用额外计数。
func _try_fire_dash(snap: AiSnapshot) -> void:
	if not _is_dash_opportunity(snap):
		return

	_dash_pending = true
	_transition_to(State.RECOVER)


## "对手→我"的单位方向。重合时给个朝上兜底，防止 normalize 出零向量。
func _away_from_opponent(snap: AiSnapshot) -> Vector2:
	var away := snap.self_position - snap.opponent_position
	return away.normalized() if away.length() > 1.0 else Vector2.UP


func _arena_usable() -> bool:
	return arena.size != Vector2.ZERO


func _arena_center() -> Vector2:
	return arena.get_center() if _arena_usable() else Vector2.ZERO


## 目标点夹回场内：被对手速度外推出边界时方向改指界内，这就是 AI 的
## "别贴墙"。arena 在注入前已内收过留白（见 main._arena_rect）。
func _clamp_into_arena(point: Vector2) -> Vector2:
	if not _arena_usable():
		return point

	return point.clamp(arena.position, arena.end)
