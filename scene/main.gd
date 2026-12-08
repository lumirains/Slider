## 对局编排层：创建玩家、驱动计时、持有比分、管理死亡与复活。
##
## 负责：
## - 实例化两个玩家，按 Opponent 给 2P 注入人类或 AI 的输入源，接住他们的 player_die 和 hit_landed
## - 开局播种本局随机源（match_rng）并注入 AI 输入源；
##   同 seed 同结果（ROADMAP 第 4 节），自动对战 runner（tests/ai_bench.gd）靠它复现整轮
## - 开局在 AI 对局建 AI 决策日志（AiDecisionLog），双方 AI 的状态切换写同一份文件
## - 收到命中后决定加几分（分数只在这里算，别的地方不碰）
## - 每个玩家死了就单独计时，到点重生
## - 暂停菜单、退出对局、统一管理死亡推镜与全局慢放 Tween
##
## 不负责：
## - 玩家怎么动（player.gd）
## - 撞上了什么（inspector.gd）
## - 时间怎么走（time_component.gd）
## - 决策日志怎么写（ai_decision_log.gd）
##
## 约束：
## - 跨实体的状态（比分、游戏阶段）只存在这里，玩家自己不持有
## - 两个复活计时器各管一个玩家，共用一个的话，后死的人会重置先死的人的倒计时
## - 比分抖动动画带序号，后一次得分会作废前一次的复位协程
##
## 已知限制（想继续改造的话从这里下手）：
## 整个世界（Players / Enemies）挂在 BackGround 这个 CanvasLayer 下面，
## 死亡推镜是靠缩放这个 layer 实现的。这等于没有摄像机，以后想加镜头跟随
## 就得把玩家移出 CanvasLayer 并引入 Camera2D，同时会改变推镜的观感。
extends Node2D

## 撞到对手得几分（供 ai_bench 3 杀胜负统计读取）。
const SCORE_HIT_PLAYER: int = 10

## 出生点相对视口的横向比例：1P 在左 1/4，2P 在右 3/4，纵向居中。
const SPAWN_X_RATIO_1: float = 0.25
const SPAWN_X_RATIO_2: float = 0.75
## 出生圆圈随机半径，单位 px：避免每次开局完全镜像导致双方反复直线互冲。
const SPAWN_RANDOM_RADIUS: float = 120.0
## 多人混战模式默认参战数量（可由 ModeChoose 自定义，范围 2~8）。
const DEFAULT_BRAWL_PLAYER_COUNT: int = 4
const MIN_BRAWL_PLAYER_COUNT: int = 2
const MAX_BRAWL_PLAYER_COUNT: int = 8
## 混战模式独立复活等待时间，单位秒（比 1v1 略短以保持节奏紧凑）。
const BRAWL_RESPAWN_DELAY: float = 3.5
## 混战模式沿场地大椭圆均分出生的半轴与局部抖动半径，单位 px。
const BRAWL_SPAWN_RING_RX: float = 360.0
const BRAWL_SPAWN_RING_RY: float = 210.0
const BRAWL_SPAWN_JITTER_RADIUS: float = 55.0
## 混战模式击杀镜头抖动振幅（px）与持续时间（秒）。
const CAMERA_SHAKE_AMPLITUDE: float = 14.0
const CAMERA_SHAKE_DURATION: float = 0.22
## 人类玩家被击杀时的重击抖动振幅（px）与持续时间（秒）。
const HURT_SHAKE_AMPLITUDE: float = 24.0
const HURT_SHAKE_DURATION: float = 0.32

## AI 场地范围相对视口边缘的内收留白，单位 px。别让 AI 的目标点贴着墙。
const AI_ARENA_MARGIN: float = 48.0

## 复活等待时间在 main.tscn 的 RespawnTimer1 / RespawnTimer2 上设置（5.2 秒），
## 两个计时器的 wait_time 必须一致；计时走物理相位（main.tscn 里的
## process_callback = 0；注意这版引擎的枚举是 PHYSICS=0、IDLE=1，
## 已实测核实），与死亡慢放同一个时钟，这是可复现的一部分。

@export var player_scene: PackedScene
@export var pause_menu_scene: PackedScene

@onready var mode_choose: ModeChoose = %ModeChoose
@onready var time_component: TimeComponent = %TimeComponent
@onready var players: Node2D = %Players
@onready var respawn_timer_1: Timer = %RespawnTimer1
@onready var respawn_timer_2: Timer = %RespawnTimer2
@onready var respawn_time_information: Label = %RespawnTimeInformation
@onready var back_ground: CanvasLayer = %BackGround
@onready var hud_bottom: HudBottom = %HudBottom

