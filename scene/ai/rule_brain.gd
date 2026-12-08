## AI 规则状态机大脑：吃上帝视角快照（AiSnapshot），吐单拍行动（AiAction）。
##
## 负责：
## - 继承 AiBrainBase，提供默认零依赖的规则 AI 实现
## - APPROACH / STRAFE / CHARGE / RECOVER / EVADE 五个状态的进入、退出与停留时间守门；
##   所有切换集中在 _transition_to()，没有别处改状态
## - 惯性速度补偿 Steering：主动抵消横向漂移，让头部判定区快速甩向目标
## - 攻防夹角评估：在对手正面危险锥内不硬撞枪口，而是切向对手侧后方绕背反打
## - 冲刺 2.0x 提前量：按冲刺真实极速计算提前接触点，在射程与角度就位时果断冲刺
##
## 不负责：
## - 接触场景树节点、感知节拍、反应延迟回放、冲刺执行（均由 AiPerception / AiInput / Player 承担）
class_name RuleBrain
extends AiBrainBase

enum State {
	## 直追预测接触点。对手不在场时压向最后目击位置（未见过则去场地中心）。
	APPROACH,
	## 处于对手正面危险锥或角度不佳时，切向对手侧后方抢占进攻角度。
	STRAFE,
	## 距离够近且速度方向对准冲刺提前点：发出冲刺意愿并切入 RECOVER。
	CHARGE,
	## 冲刺后的短收尾与冷却：带侧翼偏移脱离并避开墙角。
	RECOVER,
	## 局势不利时主动拉距（冲刺冷却虚弱期，或贴身未达致命速度需拉出空间提速）。
	DISENGAGE,
	## 对手顶头高速冲来或贴脸瞄准：垂直于对手冲刺方向闪避并寻找反打角。
	EVADE,
}

## 各状态最短停留时间，单位秒。RECOVER 的 0.45 秒同时是冲刺冷却初段——
## 冲刺本身耗时 0.20 秒（player.gd 的 DASH_BOOST/RECOVER 时长之和）。
const MIN_DWELL := {
	State.APPROACH: 0.25,
	State.STRAFE: 0.35,
	State.CHARGE: 0.0,
	State.RECOVER: 0.45,
	State.DISENGAGE: 0.35,
	State.EVADE: 0.20,
}

## 冲刺速度倍率（与 player.gd 的 DASH_BOOST_SCALE 保持一致），用于计算冲刺提前量。
const DASH_SPEED_SCALE: float = 2.0
## 近距离绕侧判定半径上限，单位 px。
const STRAFE_RANGE: float = 340.0
## 绕侧切入的目标点距对手的半径，单位 px。
const STRAFE_FLANK_RADIUS: float = 210.0
## 绕侧切入相对对手朝向的偏移角（125° = 切向对手侧后方脆弱区）。
const STRAFE_FLANK_ANGLE: float = deg_to_rad(125.0)
## 对手正面危险半角（38°）：在此范围内且我未占明显角度优势时优先绕侧，不硬撞枪口。
const OPPONENT_FRONT_CONE: float = deg_to_rad(38.0)
## 冲刺的对准半角（18°）：速度方向与冲刺预测点连线的夹角小于它才发冲刺。
const CHARGE_HALF_ANGLE: float = deg_to_rad(18.0)
## RECOVER 脱离的目标距离，单位 px。
const RECOVER_DISTANCE: float = 320.0
## DISENGAGE 主动拉距的目标步进距离，单位 px。
const DISENGAGE_DISTANCE: float = 380.0
## 冷却劣势下触发主动拉距的安全距离线，单位 px。
const COOLDOWN_DISENGAGE_RANGE: float = 460.0
## EVADE 朝垂直方向闪避的目标距离，单位 px。
const EVADE_LEAP: float = 280.0
## 目标点离自身小于它就输出零方向（到位了），避免在目标点两侧来回蹭。
const ARRIVE_THRESHOLD: float = 4.0
## 对手死亡后巡航换点的抵达半径，单位 px。
const PATROL_ARRIVE_RADIUS: float = 64.0
## 巡航随机点相对场地的额外内收留白，避免巡航贴墙。
const PATROL_MARGIN: float = 80.0
## 节奏抖动范围（秒）：叠加在 STRAFE / RECOVER / DISENGAGE 的最短停留时间上，打破镜像锁相。
const DWELL_JITTER_MIN: float = -0.12
const DWELL_JITTER_MAX: float = 0.18
## 出剑距离浮动系数范围：每次冲刺后重掷，避免双方总在完全相同的像素距离同时按冲刺。
const DASH_RANGE_FACTOR_MIN: float = 0.78
const DASH_RANGE_FACTOR_MAX: float = 1.15
## 目标点平滑插值速率（1/s）：避免状态切换或巡航换点时目标点瞬间跳动。
const TARGET_LERP_SPEED: float = 5.5
## 紧急闪避时的目标点平滑插值速率（1/s）：比常规状态更快响应，防止躲冲刺慢半拍。
const TARGET_EVADE_LERP_SPEED: float = 12.0

