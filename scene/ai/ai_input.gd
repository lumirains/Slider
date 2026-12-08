## AI 输入源：感知 → 决策 → 行动 的组装层，也是"行动"一段的落地处。
##
## 负责：
## - 持有并接线感知（AiPerception）与决策（AiBrain）
## - 行动：把决策的"想去哪"翻译成 InputSource 契约的回答
##   （get_movement_direction / wants_dash，契约见 input_source.gd）
## - 节流：每 6 个物理帧做一次感知 + 决策，不是每帧（ROADMAP 3.1）
## - 反应延迟：决策吃的不是最新快照，而是"延迟秒数之前"的那一份——
##   难度里的 reaction_delay 就是在这里兑现的
## - 转交决策日志：AiBrain 的 state_changed 信号接到 main 注入的
##   AiDecisionLog 上（时间戳、状态名在这里换算）
##
## 不负责：
## - 位移与冲刺的执行：player.gd 按契约轮询本源并复用现有 dash()，
##   AI 没有专属冲刺，也从不直接调用 dash()
## - 快照怎么采集（ai_perception.gd）、状态怎么切（ai_brain.gd）、
##   日志怎么落盘（ai_decision_log.gd）
##
## 约束：
## - 环境引用（players_container / enemies_container / arena / is_timed_mode /
##   rng / decision_log）由 main._make_input_source 按字段名注入，
##   不从树上查找（TASTE 反模式 2）
## - wants_dash 保持一次性回答契约：决策置一次 true，被轮询消费即清零
## - 自己是谁来自构造时的父子关系（main 把输入源挂在玩家下面），
##   对手每拍从玩家容器现取，复活换节点后自动跟上
class_name AiInput
extends InputSource

## 感知与决策的节拍：每 3 个物理帧一次（60Hz 下约 0.05 秒），兼顾性能与大惯性 Steering 精度。
const PERCEPTION_INTERVAL_FRAMES: int = 3
## 快照缓冲上限。决策每拍只回看"延迟秒数"之前的快照，
## 40 份（2 秒）远超最大反应延迟，足够了。
const SNAPSHOT_BUFFER_LIMIT: int = 40

## 全部玩家所在的容器，由 main 注入。对手 = 里面另一个 Player。
var players_container: Node2D
## 场地增益球容器（PowerupSpawner），可选；由 main 注入，供 AI 主动争夺增益球。
var powerups_container: Node2D = null
## 场地范围（世界坐标，已内收留白），由 main 注入。
var arena: Rect2 = Rect2()
## 本局共用随机源，由 main 注入并播种（同 seed 同结果，ROADMAP 第 4 节）。
## 不经 main 的用法（tests/ai_smoke.gd）不注入：决策用大脑自建的
## 随机种子，行为与以前一致。
var rng: RandomNumberGenerator = null
## 决策日志，由 main 注入（一局一份文件，双方 AI 共用）。null = 不记。
var decision_log: AiDecisionLog = null

## 难度参数组，默认中等（见 AiDifficulty）。要换难度换这个实例。
@export var difficulty: AiDifficulty = AiDifficulty.new()
## 可插拔大脑实现（默认 RuleBrain）。外部可在 add_child 前注入任意 AiBrainBase 子类。
var brain: AiBrainBase = null

var _perception := AiPerception.new()
var _flight_controller := AiFlightController.new()
var _last_action := AiAction.new()
var _last_thrust: Vector2 = Vector2.ZERO
var _dash_pending: bool = false
## 快照缓冲，按 time 从旧到新排列。反应延迟靠回放实现。
var _snapshots: Array[AiSnapshot] = []
## AI 自己的时间轴：只累加物理帧 delta，暂停时不走，
## 所以反应延迟不会被暂停菜单"烧掉"。
var _ai_time: float = 0.0
var _frames_until_refresh: int = 0
var _frames_since_refresh: int = 0
var _last_brain_update_time: float = 0.0
## 两次感知计算点之间的连续插值缓冲（让 F3 观察目标点平滑滑动而非每 3 帧跳变）。
var _prev_target_point: Vector2 = Vector2.ZERO
var _next_target_point: Vector2 = Vector2.ZERO
var _has_interp_target: bool = false
## 挂着本输入源的玩家（构造时的父子关系），日志行的 P 编号取它的 player_id。
var _owner_player: Player