var player_1_instance: Player
var player_2_instance: Player

## 本局对手模式，由 ModeChoose 在按下开始时选定。
## 对局场景载入时模式还没选，先按 HUMAN 待机，选定后再按需替换输入源。
var _opponent: int = Opponent.HUMAN
## 当前混战模式总参战人数（由 ModeChoose 传入，默认 4）。
var _brawl_player_count: int = DEFAULT_BRAWL_PLAYER_COUNT
## 本局所有 AI 是否使用强化学习大脑（由 ModeChoose 的 BrainToggle 开关决定）。
var _use_rl_brain: bool = false

## 本局共用随机源：AI 的瞄准误差/绕圈起手从这里取数。
## 开局按 match_seed 播种后，注入给每个 AI 输入源（见 _on_mode_selected）。
var match_rng := RandomNumberGenerator.new()
## 本局随机种子。负数 = 开局时随机化（正常对局）；>= 0 = 固定种子（复现用），
## 由自动对战 runner 在开局前设置。播种后的实际值会写进决策日志文件头。
var match_seed: int = -1

## 可选的大脑工厂覆盖（player_id -> Callable 返回 AiBrainBase），供 ai_bench / RL 对照实验注入。
var ai_brain_factories: Dictionary = {}
## 可选的难度参数覆盖（player_id -> AiDifficulty），供 ai_bench 测试不同难度对手。
var ai_difficulty_overrides: Dictionary = {}

## 本局的 AI 决策日志，开局创建，双方 AI 输入源共用一份文件；
## 随本节点释放，FileAccess 释放时关闭落盘。
var decision_log: AiDecisionLog = null

var player_1_score_num: int = 0
var player_2_score_num: int = 0
var time_count_num: int = 0
## 混战模式击杀计数（player_id -> kills），由 F3 调试视图直接读取显示。
var _brawl_kills: Dictionary = {}

# 统一持有的镜头推镜与全局慢放 Tween，防止双杀并发抢占属性。
var _die_effect_tween: Tween
var _time_scale_tween: Tween
# 人类玩家对局时的自定义四芒星鼠标光标。
var _mouse_cursor: MouseCursor = null
# 场地增益球生成器（挂在 BackGround 下与玩家同一坐标系）。
var _powerup_spawner: PowerupSpawner = null
# 记录最近一次被人类（1P）击杀的受害者编号，用于通知 _on_player_die 保留推镜特写。
var _pending_human_kill_victim_id: int = -1


func _ready() -> void:
	add_player(1)
	add_player(2)

	respawn_time_information.visible = false
	_mouse_cursor = MouseCursor.new()
	_mouse_cursor.players_container = players
	add_child(_mouse_cursor)

	_powerup_spawner = PowerupSpawner.new()
	back_ground.add_child(_powerup_spawner)
	hud_bottom.players_container = players

	mode_choose.mode_selected.connect(_on_mode_selected)
	time_component.add_one_second.connect(_on_add_one_second)


func _process(_delta: float) -> void:
	# 复活倒计时直接由两个计时器的剩余时间推导，不另外维护一个标志位。
	# 谁都没在等复活时，label 是隐藏的，这里就不用算。
	if not respawn_time_information.visible:
		return

	respawn_time_information.text = "%.1f" % maxf(respawn_timer_1.time_left, respawn_timer_2.time_left)