## 状态名表，给调试可视化（F3）与日志用，键与 State 一一对应。
const STATE_NAMES := {
	State.APPROACH: "APPROACH",
	State.STRAFE: "STRAFE",
	State.CHARGE: "CHARGE",
	State.RECOVER: "RECOVER",
	State.DISENGAGE: "DISENGAGE",
	State.EVADE: "EVADE",
}

var _state: State = State.APPROACH
var _state_time: float = 0.0
## 本次进入当前状态的最短停留时间（含轻量随机抖动）。
var _current_min_dwell: float = 0.0
## 决策时间轴：decide 收到的 dt 累计，等于 AiInput 的 _ai_time。
var _elapsed_time: float = 0.0
## 绕侧方向（±1），STRAFE / RECOVER / EVADE 共用，避免在左右之间反复横跳。
var _orbit_side: float = 1.0
## 本轮出剑距离浮动系数（每次冲刺/重置重掷）。
var _dash_range_factor: float = 1.0
## 本轮正面对冲时是否优先侧滑骗对方先交冲刺（每次交锋重掷）。
var _prefer_bait: bool = false
## 本拍的瞄准误差（弧度），每次 decide 重掷。
var _aim_error: float = 0.0
## 对手是否曾被看见。从没见过时去场地中心。
var _ever_seen: bool = false

var _target_point: Vector2 = Vector2.ZERO
var _has_target_point: bool = false
var _contact_point: Vector2 = Vector2.ZERO
var _dash_contact_point: Vector2 = Vector2.ZERO
## 对手死亡等待复活期间的随机巡航点。
var _patrol_point: Vector2 = Vector2.ZERO
var _has_patrol_point: bool = false


func reset(p_arena: Rect2, p_rng: RandomNumberGenerator = null,
		p_difficulty: AiDifficulty = null) -> void:
	super.reset(p_arena, p_rng, p_difficulty)
	_state = State.APPROACH
	_state_time = 0.0
	_current_min_dwell = MIN_DWELL[State.APPROACH]
	_elapsed_time = 0.0
	# 随机初始化绕侧手性与本轮出剑节奏，避免镜像开局时双方每一步完全对称。
	_orbit_side = 1.0 if rng.randf() < 0.5 else -1.0
	_roll_exchange_rhythm()
	_aim_error = 0.0
	_ever_seen = false
	_target_point = Vector2.ZERO
	_has_target_point = false
	_contact_point = Vector2.ZERO
	_dash_contact_point = Vector2.ZERO
	_patrol_point = Vector2.ZERO
	_has_patrol_point = false


## 重掷本轮交锋的出剑距离浮动与骗冲刺倾向。
func _roll_exchange_rhythm() -> void:
	_dash_range_factor = rng.randf_range(DASH_RANGE_FACTOR_MIN, DASH_RANGE_FACTOR_MAX)
	var bait_chance := clampf(0.55 - 0.35 * difficulty.aggression, 0.15, 0.55)
	_prefer_bait = rng.randf() < bait_chance


