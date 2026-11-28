## AI 冒烟测试（永久测试资产，无头运行）：
##   Godot --headless --path <工程目录> --script res://tests/ai_smoke.gd
## 构造最小对局环境（AI 输入源驱动一个真 Player，外加一个沿圆圈走的假对手），
## 步进约 600 个物理帧（10 个游戏秒），断言：
## - 物理帧确实推进了、采样足够多（走不到结尾本身就是失败）
## - AI 输出的移动方向全部是有限值（NaN / Inf 直接判负）
## - AI 输出的移动方向随时间变化：量化到 8 个方位，整场至少出现 3 种
##   ——这说明 AI 在跟着对手转向，而不是卡死在一个方向或原地不动
## - 快照契约回归：对手节点缺席（死亡到复活的窗口）时，快照的对手位置
##   必须续写"最后目击值"，不能退回默认零值 (0,0)——那曾是"击杀后
##   直冲场地左上角"的根源。对手死亡由自然击杀或保底强制死亡产生，
##   复活前刻意留出约 0.6 秒的缺席窗口，保证这条断言真的被踩到
## 全部通过打印 AI-SMOKE PASS 并 quit(0)；任一失败打印 AI-SMOKE FAIL 并 quit(1)。
##
## "无报错"怎么判定：GDScript 的脚本错误打到 stderr，--script 模式拿不到
## 拦截钩子，本测试无法程序化断言它；判定以 AI-SMOKE 行和退出码为准，
## 运行方再看输出里有没有 SCRIPT ERROR 兜底。
##
## 两边的死亡都接真流程（player.die），谁死了就按出生规则重新生成，
## 保证整场都有活的世界可感知。假对手的绕圈输入源是测试的脚手架，
## 不是被测对象；被测的是 AiInput 的感知-决策-行动链路。
##
## --script 模式的坑与 music_check.gd 相同：进树的事放到首个 _process 帧做。
## 物理帧推进用 Engine.get_physics_frames() 计数，不假设一次迭代跑几帧物理。
extends SceneTree

## 总步进物理帧数。
const TOTAL_PHYSICS_FRAMES := 600
## 每隔多少物理帧采样一次 AI 的移动方向。
const SAMPLE_EVERY := 12
## 采样数下限：允许个别迭代丢帧，但不能明显少于预算。
const MIN_SAMPLES := 45
## 非零方向占比下限：AI 大部分时间应该在"想去哪"。
const MIN_NONZERO_RATIO := 0.6
## 方向变化判定的方位数下限：8 个方位里至少到过 3 个。
const MIN_DISTINCT_SECTORS := 3
## 保底强制对手死亡的物理帧号。自然击杀可能整场不来，缺席窗口的契约回归需要死亡。
const FORCED_DEATH_FRAME := 300
## 对手死后到重生之间刻意留出的采样拍数（每拍 12 物理帧，共约 0.6 秒缺席窗口）。
const OPPONENT_ABSENCE_SAMPLES := 3
## 缺席窗口内，快照对手位置与"最近一次快照目击位置"的最大允许偏差，单位 px。
## 两边都是感知亲眼见过的位置，间隔至多一个采样拍（12 帧 × 800 速 ≈ 160px 漂移）；
## 而零值 (0,0) 离对手活动区（绕 (640,360) 半径 220 的圆）最近也有约 514px。
const ABSENCE_POSITION_TOLERANCE := 300.0

var _world: Node2D
var _players_container: Node2D
var _enemies_container: Node2D
var _ai_player: Player
var _ai_input: AiInput
var _opponent: Player
## 假对手绕圈的共享相位：换新对手时从原角度继续转，运动不重置。
var _orbit := OrbitState.new()

var _sampled_frames := 0
var _next_sample_at := 0
var _directions: Array[Vector2] = []
var _failures: Array[String] = []

# 缺席窗口的契约回归用：最近一次快照报告"看见对手"时的对手位置。
# 基准必须取快照自己的目击记录，而不是对手节点的实际位置——对手死前
# 可能早已绕出视野（视野机制正常工作），死亡位置与最后目击位置可以离得很远。
# 只有"AI 目击过对手"之后发生的缺席才纳入断言：没目击过就没有最后目击值，
# 快照为零、brain 走场地中心分支，那是符合契约的另一条路。
var _opponent_respawn_countdown := 0
var _last_seen_position_in_snapshot := Vector2.ZERO
var _has_snapshot_sighting := false
var _sighting_source: AiInput
var _absence_checks := 0
var _forced_death_done := false


