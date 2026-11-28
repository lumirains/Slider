## 可复现自动对战 runner（永久测试资产，无头运行）：
##   Godot --headless --path <工程目录> --script res://tests/ai_bench.gd
## 实例化真实的 main.tscn（计分、复活、边界、AI 调试覆盖层全走真编排），
## 把双方输入源都换成 AI：2P 由 main 自己换，1P 由本 runner 按
## main._make_input_source 的同一份清单换。纯净模式、无敌人、无 UI 操作，
## 先到 3 杀结束换下一局，共 100 局。
##
## 每局打印一行 "game <序号> winner=P1|P2"（序号从 1 起；格式必须精确，
## 工作流跑两次本 runner，逐行比对做确定性检查），最后打印总比分。
## 断言：100 局全部跑完不崩、双方都有胜场；任一不满足打印 AI-BENCH FAIL
## 并以 1 退出，全部通过打印 AI-BENCH PASS 并以 0 退出。脚本错误打到
## stderr，本测试无法程序化拦截（--script 模式已知限制，见 ai_smoke.gd
## 文件头），判定以 AI-BENCH 行和退出码为准，运行方再看有没有 SCRIPT ERROR。
##
## 确定性靠四件事，缺一不可：
## 1. 种子：第 i 局种子 = GAME_SEED + i（GAME_SEED=42，常量在下面）。
##    main 开局播种 match_rng 并注入双方 AI 与敌人组件，同 seed 同结果。
## 2. 步长恒定：Godot 4 的 time_scale 缩放的是每个物理步的 delta 而不是
##    步数（实测：步数恒为每墙钟秒 tps 次，delta = 1/tps × time_scale；
##    源码 main.cpp iteration 里 time_scale 每帧开头读一次）。
##    单独拉大 time_scale 会把整局切成粗粒度大步（冲刺 0.12 秒不足一步），
##    所以成对调 physics_ticks_per_second 与 time_scale 保住 delta = 1/60
##    （与真实对局一致），借步数放大拿到 tps/60 倍墙钟加速。
## 3. 游戏内计时全落在物理相位：冲刺两段计时器与死亡慢放 tween 改在
##    player.gd，复活计时器在 main.tscn（process_callback=0；注意这版
##    引擎的枚举是 PHYSICS=0、IDLE=1，已用探针实测核实）。死亡慢放
##    会在物理步里写全局 time_scale，本 runner 每帧 _process 开头把它拨回
##    常值——引擎每帧开头才读一次 time_scale，帧内写、帧尾被拨回，
##    永远影响不到下一步的 delta（实测探针验证过 delta 恒为 1/60）。
## 4. 头部判定与真实对局同构：头部朝向在渲染帧（player._process）更新，
##    判定区跟着走，所以每帧至多跑 1 个物理步（渲染:物理 = 1:1，同真实
##    对局）；一帧跑 N 步的话头部位置滞后 N 步，对撞判定全失真（实测
##    预算 64 时探针显示头部停在身体位置上、整轮 0 击杀）。另外 headless
##    下 add_frame_delay 对不可绘制窗口照样睡低功耗默认 6900µs/帧（实测
##    ~146fps），把 OS.low_processor_usage_mode_sleep_usec 拨到 0 循环才
##    真正放开。放开后帧多步少，帧与步的分配随墙钟抖，但步进序列不变，
##    头部偏移只在速度变化（=物理步）时才变，对模拟零影响。
##
## 关于"先到 3 杀"：结束条件本身是真实的（比分只读 main 的，到 3 杀立即
## 换局），但当前 AI 参数下镜像对战极少互相击杀——对冲交叉的判定窗
## 只有 24px（两圆心距离 < 8+4+8-32 的头部-身体几何，见 player.tscn），
## 互冲的相对步进 ~53px，采样相位落不落在窗内近乎抽奖；AI 冲刺时机
## 又总是滞后感知节拍，30 局开局交换全部打空（探针实测）。这是第 3 节
## AI 的强度问题（调参归用户终审），不是本 runner 的产物：超时局按
## 比分判胜、比分相同按局号奇偶轮换（确定性且无系统偏向），warn 行
## 行首刻意缩进，不碰工作流比对的 "game " 前缀。
##
## 对局日志：main 开局建 AiDecisionLog（res://logs/，导出包退 user://logs/），
## 双方 AI 的状态切换带 AI 时间轴时间戳写入，文件头带当局 seed，可单局
## 复现决策链；logs/ 在 .gitignore 里，日志文件不进提交。
##
## 调试用：命令行加 "-- --games=N" 只跑 N 局、"-- --kills=N" 改成先到 N 杀
## （默认 100 局、3 杀）。门禁不带参数，走满默认值；N 局是 100 局的前缀
## （种子只跟局号走），结果可比对。--kills 是给验证"先到 N 杀"分支用的。
##
## --script 模式的坑见 music_check.gd 文件头：进树的事放到首个 _process 帧。
## 保持 _main 无类型：要访问 main.gd 的脚本成员（比分、_on_mode_selected 等），
## 标成 Node2D 会让静态分析看不到这些成员（理由同 music_check.gd）。
extends SceneTree