## 每拍推进一次（调用节奏 = 感知节拍，由 AiInput 控制）。
func decide(snap: AiSnapshot, dt: float) -> AiAction:
	if snap.opponent_seen:
		_ever_seen = true

	_elapsed_time += dt
	_state_time += dt
	_roll_aim_error()
	_compute_contact_points(snap)
	_evaluate_transitions(snap)
	return _build_action(snap, dt)


## 重掷本拍瞄准误差：±难度误差角内的均匀分布（弧度换算只在这里做一次）。
func _roll_aim_error() -> void:
	var half_span := deg_to_rad(difficulty.aim_error_degrees)
	_aim_error = rng.randf_range(-half_span, half_span)


## 计算普通追击预测点与冲刺 2.0x 预测点。
## 提前量上限钳在 0.6s，防止远距离高速度时预测点被甩出屏幕太远。
func _compute_contact_points(snap: AiSnapshot) -> void:
	var lead_time := 0.0
	var dash_lead_time := 0.0
	if snap.opponent_seen and snap.self_max_speed > 0.0:
		var dist := snap.opponent_distance()
		lead_time = minf(dist / snap.self_max_speed * difficulty.lead_scale, 0.6)
		dash_lead_time = minf(dist / (snap.self_max_speed * DASH_SPEED_SCALE) * difficulty.lead_scale, 0.25)

	var aim_offset := snap.opponent_position + snap.opponent_velocity * lead_time - snap.self_position
	_contact_point = snap.self_position + aim_offset.rotated(_aim_error)

	var dash_offset := snap.opponent_position + snap.opponent_velocity * dash_lead_time - snap.self_position
	_dash_contact_point = snap.self_position + dash_offset.rotated(_aim_error)


## 切换状态。全文件只有这里改 _state。
func _transition_to(next: State) -> void:
	if next == _state:
		return

	var previous := _state
	_state = next
	_state_time = 0.0
	_current_min_dwell = MIN_DWELL[next]
	if next == State.STRAFE or next == State.RECOVER or next == State.DISENGAGE:
		_current_min_dwell = maxf(0.10, _current_min_dwell + rng.randf_range(DWELL_JITTER_MIN, DWELL_JITTER_MAX))

	if next == State.STRAFE:
		_orbit_side = 1.0 if rng.randf() < 0.5 else -1.0
	if previous == State.STRAFE or previous == State.EVADE or next == State.RECOVER:
		_roll_exchange_rhythm()

	state_changed.emit(STATE_NAMES[previous], STATE_NAMES[next], _elapsed_time)


## 状态评估，顺序即优先级：威胁反射 > 停留时间守门 > 各状态自己的出路。
func _evaluate_transitions(snap: AiSnapshot) -> void:
	# 反射：对手顶头高速冲来或贴脸瞄准，立刻闪避，不等当前状态的停留时间。
	if snap.in_opponent_dash_path:
		_transition_to(State.EVADE)
		return

	if _state_time < _current_min_dwell:
		return

	match _state:
		State.EVADE:
			# 威胁已过：若立刻拿到冲刺机会就直接反打，否则回追。
			if snap.opponent_seen and _is_dash_opportunity(snap):
				_transition_to(State.CHARGE)
			else:
				_transition_to(State.APPROACH)
		State.RECOVER:
			if _should_disengage(snap):
				_transition_to(State.DISENGAGE)
			else:
				_transition_to(State.APPROACH)
		State.DISENGAGE:
			if not _should_disengage(snap):
				_reconsider_hunt(snap)
		State.CHARGE:
			_transition_to(State.APPROACH)
		State.APPROACH, State.STRAFE:
			_reconsider_hunt(snap)


