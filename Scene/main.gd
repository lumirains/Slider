## 对局编排层：创建玩家、驱动计时、持有比分、管理死亡与复活。
##
## 负责：
## - 实例化两个玩家，按 Opponent 给 2P 注入人类或 AI 的输入源，接住他们的 player_die 和 hit_landed
## - 开局播种本局随机源（match_rng）并注入 AI 输入源与敌人组件；
##   同 seed 同结果（ROADMAP 第 4 节），自动对战 runner（tests/ai_bench.gd）靠它复现整轮
## - 开局建 AI 决策日志（AiDecisionLog），双方 AI 的状态切换写同一份文件
## - 收到命中后决定加几分（分数只在这里算，别的地方不碰）
## - 每个玩家死了就单独计时，到点重生
## - 结算演出、暂停菜单、退出对局
##
## 不负责：
## - 玩家怎么动（player.gd）
## - 撞上了什么（inspector.gd）
## - 敌人怎么生成（enemy_component.gd）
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

## 撞到敌人得几分。
const SCORE_HIT_ENEMY: int = 1
## 撞到对手得几分。
const SCORE_HIT_PLAYER: int = 10

## 比分数字"抖一下"的持续时间，单位秒。
const SCORE_POP_DURATION: float = 0.1

## 出生点相对视口的横向比例：1P 在左 1/4，2P 在右 3/4，纵向居中。
const SPAWN_X_RATIO_1: float = 0.25
const SPAWN_X_RATIO_2: float = 0.75

## AI 场地范围相对视口边缘的内收留白，单位 px。别让 AI 的目标点贴着墙。
const AI_ARENA_MARGIN: float = 48.0

## 复活等待时间在 main.tscn 的 RespawnTimer1 / RespawnTimer2 上设置（5.2 秒），
## 两个计时器的 wait_time 必须一致；计时走物理相位（main.tscn 里的
## process_callback = 0；注意这版引擎的枚举是 PHYSICS=0、IDLE=1，
## 已实测核实），与死亡慢放同一个时钟，这是可复现的一部分。

@export var player_scene: PackedScene
@export var pause_menu_scene: PackedScene

@onready var mode_choose = %ModeChoose
@onready var time_component = %TimeComponent
@onready var enemy_component = %EnemyComponent
@onready var players: Node2D = %Players
@onready var enemies: Node2D = %Enemies
@onready var respawn_timer_1: Timer = %RespawnTimer1
@onready var respawn_timer_2: Timer = %RespawnTimer2
@onready var respawn_time_information: Label = %RespawnTimeInformation
@onready var back_ground: CanvasLayer = %BackGround
@onready var player_1_score: RichTextLabel = %Player1Score
@onready var player_2_score: RichTextLabel = %Player2Score
@onready var time_count: RichTextLabel = %TimeCount
@onready var game_over: MarginContainer = %GameOver
@onready var score_bottom: MarginContainer = %ScoreBottom
@onready var score_distance: HBoxContainer = %ScoreDistance
@onready var firework: GPUParticles2D = %Firework

var player_1_instance: Player
var player_2_instance: Player

## 结算演出期间为 true，用来屏蔽暂停菜单。
var _is_game_over: bool = false

## 是否在限时模式。只有限时模式才需要每帧刷新倒计时文本。
var _is_timed_mode: bool = false

## 本局对手（人类 / AI），由 ModeChoose 在按下开始时选定。
## 对局场景载入时对手还没选，所以默认人类——和改动前的双人局完全一致。
var _opponent: int = Opponent.HUMAN

## 本局共用随机源：AI 的瞄准误差/绕圈起手与敌人的刷出节奏都从这里取数。
## 开局按 match_seed 播种后，注入给每个 AI 输入源与敌人组件（见 _on_mode_selected）。
var match_rng := RandomNumberGenerator.new()
## 本局随机种子。负数 = 开局时随机化（正常对局）；>= 0 = 固定种子（复现用），
## 由自动对战 runner 在开局前设置。播种后的实际值会写进决策日志文件头。
var match_seed: int = -1

## 本局的 AI 决策日志，开局创建，双方 AI 输入源共用一份文件；
## 随本节点释放，FileAccess 释放时关闭落盘。
var decision_log: AiDecisionLog = null

var player_1_score_num: int = 0
var player_2_score_num: int = 0
var time_count_num: int = 0

# 每个玩家当前那次抖动动画的序号，用来作废过期的复位协程。
# 下标 0 是 1P，1 是 2P。
var _score_pop_id: Array[int] = [0, 0]


func _ready() -> void:
	add_player(1)
	add_player(2)

	respawn_time_information.visible = false

	mode_choose.mode_selected.connect(_on_mode_selected)
	time_component.add_one_second.connect(_on_add_one_second)
	time_component.gameover.connect(_on_game_over)


func _process(_delta: float) -> void:
	if _is_timed_mode:
		_update_count_down()

	# 复活倒计时直接由两个计时器的剩余时间推导，不另外维护一个标志位。
	# 谁都没在等复活时，label 是隐藏的，这里就不用算。
	if not respawn_time_information.visible:
		return

	respawn_time_information.text = "%.1f" % maxf(respawn_timer_1.time_left, respawn_timer_2.time_left)


