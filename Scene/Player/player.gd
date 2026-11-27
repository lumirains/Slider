## 玩家实体：把输入意图转成位移，并在被击中时进入死亡流程。
##
## 负责：
## - 读取输入，算出移动方向与冲刺方向
## - 通过 VelocityComponent 推进位移（只在物理帧）
## - 头部朝向跟随速度方向（纯表现，渲染帧更新）
## - 死亡流程：关闭碰撞与粒子、发出 player_die、镜头效果结束后自我销毁
##
## 不负责：
## - 计分（Main 监听 Inspector 的命中结果后处理）
## - 复活（Main 在收到 player_die 后为每个玩家独立计时）
##
## 约束：
## - 位移只在 _physics_process 推进，渲染帧只做表现，保证不同帧率下手感一致
## - die() 幂等：重复调用只触发一次 player_die
class_name Player
extends CharacterBody2D

## 头部绕身体公转的半径，单位 px。
const HEAD_ORBIT_RADIUS := 32.0

## 冲刺各阶段的时长，单位秒。
const DASH_BOOST_DURATION := 0.12
const DASH_RECOVER_DURATION := 0.08

## 冲刺瞬间与收尾时的速度倍率（相对 max_speed）。
const DASH_BOOST_SCALE := 2.0
const DASH_RECOVER_SCALE := 0.2

## 队伍配色材质。只在启动时挂上去，运行时不改。
const BODY_MATERIAL_1 := preload("res://Scene/Player/body1.tres")
const BODY_MATERIAL_2 := preload("res://Scene/Player/body2.tres")
const HEAD_MATERIAL_1 := preload("res://Scene/Player/head1.tres")
const HEAD_MATERIAL_2 := preload("res://Scene/Player/head2.tres")
const HIT_MATERIAL_1 := preload("res://Scene/Player/hit1.tres")
const HIT_MATERIAL_2 := preload("res://Scene/Player/hit2.tres")

## 玩家标识：true 为 1P，false 为 2P。
## TODO: 换成 int 索引。布尔值在计分和计时器里都要再转一次。
@export var player_id: bool = true

@onready var velocity_component: VelocityComponent = %VelocityComponent
@onready var inspector: Area2D = %Inspector
@onready var body: GPUParticles2D = %Body
@onready var head: GPUParticles2D = %Head
@onready var hit: GPUParticles2D = %Hit

## 玩家死亡时发出，携带玩家标识与死亡位置。Main 用它触发复活计时。
signal player_die

# 输入动作名在 _ready 里拼一次，避免每帧拼字符串。
var _move_left: StringName
var _move_right: StringName
var _move_up: StringName
var _move_down: StringName
var _dash_action: StringName

var _is_dashing: bool = false
var _is_dead: bool = false

# 最后一次真正移动的方向。冲刺时如果速度为零、也没按方向，就用它，
# 免得"站着按冲刺"什么都不发生。初值朝上，与头部初始朝向一致。
var _last_facing: Vector2 = Vector2.UP


func _ready() -> void:
	var suffix := "1" if player_id else "2"
	_move_left = StringName("move_left" + suffix)
	_move_right = StringName("move_right" + suffix)
	_move_up = StringName("move_up" + suffix)
	_move_down = StringName("move_down" + suffix)
	_dash_action = StringName("dash" + suffix)

	_apply_team_materials()


func _physics_process(delta: float) -> void:
	if _is_dead:
		return

	if _is_dashing:
		velocity_component.move(self)
		return

	velocity_component.accelerate_in_direction(get_movement_direction(), delta)
	velocity_component.move(self)

	if velocity.length() > 1.0:
		_last_facing = velocity.normalized()


func _process(_delta: float) -> void:
	if velocity == Vector2.ZERO:
		return

	head.position = velocity.normalized() * HEAD_ORBIT_RADIUS
	head.rotation = velocity.angle() + PI / 2.0


func _input(_event: InputEvent) -> void:
	if _is_dead or _is_dashing:
		return

	if not Input.is_action_just_pressed(_dash_action):
		return

	# 方向来源按优先级：当前速度 → 当前输入 → 最后朝向。
	# 最后一步保证"站着不动按冲刺"也能冲出去，而不是静默失败。
	var direction := velocity.normalized()
	if direction == Vector2.ZERO:
		direction = get_movement_direction().normalized()
	if direction == Vector2.ZERO:
		direction = _last_facing

	dash(direction)


## 当前输入的移动方向，未归一化（摇杆推一半就只走一半）。
func get_movement_direction() -> Vector2:
	return Vector2(
		Input.get_axis(_move_left, _move_right),
		Input.get_axis(_move_up, _move_down),
	)


## 沿 direction 冲刺：先提到 2 倍速，再收尾到 0.2 倍。
func dash(direction: Vector2) -> void:
	if _is_dashing or _is_dead:
		return

	_is_dashing = true
	velocity_component.velocity = direction * velocity_component.max_speed * DASH_BOOST_SCALE
	velocity_component.move(self)

	await get_tree().create_timer(DASH_BOOST_DURATION).timeout
	if not is_instance_valid(self):
		return
	velocity_component.velocity = velocity.normalized() * velocity_component.max_speed * DASH_RECOVER_SCALE

	await get_tree().create_timer(DASH_RECOVER_DURATION).timeout
	if not is_instance_valid(self):
		return
	_is_dashing = false


## 播放一次受击粒子，由 Inspector 判定命中时调用。
func show_hit() -> void:
	hit.restart()


## 进入死亡流程。幂等：重复调用只触发一次 player_die。
func die() -> void:
	if _is_dead:
		return
	_is_dead = true

	inspector.monitoring = false
	# 关掉碰撞层：尸体在剩下的 0.4 秒里不该再被对手撞到、再算一次分。
	set_deferred("collision_layer", 0)

	body.emitting = false
	head.emitting = false

	player_die.emit(player_id, global_position)

	var tween_in := create_tween()
	tween_in.tween_property(Engine, "time_scale", 0.2, 0.2)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	await tween_in.finished

	var tween_out := create_tween()
	tween_out.tween_property(Engine, "time_scale", 1.0, 0.2)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	await tween_out.finished

	queue_free()


func _apply_team_materials() -> void:
	if player_id:
		body.process_material = BODY_MATERIAL_1
		head.process_material = HEAD_MATERIAL_1
		hit.process_material = HIT_MATERIAL_1
	else:
		body.process_material = BODY_MATERIAL_2
		head.process_material = HEAD_MATERIAL_2
		hit.process_material = HIT_MATERIAL_2