## APPROACH / STRAFE 的出路：先评估是否局势不利需要拉距，再抓冲刺窗口或按攻防夹角直追/绕侧。
func _reconsider_hunt(snap: AiSnapshot) -> void:
	if not snap.opponent_is_alive:
		_transition_to(State.APPROACH)
		return

	if snap.opponent_seen and _should_disengage(snap):
		_transition_to(State.DISENGAGE)
		return

	# 双方冲刺均就绪且正面即将互拼时：若本轮倾向骗招，先侧滑一拍诱骗对方交冲刺再反打。
	if snap.opponent_seen and _state != State.STRAFE and _should_bait_dash(snap):
		_transition_to(State.STRAFE)
		return

	if snap.opponent_seen and _is_dash_opportunity(snap):
		_transition_to(State.CHARGE)
		return

	# 对手处于冲刺冷却虚弱期（无击杀能力且转向极慢）而我方冲刺就绪 -> 果断压迫追杀。
	var opponent_vulnerable := snap.opponent_dash_cooldown > 0.2 \
			and snap.self_dash_cooldown <= 0.0
	if opponent_vulnerable:
		_transition_to(State.APPROACH)
		return

	# 近距离且处于对手正面危险锥内，同时自己没有明显瞄准优势 -> 绕向对手侧后方，不硬撞枪口。
	var strafe_range := STRAFE_RANGE * (1.0 - 0.35 * difficulty.aggression)
	if snap.opponent_seen and snap.opponent_distance() <= strafe_range and _should_flank(snap):
		_transition_to(State.STRAFE)
	else:
		_transition_to(State.APPROACH)


## 局势劣势评估：
## 1. 我在冲刺冷却而对手有击杀威胁，距离偏近时主动拉距拖过冷却期；
## 2. 我方刚急停/被弹开未达致命速度且冲刺也在冷却，而对手正处于致命态且贴身，拉出空间提速。
func _should_disengage(snap: AiSnapshot) -> bool:
	if not snap.opponent_is_alive or not snap.opponent_seen:
		return false

	var dist := snap.opponent_distance()
	var opponent_has_kill_threat := snap.opponent_is_lethal or snap.opponent_dash_cooldown <= 0.0
	if snap.self_dash_cooldown > 0.15 and opponent_has_kill_threat \
			and dist < COOLDOWN_DISENGAGE_RANGE:
		return true
	if not snap.self_is_lethal and snap.self_dash_cooldown > 0.0 \
			and snap.opponent_is_lethal and dist < 260.0:
		return true

	return false


## 攻防夹角判断：我是否在对手正面危险锥内，且对方比我瞄得更准（或角度相当）。
func _should_flank(snap: AiSnapshot) -> bool:
	var to_self := snap.self_position - snap.opponent_position
	var to_opp := -to_self
	if to_self.length() < 1.0:
		return false

	var opp_aim_angle := absf(snap.opponent_facing.angle_to(to_self))
	var my_aim_angle := absf(snap.self_facing.angle_to(to_opp))

	# 对手正面指着我，且我没有比他明显先对准（至少领先 12° 才敢对冲）
	return opp_aim_angle <= OPPONENT_FRONT_CONE and my_aim_angle + deg_to_rad(12.0) >= opp_aim_angle


## 正面均势骗冲刺：双方冲刺均就绪、距离接近互拼区且对方正对着我时，
## 按本轮 _prefer_bait 倾向先侧滑一拍诱骗对方先交冲刺。
func _should_bait_dash(snap: AiSnapshot) -> bool:
	if not _prefer_bait:
		return false
	if snap.self_dash_cooldown > 0.0 or snap.opponent_dash_cooldown > 0.0:
		return false

	var bait_range := difficulty.dash_trigger_distance * 1.25
	if snap.opponent_distance() > bait_range:
		return false

	var to_self := snap.self_position - snap.opponent_position
	if to_self.length() < 1.0:
		return false
	return absf(snap.opponent_facing.angle_to(to_self)) <= OPPONENT_FRONT_CONE


## 冲刺就绪、距离够近（含本轮浮动系数）且速度方向已对准 2.0x 冲刺预测点。
func _is_dash_opportunity(snap: AiSnapshot) -> bool:
	if snap.self_dash_cooldown > 0.0:
		return false

	var to_dash := _dash_contact_point - snap.self_position
	var dist := to_dash.length()
	var trigger_dist := difficulty.dash_trigger_distance * _dash_range_factor
	if dist < 1.0 or dist > trigger_dist:
		return false

	return absf(snap.self_facing.angle_to(to_dash)) <= CHARGE_HALF_ANGLE