## 由 ModeChoose 在按下开始时调用。
func _on_mode_selected(opponent: int, brawl_count: int = DEFAULT_BRAWL_PLAYER_COUNT,
		use_rl_brain: bool = false) -> void:
	_opponent = opponent
	_brawl_player_count = clampi(brawl_count, MIN_BRAWL_PLAYER_COUNT, MAX_BRAWL_PLAYER_COUNT)
	_use_rl_brain = use_rl_brain

	# 先播种再建输入源：双方 AI 共用这一个随机源，同 seed 必同结果。
	# seed >= 0 是 runner 给的固定种子；负数随机化，实际种子照样记进日志头，
	# 想复盘哪局就拿哪局的 seed。
	if match_seed >= 0:
		match_rng.seed = match_seed
	else:
		match_rng.randomize()

	var is_brawl := _is_brawl_mode()
	var total_players := _brawl_player_count if is_brawl else 2
	var hud_ids: Array[int] = []
	for id in range(1, total_players + 1):
		hud_ids.append(id)
	hud_bottom.setup_players(hud_ids)
	hud_bottom.set_time(0)
	if is_instance_valid(_powerup_spawner):
		_powerup_spawner.start(_arena_rect(), match_rng)

	# 播种后再按随机源把待机中的双方摆进各自的出生点，兼顾随机性与同 seed 可复现。
	if is_instance_valid(player_1_instance):
		player_1_instance.global_position = _spawn_position(1)
	if is_instance_valid(player_2_instance):
		player_2_instance.global_position = _spawn_position(2)

	if opponent == Opponent.AI or opponent == Opponent.AI_VS_AI or is_brawl:
		decision_log = AiDecisionLog.new(match_rng.seed, "brawl" if is_brawl else "pure")
		# 玩家在 _ready 时就创建了（面板背后能看到他们在原地待机），那时模式还没选，
		# 先挂的是人类输入。选了含 AI 的模式就把对应玩家的输入源换掉：换源即可，实体不用重建。
		if opponent == Opponent.AI_VS_AI or opponent == Opponent.AI_BRAWL:
			_rebind_input_source(player_1_instance)
		_rebind_input_source(player_2_instance)
		if is_brawl:
			_brawl_kills.clear()
			for id in range(1, _brawl_player_count + 1):
				_brawl_kills[id] = 0
			for extra_id in range(3, _brawl_player_count + 1):
				add_player(extra_id)
		_spawn_ai_debug_overlay()

	time_component.start_timer()

	# 进入对局隐藏系统光标；有人类玩家参战时显示四芒星自定义光标，纯看海模式保持无光标。
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
	if is_instance_valid(_mouse_cursor):
		var has_human := (opponent == Opponent.HUMAN or opponent == Opponent.AI or opponent == Opponent.HUMAN_BRAWL)
		_mouse_cursor.set_active(has_human)


func _is_brawl_mode() -> bool:
	return _opponent == Opponent.AI_BRAWL or _opponent == Opponent.HUMAN_BRAWL


func _has_human_player() -> bool:
	return _opponent == Opponent.HUMAN or _opponent == Opponent.AI or _opponent == Opponent.HUMAN_BRAWL


## 创建一个玩家并接上它的信号。复活时传入预计算的出生点，与 RespawnMarker 精确重合。
func add_player(player_id: int, forced_spawn_pos: Variant = null,
		grant_respawn_invuln: bool = false) -> void:
	var instance: Player = player_scene.instantiate()
	instance.player_id = player_id
	instance.global_position = forced_spawn_pos if forced_spawn_pos is Vector2 else _spawn_position(player_id)

	# 输入源由编排层决定：实体只认 InputSource 契约，不自己找输入。
	# 1P 永远是人类；2P 按本局对手挂第二组键位或 AI（见 _make_input_source）。
	var input_source_instance := _make_input_source(player_id)
	instance.input_source = input_source_instance
	instance.add_child(input_source_instance)

	instance.player_die.connect(_on_player_die)
	instance.hit_landed.connect(_on_player_hit)
	instance.super_dash_event.connect(_on_player_super_dash_event)

	players.add_child(instance)
	if grant_respawn_invuln:
		instance.grant_respawn_invulnerability()

	if player_id == 1:
		player_1_instance = instance
		if _has_human_player() and ForeGround != null and ForeGround.has_method("set_dead_state"):
			ForeGround.set_dead_state(false)
	elif player_id == 2:
		player_2_instance = instance


## 按玩家编号和本局模式造输入源：
## - HUMAN：1P、2P 都是人类
## - AI：1P 人类，2P AI
## - HUMAN_BRAWL：1P 人类，2P+ 全部为 AI
## - AI_VS_AI / AI_BRAWL：全部玩家都是 AI，无人工操控
## 创建和开局换源共用这一个入口，"谁该拿到哪种输入源"只在这里回答。
func _make_input_source(player_id: int) -> InputSource:
	var is_ai := (_opponent == Opponent.AI_VS_AI or _opponent == Opponent.AI_BRAWL) \
			or (_opponent == Opponent.AI and player_id == 2) \
			or (_opponent == Opponent.HUMAN_BRAWL and player_id >= 2)
	if not is_ai:
		var human_input := HumanInput.new()
		human_input.player_id = player_id
		return human_input

	# AI 的环境引用在这里按字段名注入：字段名即含义，不存在顺序写反的问题。
	# 复活重建输入源也走这里，注入的是当下的引用；
	# 对手节点由 AI 每拍从容器现取，不缓存，1P 复活换节点后自动跟上。
	var ai_input := AiInput.new()
	ai_input.players_container = players
	ai_input.powerups_container = _powerup_spawner
	ai_input.arena = _arena_rect()
	ai_input.rng = match_rng
	ai_input.decision_log = decision_log
	if ai_brain_factories.has(player_id):
		var factory: Variant = ai_brain_factories[player_id]
		if factory is Callable and (factory as Callable).is_valid():
			ai_input.brain = (factory as Callable).call()
	elif _use_rl_brain:
		ai_input.brain = RlBrain.new(RlBrain.DEFAULT_WEIGHTS_PATH)
	if ai_difficulty_overrides.has(player_id) and ai_difficulty_overrides[player_id] is AiDifficulty:
		ai_input.difficulty = ai_difficulty_overrides[player_id]
	elif _is_brawl_mode():
		ai_input.difficulty = AiDifficulty.make_brawl_persona(player_id)
	return ai_input


