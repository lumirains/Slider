## 玩家实体：把输入源的回答转成位移，处理冲刺、被击中与死亡。
##
## 负责：
## - 向注入的输入源要方向，通过 VelocityComponent 推进位移
## - 每物理帧轮询一次冲刺意愿（wants_dash），决定何时 dash
## - 头部朝向跟随速度方向（纯表现，只在渲染帧更新）
## - 冲刺：先提速再收尾
## - 被命中时的反馈粒子，以及自己的死亡流程
##
## 不负责：
## - 读输入（输入源由 Main 注入，实体只认 InputSource 契约）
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

## 玩家编号：1 为 1P，2 为 2P。它决定三件事：用哪套材质、出生在左边还是右边、
## 信号里上报给 Main 的身份。读哪一组输入动作这件事归注入的输入源
## （见 HumanInput.player_id），两边都由 main.add_player 从同一个编号喂进去。
@export var player_id: int = 1

## 回答"想去哪、想不想冲刺"的输入源。由 Main 注入，实体不自己找输入。
## 没有它实体只能站着（见 InputSource 的默认回答）。
var input_source: InputSource

@onready var velocity_component: VelocityComponent = %VelocityComponent
@onready var inspector: Area2D = %Inspector
@onready var body: GPUParticles2D = %Body
@onready var head: GPUParticles2D = %Head
@onready var hit: GPUParticles2D = %Hit

## 自己死亡时发出。Main 收到后开始给这个玩家计时复活。
signal player_die(player_id: int, at: Vector2)

## 自己撞到了某个对象。分数不由玩家决定，所以这里只上报"撞到了谁"。
signal hit_landed(player_id: int, victim: Node2D)

var _is_dashing: bool = false
var _is_dead: bool = false

# 最后一次真正移动的方向。冲刺取方向时如果速度为零、也没按方向键，就用它，
# 否则"站着按冲刺"会静默失败。初值朝上，与头部初始朝向一致。
var _last_facing: Vector2 = Vector2.UP


func _ready() -> void:
	assert(input_source != null, "Player 没有输入源：由 main.gd 的 add_player 注入（见 InputSource 契约）")
	_apply_team_materials()

	inspector.hit.connect(_on_inspector_hit)


func _physics_process(delta: float) -> void:
	if _is_dead:
		return

	# 冲刺判定轮询输入契约。wants_dash() 是一次性回答，而且必须放在
	# 下面的提前返回之前问——否则冲刺期间按下的那一下不会被消费，
	# 会憋到冲刺结束后突然冒出来一次迟到的冲刺。
	if input_source.wants_dash():
		dash(_dash_direction())

	# 冲刺期间不接受转向，保持冲刺开始时的速度方向。
	# dash() 起步时已经按冲刺速度走了一步，这里同帧再走一步：
	# 两步合起来才是冲刺的实际起步位移（旧版是输入分发和物理帧各走一步）。
	if _is_dashing:
		velocity_component.move(self)
		return

	velocity_component.accelerate_in_direction(input_source.get_movement_direction(), delta)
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


## 冲刺方向来源优先级：当前速度 → 当前输入 → 最后朝向。
## 最后一档保证静止时也能冲出去，而不是按了没反应。
func _dash_direction() -> Vector2:
	var direction := velocity.normalized()
	if direction == Vector2.ZERO:
		direction = input_source.get_movement_direction().normalized()
	if direction == Vector2.ZERO:
		direction = _last_facing
	return direction


## 沿 direction 冲刺：先提到 2 倍速保持 0.12 秒，再降到 0.2 倍速保持 0.08 秒。
## 这里直接改写组件里的 velocity，所以组件本身不需要知道"冲刺"这个概念。
func dash(direction: Vector2) -> void:
	if _is_dashing or _is_dead:
		return

	_is_dashing = true
	velocity_component.velocity = direction * velocity_component.max_speed * DASH_BOOST_SCALE
	velocity_component.move(self)

	# 两段计时放物理相位（create_timer 第三参）：SceneTreeTimer 默认按渲染帧的
	# 墙钟 delta 计时，收尾落在哪个物理帧之间会随帧率漂移，同 seed 的整局
	# 状态序列因此不可复现（ROADMAP 第 4 节）。物理相位按物理 delta 计时，
	# 第几步收尾是恒定的。process_always 保持 true，与默认行为一致。
	await get_tree().create_timer(DASH_BOOST_DURATION, true, true).timeout
	# 冲刺途中可能已经被撞死了，那时节点已被释放，不能再碰任何成员。
	if not is_instance_valid(self):
		return

	velocity_component.velocity = velocity.normalized() * velocity_component.max_speed * DASH_RECOVER_SCALE

	await get_tree().create_timer(DASH_RECOVER_DURATION, true, true).timeout
	if not is_instance_valid(self):
		return

	_is_dashing = false


## 播放一次受击粒子。粒子是 one_shot，restart() 会从头再放一次。
func show_hit() -> void:
	hit.restart()


## 是否已进入死亡流程。AI 感知用它区分"对手死了"和"对手在视野外"：
## 尸体在复活前的那零点几秒还挂在树上，但已经不该被当作目标。
func is_dead() -> bool:
	return _is_dead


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
	# 放物理相位（原因同 dash 的计时器）：它们写的是全局 time_scale，
	# 何时收尾必须落在恒定的物理步上，否则同一 seed 的对局不可复现。
	var tween_in := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	tween_in.tween_property(Engine, "time_scale", 0.2, 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	await tween_in.finished

	var tween_out := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	tween_out.tween_property(Engine, "time_scale", 1.0, 0.2)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	await tween_out.finished

	queue_free()


## 按队伍挂上对应颜色的粒子材质。1P 红，2P 青。
func _apply_team_materials() -> void:
	if player_id == 1:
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