func _ready() -> void:
	# 输入源由 main 挂在玩家下面，父子关系本身就是"我是谁"。
	var owner_player := get_parent() as Player
	assert(owner_player != null, "AiInput 必须挂在 Player 下面（见 main._make_input_source）")
	assert(players_container != null,
			"AiInput 缺 players_container 引用：由 main._make_input_source 按字段名注入")
	_owner_player = owner_player

	_perception.set_up(owner_player, players_container, powerups_container)
	if brain == null:
		brain = RuleBrain.new()
	brain.reset(arena, rng, difficulty)
	brain.state_changed.connect(_on_brain_state_changed)
	# 初始感知相位错开（0 ~ N-1 帧），打破 AI vs AI 同帧起跳导致的对称锁相；
	# 使用 brain.rng（由 match_rng 注入），保持同 seed 完全可复现。
	_frames_until_refresh = brain.rng.randi_range(0, PERCEPTION_INTERVAL_FRAMES - 1)


func _physics_process(delta: float) -> void:
	_ai_time += delta
	_frames_since_refresh = mini(_frames_since_refresh + 1, PERCEPTION_INTERVAL_FRAMES)

	_frames_until_refresh -= 1
	if _frames_until_refresh > 0:
		return
	_frames_until_refresh = PERCEPTION_INTERVAL_FRAMES

	if not _is_environment_ready():
		return

	_snapshots.append(_perception.build_snapshot(_ai_time))
	_trim_snapshots()

	var delayed_snap := _snapshot_after_reaction_delay()
	var action := brain.decide(delayed_snap, _ai_time - _last_brain_update_time)
	_last_action = action if action != null else AiAction.new()
	if _last_action.has_debug_points:
		if not _has_interp_target:
			_prev_target_point = _last_action.target_point
			_next_target_point = _last_action.target_point
			_has_interp_target = true
		else:
			_prev_target_point = debug_target_point()
			_next_target_point = _last_action.target_point
		_frames_since_refresh = 0
	if _last_action.use_steering:
		_last_thrust = _flight_controller.compute_thrust(
				delayed_snap, _last_action.move_direction, arena,
				_last_action.apply_center_pull, _last_action.velocity_cancel_scale)
	else:
		_last_thrust = _last_action.move_direction
	if _last_action.wants_dash:
		_dash_pending = true
	_last_brain_update_time = _ai_time


## InputSource 契约：回答"想去哪"。方向由大脑与共享飞控层在上一个感知拍算好，这里直读。
func get_movement_direction() -> Vector2:
	return _last_thrust


## InputSource 契约：回答"这一帧想不想冲刺"。一次性回答，取走即清零。
func wants_dash() -> bool:
	var wants := _dash_pending
	_dash_pending = false
	return wants


## 决策日志：状态切换原样转交。
func _on_brain_state_changed(from_label: String, to_label: String, at_time: float) -> void:
	if decision_log == null:
		return

	decision_log.append(_owner_player.player_id, from_label, to_label, at_time)


## 环境引用齐了才开始感知。玩家被死亡流程释放时输入源会跟着散，
## 中间那几帧静默待机即可。
func _is_environment_ready() -> bool:
	if players_container == null:
		return false
	return is_instance_valid(players_container)


## 反应延迟的实现：拿"现在减去延迟"那一刻或之前最近的快照给决策吃。
## 快照每 0.1 秒一份，延迟小于节拍时拿到的就是上一份——足够近似。
func _snapshot_after_reaction_delay() -> AiSnapshot:
	var deadline := _ai_time - difficulty.reaction_delay

	for index in range(_snapshots.size() - 1, -1, -1):
		if _snapshots[index].time <= deadline:
			return _snapshots[index]

	# 缓冲里还没有足够旧的快照（刚开局），用最老的一份。
	return _snapshots[0]


func _trim_snapshots() -> void:
	while _snapshots.size() > SNAPSHOT_BUFFER_LIMIT:
		_snapshots.remove_at(0)


# —— 以下只读接口给调试可视化（F3）用，游戏逻辑不要依赖 ——

## 决策当前所处的状态名。
func debug_state_name() -> String:
	return _last_action.state_label


## 当前大脑是否提供导航目标点与预测接触点。
func debug_has_points() -> bool:
	return _last_action.has_debug_points


## 当前导航目标点：在每两个大脑计算拍之间按物理帧连续 lerp，消除 F3 阶梯跳变。
func debug_target_point() -> Vector2:
	if not _has_interp_target:
		return _last_action.target_point
	var t := clampf(float(_frames_since_refresh) / float(PERCEPTION_INTERVAL_FRAMES), 0.0, 1.0)
	return _prev_target_point.lerp(_next_target_point, t)


## 预测接触点（对手预计所在位置）。
func debug_contact_point() -> Vector2:
	return _last_action.contact_point


## 最新一份感知快照（可能比决策正在吃的"延迟快照"新一拍）。
func debug_latest_snapshot() -> AiSnapshot:
	return _snapshots.back() if not _snapshots.is_empty() else null