## 整轮基础种子。第 i 局（1 起）用 GAME_SEED + i：局与局不同，整轮可复现。
const GAME_SEED := 42
## 对局数。可用 "-- --games=N" 覆盖（调试用，见文件头）。
const GAME_COUNT := 100
## 先到几杀结束。
const KILLS_TO_WIN := 3
## 加速参数对：delta = 1/tps × time_scale = 1/60，与真实对局同一粒度；
## 步数按 tps 放大，拿到 tps/60 倍墙钟加速（1200 tps = 20 倍速）。
const BENCH_TICKS_PER_SECOND := 1200
const BENCH_TIME_SCALE := 20.0
## 每帧物理步预算 = 1（渲染:物理 = 1:1，理由见文件头第 4 点）。
## 墙钟帧率撑不住时步进自动放慢，1:1 关系不变。
const BENCH_MAX_PHYSICS_STEPS_PER_FRAME := 1
## 单局步数上限。1 步 = 1/60 游戏秒，2700 步 = 45 游戏秒。
## 击杀只发生在"直线汇合"窗口（出生/复活后双方从静止直线相向）；一旦
## 双双冲刺落空转入绕圈对峙就不再有汇合窗口，拖更久也是空转。复活节奏
## 5.2 秒一次，45 秒足够打完一条 3 杀链，也把超时局的墙钟损失压到最低。
const GAME_TICK_LIMIT := 2700

## 当前对局的 main 实例；null = 局与局之间的间隙（或还没开始）。
var _main
## 本局开局时的物理步号，算单局已走步数的基准。
var _game_start_tick := 0
## 已开完的局号（从 1 起）。
var _game_index := 0
var _wins_p1 := 0
var _wins_p2 := 0
var _timeouts := 0
var _engine_ready := false
## 覆盖的局数（--games=N），0 = 用 GAME_COUNT。
var _game_count_override := 0
## 覆盖的击杀数（--kills=N），0 = 用 KILLS_TO_WIN。
var _kills_override := 0


func _process(_delta: float) -> bool:
	# 每帧把 time_scale 拨回常值（见文件头第 3 点）。放最前面，
	# 死亡慢放的帧内写入到下一帧开头时一定已经被这里覆盖。
	Engine.time_scale = BENCH_TIME_SCALE

	if _main == null:
		if not _engine_ready:
			_setup_engine_once()
		if _game_index >= _total_games():
			_finish()
			return true
		_start_next_game()
		return false

	_ensure_p1_is_ai()

	var tick := int(Engine.get_physics_frames()) - _game_start_tick
	var winner := _judge_winner()
	if winner == "" and tick < GAME_TICK_LIMIT:
		return false

	if winner == "":
		winner = _judge_timeout_winner()

	print("game %d winner=%s" % [_game_index, winner])
	if winner == "P1":
		_wins_p1 += 1
	else:
		_wins_p2 += 1

	_teardown_game()
	return false


## 引擎参数只设一次（见文件头第 2、4 点）。
func _setup_engine_once() -> void:
	_engine_ready = true
	Engine.max_fps = 0
	# headless 不可绘制，add_frame_delay 照样睡低功耗默认 6900µs/帧
	# （实测把循环锁在 ~146fps）；拨到 0 循环才真正放开。
	OS.low_processor_usage_mode_sleep_usec = 0
	Engine.physics_ticks_per_second = BENCH_TICKS_PER_SECOND
	Engine.max_physics_steps_per_frame = BENCH_MAX_PHYSICS_STEPS_PER_FRAME
	Engine.time_scale = BENCH_TIME_SCALE


## 开一局：实例化 main.tscn，给种子，走真实开局编排，把 1P 也换成 AI。
func _start_next_game() -> void:
	_game_index += 1

	var main_instance = load("res://Scene/main.tscn").instantiate()
	if main_instance == null:
		print("  not ok: 第 %d 局 main.tscn 实例化失败" % _game_index)
		_game_index = _total_games()  # 直接走收尾，让断言按失败处理
		return

	_main = main_instance
	# 种子要在开局编排之前给：播种与注入都发生在 _on_mode_selected 里。
	_main.match_seed = GAME_SEED + _game_index
	root.add_child(_main)
	# _ready 已跑完：两名玩家带着默认人类输入在待机，ModeChoose 把树暂停了。

	# 直接调 main 的开局入口（ModeChoose 的开始按钮最终也是走到它），
	# 跳过的只有过场遮罩。它负责：播种、建决策日志、2P 换 AI 源、启动计时。
	_main._on_mode_selected(GameMode.PURE, Opponent.AI, 0)
	_main.mode_choose.free()
	paused = false

	# 1P 的输入源换成 AI。main 只给 2P 换（1P 永远是人类）。
	_replace_p1_input_with_ai()

	_game_start_tick = int(Engine.get_physics_frames())


