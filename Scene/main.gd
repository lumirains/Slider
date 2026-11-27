## 对局编排层：创建玩家、驱动计时、持有比分、管理死亡与复活。
##
## 负责：
## - 按所选模式启动倒计时或敌人生成
## - 实例化玩家，监听 player_die，为每个玩家独立计时复活
## - 持有双方比分（跨实体的状态只在这里）
## - 结算演出与暂停菜单
##
## 不负责：
## - 玩家如何移动（player.gd）
## - 命中判定与加分类型（inspector.gd）
## - 敌人如何生成（enemy_component.gd）
##
## 约束：
## - 两个玩家的复活计时互不干扰，各用一个 Timer，不共享
## - 比分抖动动画带序号，后一次得分会作废前一次的复位协程
extends Node2D

## 比分抖动动画的持续时间，单位秒。
const SCORE_POP_DURATION := 0.1

## 玩家出生点，单位 px。
## TODO: 改成按视口比例算，现在写死的是 1280x720 下的坐标。
const PLAYER_SPAWN_1 := Vector2(360, 360)
const PLAYER_SPAWN_2 := Vector2(920, 360)

@export var player_scene: PackedScene
@export var pause_menu_scene: PackedScene
@export var change_scene_scene: PackedScene

@onready var time_component = %TimeComponent
@onready var enemy_component = %EnemyComponent
@onready var players: Node2D = %Players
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

var game_over_flag: bool = false
var game_mode: bool = false  # true = 限时模式，false = 纯净模式

var player_1_score_num: int = 0
var player_2_score_num: int = 0
var time_count_num: int = 0

# 每个玩家当前那次抖动动画的序号，用来作废过期的复位协程。
var _score_pop_id: Array[int] = [0, 0]

signal mode
signal player_score_changed


func _ready() -> void:
	add_player(true)
	add_player(false)

	respawn_time_information.visible = false

	player_score_changed.connect(on_player_score_changed)
	mode.connect(on_mode_select)
	time_component.add_one_second.connect(on_add_one_second)
	time_component.gameover.connect(on_game_over)


func _process(_delta: float) -> void:
	if game_mode:
		update_count_down()

	# 复活倒计时由两个计时器直接推导，不额外维护标志位。
	if not respawn_time_information.visible:
		return

	respawn_time_information.text = "%.1f" % maxf(respawn_timer_1.time_left, respawn_timer_2.time_left)


func on_mode_select(select_mode: String, time_count_para: int) -> void:
	if select_mode == "timing":
		game_mode = true

	time_component.choose_game_mode(game_mode, time_count_para)
	enemy_component.set_up(game_mode)

	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)


func add_player(player_id: bool) -> void:
	var instance: Player = player_scene.instantiate()
	instance.player_id = player_id
	instance.global_position = PLAYER_SPAWN_1 if player_id else PLAYER_SPAWN_2
	instance.player_die.connect(on_player_die)

	players.add_child(instance)

	if player_id:
		player_1_instance = instance
	else:
		player_2_instance = instance


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if game_over_flag:
			return

		var pause_menu_instance = pause_menu_scene.instantiate() as CanvasLayer
		add_child(pause_menu_instance)

	if event.is_action_pressed("exit"):
		exit()


func exit() -> void:
	Engine.time_scale = 1.0
	get_tree().paused = false
	var change_scene_instance = change_scene_scene.instantiate() as CanvasLayer
	get_tree().root.add_child(change_scene_instance)

	await change_scene_instance.change_scene_ready
	get_tree().change_scene_to_file("res://Scene/UI/main_menu.tscn")


func on_player_score_changed(count: int, player_id: bool) -> void:
	var label: RichTextLabel
	var value: int

	if player_id:
		player_1_score_num = maxi(player_1_score_num + count, 0)
		label = player_1_score
		value = player_1_score_num
	else:
		player_2_score_num = maxi(player_2_score_num + count, 0)
		label = player_2_score
		value = player_2_score_num

	var slot := 0 if player_id else 1
	_score_pop_id[slot] += 1
	var pop_id: int = _score_pop_id[slot]

	label.text = "[center][wave freq=50 amp=80]%d" % [value]
	await get_tree().create_timer(SCORE_POP_DURATION).timeout

	# 期间又得分了：这次复位作废，交给最新那次收尾。
	if pop_id != _score_pop_id[slot]:
		return

	label.text = "[center]%d" % [value]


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


func on_player_die(player_id: bool, player_position: Vector2) -> void:
	die_effect(player_position)

	if player_id:
		respawn_time_information.add_theme_color_override("font_color", Color(1, 0.18, 0.198))
	else:
		respawn_time_information.add_theme_color_override("font_color", Color(0, 0.62, 0.736))

	var tween_show := create_tween()
	tween_show.tween_property(respawn_time_information, "scale", Vector2.ZERO, 0.0)
	respawn_time_information.visible = true
	tween_show.tween_property(respawn_time_information, "scale", Vector2(1.4, 1.4), 0.2)
	tween_show.tween_property(respawn_time_information, "scale", Vector2.ONE, 0.1)

	# 每个玩家用各自的计时器：两个人同时阵亡时互不重置对方的倒计时。
	var timer: Timer = respawn_timer_1 if player_id else respawn_timer_2
	timer.start()

	await timer.timeout

	var tween_hide := create_tween()
	tween_hide.tween_property(respawn_time_information, "scale", Vector2(1.2, 1.2), 0.1)
	tween_hide.tween_property(respawn_time_information, "scale", Vector2.ONE, 0.2)

	await tween_hide.finished

	# 另一个玩家可能还在等复活，那就把倒计时留给他的计时器继续显示。
	if respawn_timer_1.time_left <= 0.0 and respawn_timer_2.time_left <= 0.0:
		respawn_time_information.visible = false

	add_player(player_id)


func on_add_one_second() -> void:
	time_count_num += 1
	var minute := floori(time_count_num / 60.0)
	var second := time_count_num % 60

	time_count.text = "%d:%02d" % [minute, second]


func update_count_down() -> void:
	var left: int = time_component.left_time
	var minute := floori(left / 60.0)
	var second := left % 60

	time_count.text = "%d:%02d" % [minute, second]


func on_game_over() -> void:
	game_over_flag = true
	respawn_time_information.visible = false

	firework.emitting = true

	var tween_game_over := create_tween().chain()
	game_over.visible = true
	tween_game_over.tween_property(game_over, "scale", Vector2.ZERO, 0.0)
	tween_game_over.tween_property(game_over, "scale", Vector2(1.4, 1.4), 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween_game_over.tween_property(game_over, "scale", Vector2.ONE, 0.1)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)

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

	await get_tree().create_timer(4).timeout
	exit()
