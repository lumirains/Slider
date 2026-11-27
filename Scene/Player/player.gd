## 玩家实体：把输入转成位移，处理冲刺、被击中与死亡。
##
## 负责：
## - 读输入算移动方向，通过 VelocityComponent 推进位移
## - 头部朝向跟随速度方向（纯表现，只在渲染帧更新）
## - 冲刺：先提速再收尾
## - 被命中时的反馈粒子，以及自己的死亡流程
##
## 不负责：
## - 撞到了谁、值多少分（Inspector 上报命中，Main 决定分数）
## - 复活（Main 收到 player_die 后自己计时重生）
##
## 约束：
## - 位移只在 _physics_process 推进，渲染帧只做表现。两个时钟混用会导致
##   60Hz 和 144Hz 手感不一致，这是本仓库以前最大的一个问题。
## - die() 幂等：被撞和别的路径同时触发也只死一次，只发一次 player_die。
## - 死亡后不再响应输入、不再移动、不再参与碰撞。
class_name Player
extends CharacterBody2D

## 头部绕身体公转的半径，单位 px。头部就是判定区所在的位置。
const HEAD_ORBIT_RADIUS: float = 32.0

## 冲刺提速阶段的时长，单位秒。
const DASH_BOOST_DURATION: float = 0.12
## 冲刺收尾阶段的时长，单位秒。
const DASH_RECOVER_DURATION: float = 0.08

## 冲刺瞬间的速度倍率（相对 max_speed）。
const DASH_BOOST_SCALE: float = 2.0
## 冲刺收尾时的速度倍率（相对 max_speed）。
const DASH_RECOVER_SCALE: float = 0.2

## 队伍配色材质。都是 .tres 资源，只在启动时挂一次，运行时不改。
const BODY_MATERIAL_1 := preload("res://Scene/Player/body1.tres")
const BODY_MATERIAL_2 := preload("res://Scene/Player/body2.tres")
const HEAD_MATERIAL_1 := preload("res://Scene/Player/head1.tres")
const HEAD_MATERIAL_2 := preload("res://Scene/Player/head2.tres")
const HIT_MATERIAL_1 := preload("res://Scene/Player/hit1.tres")
const HIT_MATERIAL_2 := preload("res://Scene/Player/hit2.tres")

## 玩家标识：true 为 1P，false 为 2P。
## 它决定四件事：读哪一组输入动作、用哪套材质、出生在左边还是右边。
## TODO: 换成 int（1/2）。布尔值在计分、计时器、出生点里都要再转一次，
##       而且 "false 表示 2P" 这种约定读代码时要想一下。
@export var player_id: bool = true

@onready var velocity_component: VelocityComponent = %VelocityComponent
@onready var inspector: Area2D = %Inspector
@onready var body: GPUParticles2D = %Body
@onready var head: GPUParticles2D = %Head
@onready var hit: GPUParticles2D = %Hit

## 自己死亡时发出。Main 收到后开始给这个玩家计时复活。
signal player_die(player_id: bool, at: Vector2)

## 自己撞到了某个对象。分数不由玩家决定，所以这里只上报"撞到了谁"。
signal hit_landed(player_id: bool, victim: Node2D)

# 输入动作名。在 _ready 里按 player_id 拼一次就固定下来，
# 避免每帧去拼字符串（每帧都会产生新的 String，白给 GC 压力）。
var _move_left: StringName
var _move_right: StringName
var _move_up: StringName
var _move_down: StringName
var _dash_action: StringName

var _is_dashing: bool = false
var _is_dead: bool = false

# 最后一次真正移动的方向。冲刺取方向时如果速度为零、也没按方向键，就用它，
# 否则"站着按冲刺"会静默失败。初值朝上，与头部初始朝向一致。
var _last_facing: Vector2 = Vector2.UP


func _ready() -> void:
	_bind_input_actions()
	_apply_team_materials()

	inspector.hit.connect(_on_inspector_hit)


func _physics_process(delta: float) -> void:
	if _is_dead:
		return

	# 冲刺期间不接受转向，保持冲刺开始时的速度方向。
	if _is_dashing:
		velocity_component.move(self)
		return

	velocity_component.accelerate_in_direction(get_movement_direction(), delta)
	velocity_component.move(self)

	# 记录朝向。加一个下限是为了忽略刹停时的残余微小速度，
	# 否则松手瞬间的方向抖动会被记下来。
	if velocity.length() > 1.0:
		_last_facing = velocity.normalized()