func _process(_delta: float) -> bool:
	# 首帧：建世界。此刻 autoload 已注册、root 已进树（见文件头）。
	if _world == null:
		_build_world()
		return false

	var physics_frame := int(Engine.get_physics_frames())

	# 物理帧没有推进说明环境不对（比如引擎没跑物理），直接判负。
	if physics_frame <= 0:
		return false

	# 每隔 SAMPLE_EVERY 帧采样一次 AI 的移动方向；顺路把死了的角色重生。
	if physics_frame - _sampled_frames >= SAMPLE_EVERY:
		_sampled_frames = physics_frame
		_maybe_force_opponent_death()
		_respawn_if_dead()
		_take_sample()

	if physics_frame >= TOTAL_PHYSICS_FRAMES:
		_finish()
		return true

	return false


## 最小对局环境：AI 玩家 + 假对手 + 空的敌人容器，范围 1280x720。
## AI 玩家出生在对手绕圈圆心，对手绕着它转，AI 必须持续追着转向。
func _build_world() -> void:
	var arena := Rect2(0, 0, 1280, 720)
	var arena_center := arena.get_center()

	_world = Node2D.new()
	_world.name = "SmokeWorld"
	root.add_child(_world)

	_players_container = Node2D.new()
	_players_container.name = "Players"
	_world.add_child(_players_container)

	_enemies_container = Node2D.new()
	_enemies_container.name = "Enemies"
	_world.add_child(_enemies_container)

	_ai_input = _make_ai_input(arena)
	_ai_player = _spawn_player(2, arena_center, _ai_input)

	_opponent = _spawn_player(1, _orbit_position(), _make_circle_mover())


## 给 AI 玩家造输入源并注入环境引用（与 main._make_input_source 同一份清单）。
func _make_ai_input(arena: Rect2) -> AiInput:
	var ai_input := AiInput.new()
	ai_input.players_container = _players_container
	ai_input.enemies_container = _enemies_container
	ai_input.arena = arena
	ai_input.is_timed_mode = false
	return ai_input


func _make_circle_mover() -> CircleMover:
	var mover := CircleMover.new()
	mover.orbit = _orbit
	return mover


## 造一个真 Player 并挂上输入源。puppet 由调用方在返回后补指（见下）。
func _spawn_player(player_id: int, at: Vector2, input_source: InputSource) -> Player:
	var player: Player = load("res://Scene/Player/player.tscn").instantiate()
	player.player_id = player_id
	player.global_position = at

	player.input_source = input_source
	player.add_child(input_source)
	_players_container.add_child(player)

	# 绕圈输入源要知道自己驱动谁；此时它已是 player 的孩子。
	if input_source is CircleMover:
		input_source.puppet = player

	return player


func _orbit_position() -> Vector2:
	return Vector2(640, 360) + Vector2(cos(_orbit.phase), sin(_orbit.phase)) * 220.0


## 保底制造一次对手死亡：die() 幂等，已死则无事发生。
## 等到 AI 真正目击过对手再动手，缺席窗口的契约回归才有"最后目击"可查。
func _maybe_force_opponent_death() -> void:
	if _forced_death_done or _sampled_frames < FORCED_DEATH_FRAME or not _has_snapshot_sighting:
		return

	_forced_death_done = true
	if is_instance_valid(_opponent) and not _opponent.is_dead():
		_opponent.die()


## 谁死了就重生谁：先整节点释放再建新的，避免新旧两具"自己"同场
## （感知的 _find_opponent 会把旧尸体当成对手）。对手重生前刻意留出
## 缺席窗口，让感知真的经历"查无此人"（快照契约回归依赖这个窗口）。
func _respawn_if_dead() -> void:
	if is_instance_valid(_ai_player) and _ai_player.is_dead():
		_ai_player.free()
		# die() 的收尾协程（慢放→恢复）随节点一起被释放，不会再把
		# time_scale 拨回 1.0；不复位的话剩下的帧全在 5 倍慢放里爬。
		Engine.time_scale = 1.0
		_ai_input = _make_ai_input(Rect2(0, 0, 1280, 720))
		_ai_player = _spawn_player(2, Vector2(640, 360), _ai_input)
		# 新输入源的记忆是空的：目击记录随旧源一并作废。
		_has_snapshot_sighting = false

	if _opponent_respawn_countdown > 0:
		_opponent_respawn_countdown -= 1
		if _opponent_respawn_countdown == 0:
			_opponent = _spawn_player(1, _orbit_position(), _make_circle_mover())
		return

	if is_instance_valid(_opponent) and _opponent.is_dead():
		_opponent.free()
		Engine.time_scale = 1.0
		_opponent = null
		_opponent_respawn_countdown = OPPONENT_ABSENCE_SAMPLES