## AI 用的场地范围：视口矩形内收一圈留白。世界挂在 BackGround 下、
## 没有摄像机（见文件头），所以视口矩形就是世界边界。
func _arena_rect() -> Rect2:
	return Rect2(Vector2.ZERO, get_viewport_rect().size).grow(-AI_ARENA_MARGIN)


## AI 调试可视化（F3 切换）：挂在 BackGround 下，与玩家同一坐标系。
## 一局只建一个；AI 输入源随复活重建，覆盖层自己每帧现查当前那份。
func _spawn_ai_debug_overlay() -> void:
	if _has_debug_overlay():
		return

	var overlay := AiDebugOverlay.new()
	overlay.players_container = players
	overlay.kill_counts = _brawl_kills
	back_ground.add_child(overlay)


## 场上是否已有一个调试覆盖层。用类型判断而不是节点名，
## 理由同 _has_pause_menu：同名节点被引擎自动改名后按名字找会漏。
func _has_debug_overlay() -> bool:
	for child in back_ground.get_children():
		if child is AiDebugOverlay:
			return true
	return false


## 把玩家身上的输入源换成按当前对手新建的一个，旧输入源一并释放。
## 只在开局时用：玩家创建得比对手选定早。复活路径走 add_player，
## 那时 _opponent 已经定下，天然会按新对手配置建源。
func _rebind_input_source(player: Player) -> void:
	var old_input_source: InputSource = player.input_source

	var input_source_instance := _make_input_source(player.player_id)
	player.input_source = input_source_instance
	player.add_child(input_source_instance)

	if old_input_source != null:
		old_input_source.queue_free()


func _input(event: InputEvent) -> void:
	# 模式选择面板尚未关闭时，ESC 交给 ModeChoose 直接退回主菜单，不弹暂停菜单。
	if is_instance_valid(mode_choose):
		return

	if event.is_action_pressed("pause") or event.is_action_pressed("exit"):
		# 暂停菜单只能有一层。没有这个检查时快速按两下 ESC/Space
		# 会叠出两个暂停菜单，关掉一个还剩一个。
		if _has_pause_menu():
			return

		var pause_menu_instance: PauseMenu = pause_menu_scene.instantiate()
		add_child(pause_menu_instance)


## 退回主菜单。清掉时间缩放和暂停状态，否则新场景一开场就是慢动作。
func exit() -> void:
	if is_instance_valid(_time_scale_tween):
		_time_scale_tween.kill()
	if is_instance_valid(_die_effect_tween):
		_die_effect_tween.kill()

	Engine.time_scale = 1.0
	get_tree().paused = false
	if is_instance_valid(_mouse_cursor):
		_mouse_cursor.set_active(false)
	if ForeGround != null and ForeGround.has_method("reset_effects"):
		ForeGround.reset_effects()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	SceneLoader.change_to("res://scene/ui/main_menu.tscn")


func _on_player_super_dash_event(event_type: String, _at: Vector2) -> void:
	if event_type == "start":
		shake_camera(9.5, 0.14, false)
	elif event_type == "wall_hit":
		shake_camera(15.0, 0.18, false)