func _process(_delta: float) -> void:
	if velocity == Vector2.ZERO:
		return

	# 头部绕身体转：位置和角度都跟着速度方向走，纯表现。
	head.position = velocity.normalized() * HEAD_ORBIT_RADIUS
	head.rotation = velocity.angle() + PI / 2.0


func _input(_event: InputEvent) -> void:
	if _is_dead or _is_dashing:
		return

	if not Input.is_action_just_pressed(_dash_action):
		return

	# 方向来源优先级：当前速度 → 当前输入 → 最后朝向。
	# 最后一档保证静止时也能冲出去，而不是按了没反应。
	var direction := velocity.normalized()
	if direction == Vector2.ZERO:
		direction = get_movement_direction().normalized()
	if direction == Vector2.ZERO:
		direction = _last_facing

	dash(direction)


## 当前输入的移动方向。未归一化：摇杆推一半就只走一半。
func get_movement_direction() -> Vector2:
	return Vector2(
		Input.get_axis(_move_left, _move_right),
		Input.get_axis(_move_up, _move_down),
	)


## 沿 direction 冲刺：先提到 2 倍速保持 0.12 秒，再降到 0.2 倍速保持 0.08 秒。
## 这里直接改写组件里的 velocity，所以组件本身不需要知道"冲刺"这个概念。
func dash(direction: Vector2) -> void:
	if _is_dashing or _is_dead:
		return

	_is_dashing = true
	velocity_component.velocity = direction * velocity_component.max_speed * DASH_BOOST_SCALE
	velocity_component.move(self)

	await get_tree().create_timer(DASH_BOOST_DURATION).timeout
	# 冲刺途中可能已经被撞死了，那时节点已被释放，不能再碰任何成员。
	if not is_instance_valid(self):
		return

	velocity_component.velocity = velocity.normalized() * velocity_component.max_speed * DASH_RECOVER_SCALE

	await get_tree().create_timer(DASH_RECOVER_DURATION).timeout
	if not is_instance_valid(self):
		return

	_is_dashing = false


## 播放一次受击粒子。粒子是 one_shot，restart() 会从头再放一次。
func show_hit() -> void:
	hit.restart()


## 进入死亡流程。幂等：重复调用只触发一次 player_die。
func die() -> void:
	if _is_dead:
		return
	_is_dead = true

	# 关掉自己的判定区，自己不再造成伤害。
	inspector.monitoring = false

	# 关掉碰撞层：尸体在接下来的 0.4 秒里仍然存在，
	# 如果还被对手撞到，就会再算一次分。
	set_deferred("collision_layer", 0)

	body.emitting = false
	head.emitting = false

	player_die.emit(player_id, global_position)

	# 死亡时短暂慢放，让击杀有分量。两段 tween 一共 0.4 秒。
	var tween_in := create_tween()
	tween_in.tween_property(Engine, "time_scale", 0.2, 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	await tween_in.finished

	var tween_out := create_tween()
	tween_out.tween_property(Engine, "time_scale", 1.0, 0.2)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	await tween_out.finished

	queue_free()


## 把输入动作名按玩家编号拼好存起来。动作名定义在 project.godot 的 [input] 里。
func _bind_input_actions() -> void:
	var suffix := "1" if player_id else "2"
	_move_left = StringName("move_left" + suffix)
	_move_right = StringName("move_right" + suffix)
	_move_up = StringName("move_up" + suffix)
	_move_down = StringName("move_down" + suffix)
	_dash_action = StringName("dash" + suffix)


## 按队伍挂上对应颜色的粒子材质。1P 红，2P 青。
func _apply_team_materials() -> void:
	if player_id:
		body.process_material = BODY_MATERIAL_1
		head.process_material = HEAD_MATERIAL_1
		hit.process_material = HIT_MATERIAL_1
	else:
		body.process_material = BODY_MATERIAL_2
		head.process_material = HEAD_MATERIAL_2
		hit.process_material = HIT_MATERIAL_2


## 头部判定区撞到东西：自己闪一下，上报给 Main 算分，然后让对方死。
## 谁死由被撞的对象自己决定（敌人和玩家都实现了 die）。
func _on_inspector_hit(victim: Node2D) -> void:
	if _is_dead:
		return

	show_hit()
	hit_landed.emit(player_id, victim)

	if victim.has_method("die"):
		victim.die()