func _take_sample() -> void:
	if _ai_input == null or not is_instance_valid(_ai_input):
		_failures.append("AI 输入源失效")
		return

	# 目击记录跟着快照走：快照说看见，就记下它看见的位置。
	# 缺席契约只在同一份 AiInput 的任期内断言——AI 自己重生会换新输入源，
	# 新感知没有旧记忆，跨实例比较会冤枉它。
	var snapshot := _ai_input.debug_latest_snapshot()
	if snapshot != null and snapshot.opponent_seen:
		_last_seen_position_in_snapshot = snapshot.opponent_position
		_has_snapshot_sighting = true
		_sighting_source = _ai_input

	_check_absence_contract()

	var direction := _ai_input.get_movement_direction()
	if not is_finite(direction.x) or not is_finite(direction.y):
		_failures.append("移动方向出现 NaN/Inf：(%f, %f)" % [direction.x, direction.y])
		return

	_directions.append(direction)


## 契约回归：对手节点缺席时，快照的对手位置必须续写"最后目击值"。
## 退回默认零值 (0,0) 会让决策把目标点算到场地左上角（历史 bug，见文件头）。
## 两个前置：缺席窗口必须发生在"AI 目击过对手之后"（没目击过就没有
## 最后目击值，快照为零、brain 走场地中心是另一条合规路径），且
## 目击记录与当前输入源同源（AI 重生换源后旧记忆作废）。
func _check_absence_contract() -> void:
	if is_instance_valid(_opponent) or not _has_snapshot_sighting \
			or _ai_input != _sighting_source:
		return

	var snap := _ai_input.debug_latest_snapshot()
	if snap == null or snap.opponent_seen:
		return

	_absence_checks += 1
	var drift := snap.opponent_position.distance_to(_last_seen_position_in_snapshot)
	if drift > ABSENCE_POSITION_TOLERANCE:
		_failures.append("缺席窗口快照的对手位置偏离最近目击 %.0f px：快照退回了零值默认而非续写记忆" % drift)


## 统计并给出结论。
func _finish() -> void:
	var nonzero := _directions.filter(func(d: Vector2) -> bool: return d != Vector2.ZERO)
	var sectors := {}
	for direction in nonzero:
		sectors[_sector_of(direction)] = true

	if _directions.size() < MIN_SAMPLES:
		_failures.append("采样不足：得到 %d 份，至少应 %d 份（物理帧是否推进？）"
				% [_directions.size(), MIN_SAMPLES])
	if _absence_checks < 1:
		_failures.append("缺席窗口没被踩到：快照契约回归没跑（强制死亡逻辑是否失效？）")
	if nonzero.size() < _directions.size() * MIN_NONZERO_RATIO:
		_failures.append("AI 几乎不动：非零方向 %d / %d" % [nonzero.size(), _directions.size()])
	if sectors.size() < MIN_DISTINCT_SECTORS:
		_failures.append("移动方向没有随时间变化：只出现 %d 个方位（至少 %d 个）"
				% [sectors.size(), MIN_DISTINCT_SECTORS])

	_world.free()

	if not _failures.is_empty():
		for failure in _failures:
			print("  not ok: ", failure)
		print("AI-SMOKE FAIL")
		quit(1)
		return

	print("  ok: 采样 %d 份，非零 %d 份，方向到过 %d 个方位，缺席契约检查 %d 次" %
			[_directions.size(), nonzero.size(), sectors.size(), _absence_checks])
	print("AI-SMOKE PASS")
	quit(0)


## 方向量化到 8 个方位（0..7）。零方向没有方位，调用前已过滤。
func _sector_of(direction: Vector2) -> int:
	return wrapi(int(roundf(direction.angle() / (PI / 4.0))), 0, 8)


## 假对手绕圈的共享相位（弧度）。独立于任何一具对手节点存在。
class OrbitState:
	var phase := 0.0


## 假对手的输入源：朝绕圈轨迹的下一个点走。每被轮询一次（= 每个物理帧）
## 相位前进一步，正好按游戏时间推进。
class CircleMover:
	extends InputSource

	var puppet: CharacterBody2D
	var orbit: OrbitState

	func get_movement_direction() -> Vector2:
		if puppet == null or not is_instance_valid(puppet):
			return Vector2.ZERO

		# 每 240 帧绕一整圈（60Hz 下约 4 秒一圈）。
		orbit.phase += TAU / 240.0
		var next := Vector2(640, 360) + Vector2(cos(orbit.phase), sin(orbit.phase)) * 220.0
		return (next - puppet.global_position).normalized()