## 玩家撞到东西：
## - 有 Human 参与的模式中，人类（1P）完成击杀时触发镜头推近特写 + 慢放 + CRT 冲击
## - 1v1 累加顶部计分，混战模式累加 F3 个人击杀计数
func _on_player_hit(killer_id: int, victim: Node2D) -> void:
	if _has_human_player() and killer_id == 1 and victim is Player:
		var victim_player := victim as Player
		_pending_human_kill_victim_id = victim_player.player_id
		die_effect(victim_player.global_position)
		_play_kill_slowmo()
		if ForeGround != null and ForeGround.has_method("pulse_kill_punch"):
			ForeGround.pulse_kill_punch()

	hud_bottom.record_kill(killer_id)
	if _is_brawl_mode():
		_brawl_kills[killer_id] = _brawl_kills.get(killer_id, 0) + 1
		return
	if killer_id == 1:
		player_1_score_num += SCORE_HIT_PLAYER
	elif killer_id == 2:
		player_2_score_num += SCORE_HIT_PLAYER


## 玩家死亡后的镜头演出：以死亡点为焦点推近，再退回。
## 注意这是缩放整个 BackGround 画布层，不是摄像机（见文件头的已知限制）。
func die_effect(player_position: Vector2) -> void:
	if is_instance_valid(_die_effect_tween):
		_die_effect_tween.kill()

	_die_effect_tween = create_tween()
	_die_effect_tween.tween_property(back_ground, "scale", Vector2(2.0, 2.0), 0.4)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_die_effect_tween.parallel().tween_property(back_ground, "offset", -player_position, 0.4)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_die_effect_tween.chain().tween_property(back_ground, "scale", Vector2.ONE, 0.4)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	_die_effect_tween.parallel().tween_property(back_ground, "offset", Vector2.ZERO, 0.4)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)


## 死亡慢放：统一放物理相位（与 dash / 复活计时器同一时钟），
## 由 Main 持有句柄，双杀并发时先 kill 旧 Tween 避免抢写 Engine.time_scale。
func _play_kill_slowmo() -> void:
	if is_instance_valid(_time_scale_tween):
		_time_scale_tween.kill()

	_time_scale_tween = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_time_scale_tween.tween_property(Engine, "time_scale", 0.2, 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_time_scale_tween.tween_property(Engine, "time_scale", 1.0, 0.2)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)


## 镜头抖动：短促衰减偏移 BackGround，不缩放、不慢放。
## force = false 且当前正在播放击杀推镜特写时，跳过抖动以免打断特写动画。
func shake_camera(amplitude: float = CAMERA_SHAKE_AMPLITUDE,
		duration: float = CAMERA_SHAKE_DURATION, force: bool = false) -> void:
	if not force and back_ground.scale.distance_to(Vector2.ONE) > 0.05:
		return
	if is_instance_valid(_die_effect_tween):
		_die_effect_tween.kill()

	back_ground.scale = Vector2.ONE
	_die_effect_tween = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	var steps: int = 6
	var step_time := duration / float(steps + 1)
	for i in range(steps):
		var decay := 1.0 - float(i) / float(steps)
		var amp := amplitude * decay
		var offset := Vector2.from_angle(match_rng.randf_range(0.0, TAU)) * amp
		_die_effect_tween.tween_property(back_ground, "offset", offset, step_time)
	_die_effect_tween.tween_property(back_ground, "offset", Vector2.ZERO, step_time)


## 在地图上放置预出生标记：与实际重生位置和复活倒计时精确同步。
## 人类玩家与 AI 使用不同视觉造型（人类为双环+小四芒星，AI 为方角括弧+空心菱形）。
func _spawn_respawn_marker(player_id: int, at_pos: Vector2, duration: float, is_human: bool = false) -> void:
	var marker := RespawnMarker.new()
	marker.global_position = at_pos
	marker.team_color = Player.team_color(player_id)
	marker.total_duration = duration
	marker.is_human = is_human
	back_ground.add_child(marker)