## 由 ModeChoose 在按下开始时调用。
func _on_mode_selected(mode: int, opponent: int, duration_seconds: int) -> void:
	_is_timed_mode = mode == GameMode.TIMED
	_opponent = opponent

	# 先播种再建输入源：AI 与敌人共用这一个随机源，同 seed 必同结果。
	# seed >= 0 是 runner 给的固定种子；负数随机化，实际种子照样记进日志头，
	# 想复盘哪局就拿哪局的 seed。
	if match_seed >= 0:
		match_rng.seed = match_seed
	else:
		match_rng.randomize()

	decision_log = AiDecisionLog.new(match_rng.seed,
			"timed" if _is_timed_mode else "pure")

	# 玩家在 _ready 时就创建了（面板背后能看到他们在原地待机），那时对手还没选，
	# 2P 先挂的是人类输入。选了 AI 就把输入源换掉：换源即可，实体不用重建。
	if opponent == Opponent.AI:
		_rebind_input_source(player_2_instance)
		_spawn_ai_debug_overlay()

	time_component.choose_game_mode(mode, duration_seconds)
	enemy_component.rng = match_rng
	enemy_component.set_up(mode, enemies)

	# 对局中用键盘/手柄，鼠标藏起来，避免光标停在画面中间。
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)


## 创建一个玩家并接上它的信号。复活时也走这里，所以两条路径的初始化一致。
func add_player(player_id: int) -> void:
	var instance: Player = player_scene.instantiate()
	instance.player_id = player_id
	instance.global_position = _spawn_position(player_id)

	# 输入源由编排层决定：实体只认 InputSource 契约，不自己找输入。
	# 1P 永远是人类；2P 按本局对手挂第二组键位或 AI（见 _make_input_source）。
	var input_source_instance := _make_input_source(player_id)
	instance.input_source = input_source_instance
	instance.add_child(input_source_instance)

	instance.player_die.connect(_on_player_die)
	instance.hit_landed.connect(_on_player_hit)

	players.add_child(instance)

	if player_id == 1:
		player_1_instance = instance
	else:
		player_2_instance = instance


## 按玩家编号和本局对手造输入源。1P 永远是人类；
## 2P 只有对手也是人类时才挂第二组键位，否则挂 AI（感知/决策/行动见 ai_input.gd）。
## 创建和开局换源共用这一个入口，"谁该拿到哪种输入源"只在这里回答。
func _make_input_source(player_id: int) -> InputSource:
	if player_id == 1 or _opponent == Opponent.HUMAN:
		var human_input := HumanInput.new()
		human_input.player_id = player_id
		return human_input

	# AI 的环境引用在这里按字段名注入：字段名即含义，不存在顺序写反的问题。
	# 复活重建输入源也走这里，注入的是当下的引用；
	# 对手节点由 AI 每拍从容器现取，不缓存，1P 复活换节点后自动跟上。
	var ai_input := AiInput.new()
	ai_input.players_container = players
	ai_input.enemies_container = enemies
	ai_input.arena = _arena_rect()
	ai_input.is_timed_mode = _is_timed_mode
	ai_input.rng = match_rng
	ai_input.decision_log = decision_log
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
	if event.is_action_pressed("pause"):
		if _is_game_over:
			return

		# 暂停菜单只能有一层。没有这个检查时快速按两下 ESC
		# 会叠出两个暂停菜单，关掉一个还剩一个。
		if _has_pause_menu():
			return

		var pause_menu_instance: PauseMenu = pause_menu_scene.instantiate()
		add_child(pause_menu_instance)

	if event.is_action_pressed("exit"):
		exit()


## 退回主菜单。清掉时间缩放和暂停状态，否则新场景一开场就是慢动作。
func exit() -> void:
	Engine.time_scale = 1.0
	get_tree().paused = false

	SceneLoader.change_to("res://Scene/UI/main_menu.tscn")


## 玩家撞到东西：决定加几分，然后交给 _add_score 显示。
func _on_player_hit(player_id: int, victim: Node2D) -> void:
	# 敌人是 StaticBody2D（自己不动），玩家是 CharacterBody2D（会动）。
	# 这里用类型区分记分规则，改动记分方式只需要动上面两个常量。
	var points := SCORE_HIT_ENEMY if victim is StaticBody2D else SCORE_HIT_PLAYER
	_add_score(points, player_id)


## 加分并让分数抖一下。
## 抖动分两步：先换成带 [wave] 的文本，0.1 秒后换回普通文本。
## 如果这 0.1 秒内又得了一次分，前一次的"换回"必须作废，
## 否则会把新分数刚设好的抖动文本抹掉。_score_pop_id 就是干这个的。
func _add_score(points: int, player_id: int) -> void:
	var label: RichTextLabel
	var value: int

	if player_id == 1:
		player_1_score_num = maxi(player_1_score_num + points, 0)
		label = player_1_score
		value = player_1_score_num
	else:
		player_2_score_num = maxi(player_2_score_num + points, 0)
		label = player_2_score
		value = player_2_score_num

	# 编号直接当下标：数组里 0 位是 1P，1 位是 2P。
	var slot := player_id - 1
	_score_pop_id[slot] += 1
	var pop_id: int = _score_pop_id[slot]

	label.text = "[center][wave freq=50 amp=80]%d" % [value]
	await get_tree().create_timer(SCORE_POP_DURATION).timeout

	if pop_id != _score_pop_id[slot]:
		return

	label.text = "[center]%d" % [value]


