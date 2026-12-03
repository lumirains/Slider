## 敌人：场地里漂浮的障碍，撞上就死，撞死它得 1 分。
##
## 负责：
## - 出生后 1 秒内不可碰撞（避免贴脸生成直接判死）
## - 存活 12 秒或被撞后消散，消散期间退出碰撞判定
##
## 不负责：
## - 怎么生成、生成在哪（enemy_component.gd）
## - 撞上之后加几分（main.gd）
##
## 约束：根节点是 StaticBody2D 而不是 Node2D，因为它自己不动。
## 碰撞层 3（Enemy），玩家头部的 Inspector 用 mask 6 只检测玩家和敌人。
## class_name 供 AI 感知按类型挑可拾取物（ai_perception.gd），不靠字符串。
class_name Enemy
extends StaticBody2D

## 出生后的不可碰撞时间，单位秒。
const SPAWN_GRACE_TIME: float = 1.0

## 消散动画时长，单位秒。粒子以 2 倍速播完，这段时间里节点仍然存在。
const FADE_OUT_TIME: float = 2.0

@onready var out_line: GPUParticles2D = %OutLine
@onready var body: GPUParticles2D = %Body
@onready var collision_shape: CollisionShape2D = %CollisionShape
@onready var life_time: Timer = %LifeTime

# 防止 die() 被调用两次：被撞和"存活时间到"是两个独立来源，
# 可能几乎同时发生，而消散流程不该重入。
var _is_dying: bool = false


func _ready() -> void:
	life_time.timeout.connect(die)

	# 出生保护。等满 1 秒再把碰撞打开，给双方反应时间。
	await get_tree().create_timer(SPAWN_GRACE_TIME, true, true).timeout
	if not is_instance_valid(self) or _is_dying:
		return
	call_deferred("_enable_collision")


## 消散。幂等：被撞和存活到期只会走一次。
func die() -> void:
	if _is_dying:
		return
	_is_dying = true

	# 立刻退出碰撞判定。用 call_deferred 是因为物理体的 disabled
	# 不能在物理回调里直接改，会报 "Can't change this state while flushing queries"。
	call_deferred("_disable_collision")

	# 粒子不立刻停，而是加速播完，视觉上是"散开"而不是"消失"。
	body.emitting = false
	body.speed_scale = 2.0
	out_line.emitting = false
	out_line.speed_scale = 2.0

	await get_tree().create_timer(FADE_OUT_TIME, true, true).timeout
	if is_instance_valid(self):
		queue_free()


## 还能不能被撞。AI 感知用它挑可拾取物：消散中的敌人不算数。
func is_collectible() -> bool:
	return not _is_dying


func _enable_collision() -> void:
	if _is_dying:
		return
	collision_shape.disabled = false


func _disable_collision() -> void:
	collision_shape.disabled = true
