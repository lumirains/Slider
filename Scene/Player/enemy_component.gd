## 敌人生成组件：按随机间隔往场地里投放敌人。
##
## 负责：
## - 定时生成敌人并随机摆放
## - 对局结束时让场上所有敌人一起消散
##
## 不负责：
## - 敌人自身的行为（enemy.gd）
## - 对局什么时候开始（Main 通过 set_up 通知）
##
## 约束：
## - 只在限时模式生成。纯净模式一局只有对抗，没有敌人，也没有分数。
## - 敌人容器由 Main 传入，不从树上按组查找（TASTE 反模式 2）。
## - 随机源由 Main 注入（main 持有 match_rng 并播种，同 seed 同结果，
##   ROADMAP 第 4 节）；不经 Main 的用法保持默认（new() 自带随机种子）。
extends Node

## 敌人场景，由 enemy_component.tscn 指定。
@export var enemy_scene: PackedScene

## 敌人容器，由 Main 在 set_up 时传入：生成往里加，结算从里清。
## 旧版靠 "enemies" 组 get_tree().get_first_node_in_group 全局查找，
## 是 TASTE 反模式 2 在本仓库的最后两处，已消灭。
var _enemies_container: Node2D

## 本局共用随机源，由 Main 在 set_up 前注入（同 seed 同结果，ROADMAP 第 4 节）。
## 不经 Main 的用法保持默认——new() 自带随机种子，每次运行都不同。
var rng := RandomNumberGenerator.new()

## 生成点与场地边缘的留白，单位 px。
## 横向 32 是为了不贴着墙出生；纵向 96 是为了避开顶部计时和底部比分。
const SPAWN_MARGIN := Vector2(32, 96)

## 两次生成之间的随机间隔基数，单位秒。实际间隔是 1~2 秒。
const SPAWN_INTERVAL_BASE: float = 1.0

@onready var timer: Timer = %Timer
@onready var time_component = %TimeComponent


func _ready() -> void:
	timer.timeout.connect(_on_add_enemy)
	time_component.gameover.connect(_on_gameover)


## 由 Main 在对局开始时调用，顺便把敌人容器交进来。纯净模式下不启动生成。
func set_up(mode: int, enemy_container: Node2D) -> void:
	_enemies_container = enemy_container

	if mode == GameMode.TIMED:
		timer.start(_next_interval())


func _on_gameover() -> void:
	timer.stop()

	# 结算画面上不该还挂着敌人，让它们一起散掉。
	for enemy in _get_enemies():
		if enemy.has_method("die"):
			enemy.die()


func _on_add_enemy() -> void:
	var enemy_instance: Node2D = enemy_scene.instantiate()
	enemy_instance.global_position = _random_spawn_position()

	_enemies_container.add_child(enemy_instance)

	timer.start(_next_interval())


## 场上所有敌人。容器是 Main 在 set_up 时传入的引用，不再按组查找。
func _get_enemies() -> Array[Node]:
	return _enemies_container.get_children()


## 场地内随机一点，避开 UI 区域。
## 用视口尺寸而不是写死 1280x720：换分辨率时这里不用改。
func _random_spawn_position() -> Vector2:
	var view := get_viewport().get_visible_rect().size
	return Vector2(
		rng.randf_range(SPAWN_MARGIN.x, view.x - SPAWN_MARGIN.x),
		rng.randf_range(SPAWN_MARGIN.y, view.y - SPAWN_MARGIN.y),
	)


## 下一次生成的间隔。加随机是为了不让节奏变得可预测。
func _next_interval() -> float:
	return rng.randf() + SPAWN_INTERVAL_BASE