## 把当前状态翻译成 AiAction（输出期望朝向，交由共享飞控层 AiFlightController 抵消惯性）。
func _build_action(snap: AiSnapshot, dt: float) -> AiAction:
	var action := AiAction.new()
	action.has_debug_points = true
	action.contact_point = _contact_point
	action.use_steering = true
	action.apply_center_pull = (_state != State.CHARGE)

	if snap.self_is_dead:
		_target_point = snap.self_position
		_has_target_point = false
		action.move_direction = Vector2.ZERO
		action.target_point = _target_point
		action.state_label = STATE_NAMES[_state]
		return action

	var raw_target := _clamp_into_arena(_state_target_point(snap))
	if not _has_target_point or _state == State.CHARGE or dt <= 0.0:
		_target_point = raw_target
		_has_target_point = true
	else:
		var lerp_speed := TARGET_EVADE_LERP_SPEED if _state == State.EVADE else TARGET_LERP_SPEED
		var alpha := 1.0 - exp(-lerp_speed * dt)
		_target_point = _target_point.lerp(raw_target, alpha)

	var to_goal := _target_point - snap.self_position
	action.move_direction = to_goal.normalized() if to_goal.length() > ARRIVE_THRESHOLD else Vector2.ZERO
	action.target_point = _target_point

	# 冲刺意愿只在 CHARGE 里产生，发完立刻进 RECOVER。
	if _state == State.CHARGE:
		action.wants_dash = true
		_transition_to(State.RECOVER)

	action.state_label = STATE_NAMES[_state]
	return action


func _state_target_point(snap: AiSnapshot) -> Vector2:
	if snap.opponent_is_alive:
		_has_patrol_point = false

	match _state:
		State.APPROACH:
			if _should_contest_powerup(snap):
				return snap.powerup_position
			if not snap.opponent_is_alive:
				return _patrol_target_point(snap)
			if not _ever_seen:
				return _arena_center()
			return _contact_point
		State.STRAFE:
			return _strafe_point(snap)
		State.CHARGE:
			return _dash_contact_point
		State.RECOVER:
			return _recover_point(snap)
		State.DISENGAGE:
			return _disengage_point(snap)
		State.EVADE:
			return _evade_point(snap)

	return _arena_center()


## 判断当前是否值得转向去抢夺场上的增益球：
## - 对手已死时顺手全收；
## - 增益球在 420px 内且比对手更近，或自己正处于冲刺冷却期且在 540px 内，果断去抢。
func _should_contest_powerup(snap: AiSnapshot) -> bool:
	if not snap.has_powerup:
		return false
	if not snap.opponent_is_alive:
		return true
	if snap.self_dash_cooldown > 0.0 and snap.powerup_distance <= 540.0:
		return true
	return snap.powerup_distance <= 420.0 and snap.powerup_distance < snap.opponent_distance() * 1.15


## 对手死亡/等待复活期间：在场内随机选取巡航点，抵达后再换新点，不再停在尸体附近徘徊。
func _patrol_target_point(snap: AiSnapshot) -> Vector2:
	if not _arena_usable():
		return _arena_center()

	if not _has_patrol_point or snap.self_position.distance_to(_patrol_point) <= PATROL_ARRIVE_RADIUS:
		var safe := arena.grow(-PATROL_MARGIN)
		if safe.size.x <= 0.0 or safe.size.y <= 0.0:
			safe = arena
		_patrol_point = Vector2(
				rng.randf_range(safe.position.x, safe.end.x),
				rng.randf_range(safe.position.y, safe.end.y))
		_has_patrol_point = true

	return _patrol_point


## 绕侧切角点：切向对手朝向的侧后方（±125°），优先选择留在场内且更靠场地中心的一侧。
func _strafe_point(snap: AiSnapshot) -> Vector2:
	var base_dir := snap.opponent_facing
	if base_dir.length() < 0.1:
		base_dir = _away_from_opponent(snap)

	var preferred := snap.opponent_position + base_dir.rotated(_orbit_side * STRAFE_FLANK_ANGLE) * STRAFE_FLANK_RADIUS
	var alternate := snap.opponent_position + base_dir.rotated(-_orbit_side * STRAFE_FLANK_ANGLE) * STRAFE_FLANK_RADIUS

	if _pick_safer_side(preferred, alternate) == alternate:
		_orbit_side = -_orbit_side
		return alternate
	return preferred


