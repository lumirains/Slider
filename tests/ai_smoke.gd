## AI 冒烟测试（永久测试资产，无头运行）：
##   Godot --headless --path <工程目录> --script res://tests/ai_smoke.gd
## 构造最小对局环境（AI 输入源驱动一个真 Player，外加一个沿圆圈走的假对手），
## 步进约 600 个物理帧（10 个游戏秒），断言：
## - 物理帧确实推进了、采样足够多（走不到结尾本身就是失败）
## - AI 输出的移动方向全部是有限值（NaN / Inf 直接判负）
## - AI 输出的移动方向随时间变化：量化到 8 个方位，整场至少出现 3 种
##   ——这说明 AI 在跟着对手转向，而不是卡死在一个方向或原地不动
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


## 谁死了就重生谁：先整节点释放再建新的，避免新旧两具"自己"同场
## （感知的 _find_opponent 会把旧尸体当成对手）。
func _respawn_if_dead() -> void:
	if is_instance_valid(_ai_player) and _ai_player.is_dead():
		_ai_player.free()
		_ai_input = _make_ai_input(Rect2(0, 0, 1280, 720))
		_ai_player = _spawn_player(2, Vector2(640, 360), _ai_input)

	if is_instance_valid(_opponent) and _opponent.is_dead():
		_opponent.free()
		_opponent = _spawn_player(1, _orbit_position(), _make_circle_mover())


func _take_sample() -> void:
	if _ai_input == null or not is_instance_valid(_ai_input):
		_failures.append("AI 输入源失效")
		return

	var direction := _ai_input.get_movement_direction()
	if not is_finite(direction.x) or not is_finite(direction.y):
		_failures.append("移动方向出现 NaN/Inf：(%f, %f)" % [direction.x, direction.y])
		return

	_directions.append(direction)


## 统计并给出结论。
func _finish() -> void:
	var nonzero := _directions.filter(func(d: Vector2) -> bool: return d != Vector2.ZERO)
	var sectors := {}
	for direction in nonzero:
		sectors[_sector_of(direction)] = true

	if _directions.size() < MIN_SAMPLES:
		_failures.append("采样不足：得到 %d 份，至少应 %d 份（物理帧是否推进？）"
				% [_directions.size(), MIN_SAMPLES])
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

	print("  ok: 采样 %d 份，非零 %d 份，方向到过 %d 个方位" %
			[_directions.size(), nonzero.size(), sectors.size()])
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