## 玩家死亡后的镜头演出：以死亡点为焦点推近，再退回。
## 注意这是缩放整个 BackGround 画布层，不是摄像机（见文件头的已知限制）。
func die_effect(player_position: Vector2) -> void:
	var tween_zoom_in := create_tween()
	tween_zoom_in.parallel().tween_property(back_ground, "scale", Vector2(2.0, 2.0), 0.4)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween_zoom_in.parallel().tween_property(back_ground, "offset", -player_position, 0.4)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)

	await tween_zoom_in.finished

	var tween_zoom_out := create_tween()
	tween_zoom_out.parallel().tween_property(back_ground, "scale", Vector2.ONE, 0.4)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	tween_zoom_out.parallel().tween_property(back_ground, "offset", Vector2.ZERO, 0.4)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)


## 玩家死亡：播演出、显示倒计时、到点重生。
func _on_player_die(player_id: int, player_position: Vector2) -> void:
	die_effect(player_position)

	# 倒计时的数字用死者队伍的颜色，一眼能看出在等谁。
	if player_id == 1:
		respawn_time_information.add_theme_color_override("font_color", Color(1, 0.18, 0.198))
	else:
		respawn_time_information.add_theme_color_override("font_color", Color(0, 0.62, 0.736))

	var tween_show := create_tween()
	tween_show.tween_property(respawn_time_information, "scale", Vector2.ZERO, 0.0)
	respawn_time_information.visible = true
	tween_show.tween_property(respawn_time_information, "scale", Vector2(1.4, 1.4), 0.2)
	tween_show.tween_property(respawn_time_information, "scale", Vector2.ONE, 0.1)

	# 每人一个计时器。共用一个的话，第二个人死亡会把第一个人的倒计时重置，
	# 先死的人会被无限拖后。
	var timer: Timer = respawn_timer_1 if player_id == 1 else respawn_timer_2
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

	add_player(player_id)


## 纯净模式的正计时：每秒累加，显示成 分:秒。
func _on_add_one_second() -> void:
	time_count_num += 1

	var minute := floori(time_count_num / 60.0)
	var second := time_count_num % 60
	time_count.text = "%d:%02d" % [minute, second]


## 限时模式的倒计时：把剩余秒数格式化成 分:秒。
func _update_count_down() -> void:
	var left: int = time_component.left_time

	var minute := floori(left / 60.0)
	var second := left % 60
	time_count.text = "%d:%02d" % [minute, second]


## 结算：弹出 GAME OVER、放烟花、把比分从底部推到中央，最后自动回主菜单。
func _on_game_over() -> void:
	_is_game_over = true
	respawn_time_information.visible = false

	firework.emitting = true

	var tween_game_over := create_tween().chain()
	game_over.visible = true
	tween_game_over.tween_property(game_over, "scale", Vector2.ZERO, 0.0)
	tween_game_over.tween_property(game_over, "scale", Vector2(1.4, 1.4), 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween_game_over.tween_property(game_over, "scale", Vector2.ONE, 0.1)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)

	# 比分先缩掉，把 margin/separation 改大（看起来像移到画面中央），再弹回来。
	var tween_score_bottom_in := create_tween()
	tween_score_bottom_in.tween_property(score_bottom, "scale", Vector2(1.2, 1.2), 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween_score_bottom_in.tween_property(score_bottom, "scale", Vector2.ZERO, 0.4)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)

	await tween_score_bottom_in.finished
	score_bottom.add_theme_constant_override("margin_bottom", 256)
	score_distance.add_theme_constant_override("separation", 180)

	var tween_score_bottom_out := create_tween()
	tween_score_bottom_out.tween_property(score_bottom, "scale", Vector2(1.2, 1.2), 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween_score_bottom_out.tween_property(score_bottom, "scale", Vector2.ONE, 0.1)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)

	var tween_time := create_tween().chain()
	tween_time.tween_property(Engine, "time_scale", 0.2, 0.4)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)

	await tween_time.finished
	get_tree().paused = true
	Engine.time_scale = 1.0

	await get_tree().create_timer(4.0).timeout
	exit()


## 场上是否已经有一个暂停菜单。用类型判断而不是节点名，
## 因为同名节点被加两次时引擎会自动改名（PauseMenu2），按名字找会漏。
func _has_pause_menu() -> bool:
	for child in get_children():
		if child is PauseMenu:
			return true
	return false


## 出生点：按视口比例算，不写死坐标。
func _spawn_position(player_id: int) -> Vector2:
	var view := get_viewport_rect().size
	var x_ratio := SPAWN_X_RATIO_1 if player_id == 1 else SPAWN_X_RATIO_2
	return Vector2(view.x * x_ratio, view.y * 0.5)