## 撤退点：沿"对手→我"方向略带侧翼偏移脱离，优先往场内安全侧退。
func _recover_point(snap: AiSnapshot) -> Vector2:
	var away := _away_from_opponent(snap)
	var preferred := snap.self_position + (away + away.orthogonal() * _orbit_side * 0.6).normalized() * RECOVER_DISTANCE
	var alternate := snap.self_position + (away - away.orthogonal() * _orbit_side * 0.6).normalized() * RECOVER_DISTANCE

	if _pick_safer_side(preferred, alternate) == alternate:
		_orbit_side = -_orbit_side
		return alternate
	return preferred


## 主动拉距点：沿远离对手方向并叠加向场地中心的偏置，避免把自己逼进墙角，
## 同时保留宽阔直线用于提速恢复动能或拖过冲刺冷却。
func _disengage_point(snap: AiSnapshot) -> Vector2:
	var away := _away_from_opponent(snap)
	var to_center := Vector2.ZERO
	if _arena_usable():
		var center_vec := _arena_center() - snap.self_position
		if center_vec.length() > 1.0:
			to_center = center_vec.normalized()

	var base_dir := (away + to_center * 0.45).normalized()
	if base_dir.length() < 0.1:
		base_dir = away

	var preferred := snap.self_position + (base_dir + base_dir.orthogonal() * _orbit_side * 0.35).normalized() * DISENGAGE_DISTANCE
	var alternate := snap.self_position + (base_dir - base_dir.orthogonal() * _orbit_side * 0.35).normalized() * DISENGAGE_DISTANCE

	if _pick_safer_side(preferred, alternate) == alternate:
		_orbit_side = -_orbit_side
		return alternate
	return preferred


## 闪避点：垂直于对手当前冲刺/朝向方向跳出，优先选场内且离中心更近的一侧防自投墙角。
func _evade_point(snap: AiSnapshot) -> Vector2:
	var threat_dir := snap.opponent_velocity.normalized() if snap.opponent_velocity.length() > 10.0 else snap.opponent_facing
	if threat_dir.length() < 0.1:
		threat_dir = -_away_from_opponent(snap)

	var perp := threat_dir.orthogonal() * _orbit_side
	var preferred := snap.self_position + perp * EVADE_LEAP
	var alternate := snap.self_position - perp * EVADE_LEAP

	if _pick_safer_side(preferred, alternate) == alternate:
		_orbit_side = -_orbit_side
		return alternate
	return preferred


## 在左右两个候选点之间挑更安全的一侧：先保在场内，都在场内时优先原侧（防抖），
## 都不在场内时选离场地中心更近的一侧。
func _pick_safer_side(preferred: Vector2, alternate: Vector2) -> Vector2:
	if not _arena_usable():
		return preferred

	var pref_in := arena.has_point(preferred)
	var alt_in := arena.has_point(alternate)
	if pref_in and not alt_in:
		return preferred
	if alt_in and not pref_in:
		return alternate
	if not pref_in and not alt_in:
		var center := _arena_center()
		return alternate if alternate.distance_squared_to(center) < preferred.distance_squared_to(center) else preferred
	return preferred


## "对手→我"的单位方向。重合时给个朝上兜底，防止 normalize 出零向量。
func _away_from_opponent(snap: AiSnapshot) -> Vector2:
	var away := snap.self_position - snap.opponent_position
	return away.normalized() if away.length() > 1.0 else Vector2.UP


func _arena_usable() -> bool:
	return arena.size != Vector2.ZERO


func _arena_center() -> Vector2:
	return arena.get_center() if _arena_usable() else Vector2.ZERO


## 目标点夹回场内：被对手速度外推出边界时方向改指界内。
func _clamp_into_arena(point: Vector2) -> Vector2:
	if not _arena_usable():
		return point

	return point.clamp(arena.position, arena.end)