## 玩家死亡：
## - 有 Human 参与的模式：人类击杀对手已在 _on_player_hit 播推镜；人类（1P）被击杀时用强力抖动 + CRT 加重降饱和（复活时恢复）
## - 所有待复活飞船（无论人类还是 AI）提前算好下一次出生点并挂上 RespawnMarker 进度信标
func _on_player_die(player_id: int, player_position: Vector2) -> void:
	var killed_by_human := (_pending_human_kill_victim_id == player_id)
	if killed_by_human:
		_pending_human_kill_victim_id = -1

	var next_spawn := _spawn_position(player_id)
	var is_human_victim := _has_human_player() and player_id == 1

	if _opponent == Opponent.AI_BRAWL or (_opponent == Opponent.HUMAN_BRAWL and player_id != 1):
		if not killed_by_human:
			shake_camera()
		_spawn_respawn_marker(player_id, next_spawn, BRAWL_RESPAWN_DELAY, false)
		await get_tree().create_timer(BRAWL_RESPAWN_DELAY, false, true).timeout
		if is_instance_valid(self):
			add_player(player_id, next_spawn, true)
		return

	if is_human_victim:
		shake_camera(HURT_SHAKE_AMPLITUDE, HURT_SHAKE_DURATION, true)
		if ForeGround != null and ForeGround.has_method("set_dead_state"):
			ForeGround.set_dead_state(true)
	elif not killed_by_human:
		die_effect(player_position)
		_play_kill_slowmo()

	# 倒计时的数字用死者队伍的颜色，一眼能看出在等谁。
	respawn_time_information.add_theme_color_override("font_color", Player.team_color(player_id))

	var tween_show := create_tween()
	tween_show.tween_property(respawn_time_information, "scale", Vector2.ZERO, 0.0)
	respawn_time_information.visible = true
	tween_show.tween_property(respawn_time_information, "scale", Vector2(1.4, 1.4), 0.2)
	tween_show.tween_property(respawn_time_information, "scale", Vector2.ONE, 0.1)

	# 每人一个计时器。共用一个的话，第二个人死亡会把第一个人的倒计时重置，
	# 先死的人会被无限拖后。
	var timer: Timer = respawn_timer_1 if player_id == 1 else respawn_timer_2
	_spawn_respawn_marker(player_id, next_spawn, timer.wait_time + 0.3, is_human_victim)
	timer.start()

	await timer.timeout

	# 倒计时数字的退场动画放物理相位（同 player.die 的慢放 tween）：它被
	# await 挡在 add_player 前面，收尾落在哪个物理步必须恒定，否则复活的
	# 时机随墙钟抖 ±1 步，无头对局从复活起就不可复现（ROADMAP 第 4 节）。
	var tween_hide := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	tween_hide.tween_property(respawn_time_information, "scale", Vector2(1.2, 1.2), 0.1)
	tween_hide.tween_property(respawn_time_information, "scale", Vector2.ONE, 0.2)

	await tween_hide.finished

	# 另一个人可能还在等复活，那就把倒计时留给他继续显示。
	if respawn_timer_1.time_left <= 0.0 and respawn_timer_2.time_left <= 0.0:
		respawn_time_information.visible = false

	if is_instance_valid(self):
		add_player(player_id, next_spawn, true)


## 纯净模式的正计时：每秒累加，同步刷新底部装饰计时胶囊。
func _on_add_one_second() -> void:
	time_count_num += 1
	hud_bottom.set_time(time_count_num)


## 场上是否已经有一个暂停菜单。用类型判断而不是节点名，
## 因为同名节点被加两次时引擎会自动改名（PauseMenu2），按名字找会漏。
func _has_pause_menu() -> bool:
	for child in get_children():
		if child is PauseMenu:
			return true
	return false


## 出生点：
## - 1v1 模式：以左右 1/4、3/4 为圆心，在 SPAWN_RANDOM_RADIUS 圆内面积均匀随机采样；
## - 混战模式：沿场地中心椭圆大环均分方位，并叠加局部圆内随机偏移，避免扎堆出生。
func _spawn_position(player_id: int) -> Vector2:
	var view := get_viewport_rect().size
	var pos: Vector2
	if _is_brawl_mode():
		var slot_angle := TAU * float(player_id - 1) / float(maxi(_brawl_player_count, 1))
		var ring_center := view * 0.5 + Vector2(
				cos(slot_angle) * BRAWL_SPAWN_RING_RX,
				sin(slot_angle) * BRAWL_SPAWN_RING_RY)
		var jitter_angle := match_rng.randf_range(0.0, TAU)
		var jitter_r := sqrt(match_rng.randf()) * BRAWL_SPAWN_JITTER_RADIUS
		pos = ring_center + Vector2.from_angle(jitter_angle) * jitter_r
	else:
		var x_ratio := SPAWN_X_RATIO_1 if player_id == 1 else SPAWN_X_RATIO_2
		var center := Vector2(view.x * x_ratio, view.y * 0.5)
		var angle := match_rng.randf_range(0.0, TAU)
		var radius := sqrt(match_rng.randf()) * SPAWN_RANDOM_RADIUS
		pos = center + Vector2.from_angle(angle) * radius
	var safe_rect := _arena_rect()
	if safe_rect.size != Vector2.ZERO:
		pos = pos.clamp(safe_rect.position, safe_rect.end)
	return pos