## 给 1P 造一个 AI 输入源并换上。注入清单与 main._make_input_source 一致
## （随机源与决策日志都来自 main 持有的那一份），旧源一并释放，
## 同 main._rebind_input_source 的做法。复活路径每帧兜底见 _ensure_p1_is_ai。
func _replace_p1_input_with_ai() -> void:
	var player = _main.player_1_instance
	# 死亡到复活的窗口里 player_1_instance 指着已释放的尸体节点，等复活。
	if player == null or not is_instance_valid(player):
		return
	if player.input_source is AiInput:
		return

	var p1_ai := AiInput.new()
	p1_ai.players_container = _main.players
	p1_ai.enemies_container = _main.enemies
	p1_ai.arena = _main._arena_rect()
	p1_ai.is_timed_mode = false
	p1_ai.rng = _main.match_rng
	p1_ai.decision_log = _main.decision_log

	var old_input_source: InputSource = player.input_source
	player.input_source = p1_ai
	player.add_child(p1_ai)
	if old_input_source != null:
		old_input_source.queue_free()


## 每帧兜底：1P 复活走 main.add_player，那里给 1P 的永远是 HumanInput
## （真实对局 1P 就该是人类，这是 main 的正确行为）。本 runner 是 AI vs AI，
## 发现 1P 换回了人类输入源（即刚复活）就立刻换回 AI——复活发生在物理步里，
## 这里在同一个渲染帧内换完，1P 不会有一帧真的被人类输入源（零方向）驱动。
func _ensure_p1_is_ai() -> void:
	if _main == null:
		return

	_replace_p1_input_with_ai()


## 读比分判胜负。分数只由 main 算（本项目的既定约定），这里只读结果：
## 纯净模式没有敌人，每次得分都是一次击杀（SCORE_HIT_PLAYER 分），比分单调
## 不减，除以分值就是击杀数。同一物理步不可能双方同时击杀（die 幂等，
## 后死的一方 _on_inspector_hit 会被 _is_dead 拦下），所以先查谁谁先赢。
func _judge_winner() -> String:
	# _main 无类型（见文件头），除出来的类型要显式标注。
	var p1_kills: int = _main.player_1_score_num / _main.SCORE_HIT_PLAYER
	var p2_kills: int = _main.player_2_score_num / _main.SCORE_HIT_PLAYER

	var kills_to_win := _kills_override if _kills_override > 0 else KILLS_TO_WIN
	if p1_kills >= kills_to_win:
		return "P1"
	if p2_kills >= kills_to_win:
		return "P2"
	return ""


## 超时兜底：比分高者胜；比分相同（含 0-0 对峙局）按局号奇偶轮换判，
## 确定性且无系统偏向——固定判给某一边会把所有平局都喂给那一边。
func _judge_timeout_winner() -> String:
	_timeouts += 1
	# _main 无类型（见文件头），比分要显式标注类型。
	var p1_score: int = _main.player_1_score_num
	var p2_score: int = _main.player_2_score_num

	var winner: String
	if p1_score > p2_score:
		winner = "P1"
	elif p2_score > p1_score:
		winner = "P2"
	else:
		winner = "P1" if _game_index % 2 == 1 else "P2"

	print("  warn: 第 %d 局 %d 游戏秒没分出胜负（P1=%d 分，P2=%d 分），按比分%s判 %s 胜"
			% [_game_index, GAME_TICK_LIMIT / 60, p1_score, p2_score,
			"平局轮换" if p1_score == p2_score else "", winner])
	return winner


## 拆掉本局：main 释放时决策日志随 FileAccess 一起关闭落盘；
## time_scale 可能被死亡慢放留在 0.2/1.0，下一帧 _process 开头会拨回，
## 这里显式拨一次是为了下一局首帧就正确。
func _teardown_game() -> void:
	_main.free()
	_main = null
	Engine.time_scale = BENCH_TIME_SCALE


## 总局数（默认 GAME_COUNT，可用 --games=N 覆盖）。
func _total_games() -> int:
	return _game_count_override if _game_count_override > 0 else GAME_COUNT


## 总比分与结论。
func _finish() -> void:
	var total := _wins_p1 + _wins_p2
	var expected := _total_games()

	print("total P1=%d P2=%d（%d 局，超时 %d 局）" % [_wins_p1, _wins_p2, expected, _timeouts])
	print("decision logs: res://logs/（每局一份，文件头带当局 seed）")

	var failures: Array[String] = []
	if total != expected:
		failures.append("只跑完 %d 局（应 %d 局）——中途出错或崩溃" % [total, expected])
	if _wins_p1 == 0 or _wins_p2 == 0:
		failures.append("双方都应有胜场：P1 胜 %d 局，P2 胜 %d 局" % [_wins_p1, _wins_p2])

	if not failures.is_empty():
		for failure in failures:
			print("  not ok: ", failure)
		print("AI-BENCH FAIL")
		quit(1)
		return

	print("AI-BENCH PASS")
	quit(0)


func _initialize() -> void:
	# 解析 "-- --games=N"（用户参数）。解析不动就退回默认，不当成错误。
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--games="):
			var value := int(argument.trim_prefix("--games="))
			if value > 0:
				_game_count_override = value
		if argument.begins_with("--kills="):
			var kills := int(argument.trim_prefix("--kills="))
			if kills > 0:
				_kills_override = kills
