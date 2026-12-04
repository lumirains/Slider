## 玩家实体：把输入源的回答转成位移，处理冲刺、被击中与死亡。
##
## 负责：
## - 向注入的输入源要方向，通过 VelocityComponent 推进位移
## - 每物理帧轮询一次冲刺意愿（wants_dash），决定何时 dash
## - 头部朝向在物理帧同步跟随速度方向（保证子节点 Inspector 碰撞盒与帧率无关）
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
## 冲刺结束后进入冷却的时长，单位秒。冷却期间不可再次冲刺，但保留完整机动手感。
const DASH_COOLDOWN_DURATION: float = 2.0

## 冲刺瞬间的速度倍率（相对 max_speed）。
const DASH_BOOST_SCALE: float = 2.0
## 冲刺收尾时的速度倍率（相对 max_speed）。
const DASH_RECOVER_SCALE: float = 0.2

## 粒子材质模板：统一以 1P 的 .tres 作为唯一物理形态母版（速度、大小曲线、发散角等），
## 所有队伍（1P/2P/3P+）均在此基础上应用专属多色渐变与色相漂移；
## 原有 body2/head2/hit2.tres 保留在目录中备作参考。
const BODY_MATERIAL_TEMPLATE := preload("res://scene/player/body1.tres")
const HEAD_MATERIAL_TEMPLATE := preload("res://scene/player/head1.tres")
const HIT_MATERIAL_TEMPLATE := preload("res://scene/player/hit1.tres")
## 额外队伍（3P+）的主色表（供 F3 文本与受击粒子使用）：熔金、极光绿、星云紫、炽热橙。
const EXTRA_TEAM_COLORS: Array[Color] = [
	Color(1.0, 0.82, 0.15, 1.0),
	Color(0.18, 0.95, 0.48, 1.0),
	Color(0.78, 0.28, 1.0, 1.0),
	Color(1.0, 0.45, 0.12, 1.0),
]
## 6 支预设队伍的手调多色渐变配置（1P/2P 完整还原原版 head1/head2 与 body1/body2 的华丽效果）：
## - head_offsets / head_colors: 船头 3 色 Cubic 跨色相渐变
## - body_color / body_hue_range: 船身底色与宽色相漂移区间
const TEAM_PALETTES: Array[Dictionary] = [
	# 1P：原版烈焰（暖橙 -> 烈红 -> 金黄）+ 宽色相炫彩尾迹
	{
		"head_offsets": [0.0, 0.398, 0.708],
		"head_colors": [Color(0.82, 0.40959, 0.1886, 1.0), Color(0.94, 0.0, 0.0, 1.0), Color(0.969905, 0.721258, 0.0, 1.0)],
		"body_color": Color(1.0, 1.0, 1.0, 1.0),
		"body_hue_min": -0.95,
		"body_hue_max": -0.60,
	},
	# 2P：原版冰晶（纯白 -> 亮青绿 -> 深海蓝）+ 宽色相炫彩尾迹
	{
		"head_offsets": [0.25, 0.663, 0.877],
		"head_colors": [Color(1.0, 1.0, 1.0, 1.0), Color(0.0, 0.889435, 0.765671, 1.0), Color(0.000006, 0.506872, 0.660935, 1.0)],
		"body_color": Color(1.0, 1.0, 1.0, 1.0),
		"body_hue_min": 0.60,
		"body_hue_max": 0.95,
	},
	# 3P：熔金日珥（白金 -> 琥珀金 -> 烈焰橙）
	{
		"head_offsets": [0.05, 0.45, 0.85],
		"head_colors": [Color(1.0, 0.98, 0.84, 1.0), Color(1.0, 0.82, 0.12, 1.0), Color(0.95, 0.35, 0.05, 1.0)],
		"body_color": Color(1.0, 0.92, 0.42, 1.0),
		"body_hue_min": -0.14,
		"body_hue_max": 0.10,
	},
	# 4P：极光翡翠（淡黄绿 -> 霓虹翠绿 -> 深青蓝）
	{
		"head_offsets": [0.05, 0.45, 0.85],
		"head_colors": [Color(0.86, 1.0, 0.62, 1.0), Color(0.10, 0.95, 0.48, 1.0), Color(0.02, 0.52, 0.62, 1.0)],
		"body_color": Color(0.45, 1.0, 0.65, 1.0),
		"body_hue_min": -0.12,
		"body_hue_max": 0.16,
	},
	# 5P：星云霓虹（亮粉白 -> 霓虹紫 -> 电光靛蓝）
	{
		"head_offsets": [0.05, 0.45, 0.85],
		"head_colors": [Color(1.0, 0.78, 0.98, 1.0), Color(0.80, 0.22, 1.0, 1.0), Color(0.24, 0.34, 0.96, 1.0)],
		"body_color": Color(0.90, 0.50, 1.0, 1.0),
		"body_hue_min": -0.16,
		"body_hue_max": 0.12,
	},
	# 6P：炽热珊瑚（明黄 -> 亮橙 -> 玫红）
	{
		"head_offsets": [0.05, 0.45, 0.85],
		"head_colors": [Color(1.0, 0.94, 0.52, 1.0), Color(1.0, 0.46, 0.12, 1.0), Color(0.92, 0.12, 0.46, 1.0)],
		"body_color": Color(1.0, 0.64, 0.36, 1.0),
		"body_hue_min": -0.12,
		"body_hue_max": 0.14,
	},
]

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
## 冲刺剩余冷却时间（秒），走物理帧递减以保证同 seed 确定性。
var _dash_cooldown_left: float = 0.0

# 最后一次真正移动的方向。冲刺取方向时如果速度为零、也没按方向键，就用它，
# 否则"站着按冲刺"会静默失败。初值朝上，与头部初始朝向一致。
var _last_facing: Vector2 = Vector2.UP


func _ready() -> void:
	assert(input_source != null, "Player 没有输入源：由 main.gd 的 add_player 注入（见 InputSource 契约）")
	_apply_team_materials()
	_update_combat_visuals()

	inspector.hit.connect(_on_inspector_hit)


func _physics_process(delta: float) -> void:
	if _is_dead:
		return

	if _dash_cooldown_left > 0.0 and not _is_dashing:
		_dash_cooldown_left = maxf(_dash_cooldown_left - delta, 0.0)

	# 冲刺判定轮询输入契约。wants_dash() 是一次性回答，而且必须放在
	# 下面的提前返回之前问——否则冲刺或冷却期间按下的那一下不会被消费，
	# 会憋到结束后突然冒出来一次迟到的冲刺。
	if input_source.wants_dash():
		dash(_dash_direction())

	# 冲刺期间不接受转向，保持冲刺开始时的速度方向。
	# dash() 起步时已经按冲刺速度走了一步，这里同帧再走一步：
	# 两步合起来才是冲刺的实际起步位移（旧版是输入分发和物理帧各走一步）。
	if _is_dashing:
		velocity_component.move(self)
		_update_head_transform()
		_update_combat_visuals()
		return

	velocity_component.accelerate_in_direction(input_source.get_movement_direction(), delta)
	velocity_component.move(self)
	_update_head_transform()
	_update_combat_visuals()

	# 记录朝向。加一个下限是为了忽略刹停时的残余微小速度，
	# 否则松手瞬间的方向抖动会被记下来。
	if velocity.length() > 1.0:
		_last_facing = velocity.normalized()


## 头部绕身体转：位置和角度在物理帧同步更新，因为伤害判定区 Inspector 挂在 Head 下，
## 必须保证 60Hz 与 144Hz 下的碰撞盒位姿完全一致。
func _update_head_transform() -> void:
	if velocity == Vector2.ZERO:
		return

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
	if _is_dashing or _is_dead or _dash_cooldown_left > 0.0:
		return

	_is_dashing = true
	velocity_component.velocity = direction * velocity_component.max_speed * DASH_BOOST_SCALE
	velocity_component.move(self)

	# 两段计时放物理相位（create_timer 第三参）：SceneTreeTimer 默认按渲染帧的
	# 墙钟 delta 计时，收尾落在哪个物理帧之间会随帧率漂移，同 seed 的整局
	# 状态序列因此不可复现（ROADMAP 第 4 节）。物理相位按物理 delta 计时，
	# 第几步收尾是恒定的；process_always = false 确保暂停时同步冻结。
	await get_tree().create_timer(DASH_BOOST_DURATION, false, true).timeout
	# 冲刺途中可能已经被撞死了，节点已进入死亡流程或已被释放，不能再改写状态。
	if not is_instance_valid(self) or _is_dead:
		return

	velocity_component.velocity = velocity.normalized() * velocity_component.max_speed * DASH_RECOVER_SCALE

	await get_tree().create_timer(DASH_RECOVER_DURATION, false, true).timeout
	if not is_instance_valid(self) or _is_dead:
		return

	_is_dashing = false
	_dash_cooldown_left = DASH_COOLDOWN_DURATION


## 播放一次受击粒子。粒子是 one_shot，restart() 会从头再放一次。
func show_hit() -> void:
	hit.restart()


## 是否已进入死亡流程。AI 感知用它区分"对手死了"和"对手在视野外"：
## 尸体在复活前的那零点几秒还挂在树上，但已经不该被当作目标。
func is_dead() -> bool:
	return _is_dead


## 自身当前朝向（单位向量）。供 AiPerception 直接读取，避免多 AI 混战切换静止目标时串台。
func get_facing() -> Vector2:
	return _last_facing


## 船头当前是否具备击杀判定：只要存活，船头撞到对手身体即可完成击杀。
func is_lethal() -> bool:
	return not _is_dead


## 当前是否处于无敌状态：冲刺期间（含爆发与收尾段）免疫撞击伤害。
func is_invulnerable() -> bool:
	return _is_dashing


## 冲刺剩余冷却秒数（0.0 表示冲刺就绪且机动未受惩罚）。
func get_dash_cooldown_left() -> float:
	return _dash_cooldown_left


## 通过 GPU 粒子密度（amount_ratio）与流速（speed_scale）表现战斗状态，保持原有霓虹纯色：
## - 船身（Body）：冲刺冷却期间粒子变少、变慢，随冷却进度回升，就绪瞬间恢复满喷发；
## - 船头（Head）：冲刺致命期满载高速喷射；冷却期稀疏缓慢；平时保持蓄势状态。
func _update_combat_visuals() -> void:
	if _is_dashing:
		body.amount_ratio = 1.0
		body.speed_scale = 2.0
		head.amount_ratio = 1.0
		head.speed_scale = 2.5
	elif _dash_cooldown_left > 0.0:
		var progress := 1.0 - clampf(_dash_cooldown_left / DASH_COOLDOWN_DURATION, 0.0, 1.0)
		body.amount_ratio = lerpf(0.25, 0.85, progress)
		body.speed_scale = lerpf(0.35, 0.85, progress)
		head.amount_ratio = 0.22
		head.speed_scale = 0.35
	else:
		body.amount_ratio = 1.0
		body.speed_scale = 1.0
		head.amount_ratio = 0.75
		head.speed_scale = 1.0


## 进入死亡流程。幂等：已死或处于冲刺无敌期时直接忽略。
func die() -> void:
	if _is_dead or _is_dashing:
		return
	_is_dead = true

	# 关掉自己的判定区，自己不再造成伤害（物理信号回调期需延迟修改）。
	inspector.set_deferred("monitoring", false)

	# 关掉碰撞层：尸体在接下来的 0.4 秒里仍然存在，
	# 如果还被对手撞到，就会再算一次分。
	set_deferred("collision_layer", 0)

	body.emitting = false
	head.emitting = false

	player_die.emit(player_id, global_position)

	# 死亡慢放由 Main 统一接管防并发；尸体自身按物理相位保留 0.4 秒后释放（暂停时冻结）。
	await get_tree().create_timer(0.4, false, true).timeout
	if is_instance_valid(self):
		queue_free()


## 按队伍挂上对应颜色的粒子材质：全员统一基于单套物理母版 .tres，
## 颜色套用手调多色 Cubic 渐变与色相漂移（1P/2P 完整还原原版华丽渐变）。
func _apply_team_materials() -> void:
	var color := Player.team_color(player_id)
	var palette := _palette_for_player(player_id)
	body.process_material = _make_tinted_body_material(palette)
	head.process_material = _make_tinted_head_material(palette)
	hit.process_material = _make_tinted_hit_material(color)


## 按玩家编号返回队伍主色（1P 红、2P 青、3P+ 霓虹色表，超出后黄金比例 HSV），供受击与 HUD 共用。
static func team_color(id: int) -> Color:
	if id == 1:
		return Color(1.0, 0.18, 0.196, 1.0)
	if id == 2:
		return Color(0.0, 0.62, 0.737, 1.0)
	var idx := id - 3
	if idx >= 0 and idx < EXTRA_TEAM_COLORS.size():
		return EXTRA_TEAM_COLORS[idx]
	return Color.from_hsv(fmod(float(id) * 0.61803398875, 1.0), 0.85, 1.0)


func _palette_for_player(id: int) -> Dictionary:
	var idx := id - 1
	if idx >= 0 and idx < TEAM_PALETTES.size():
		return TEAM_PALETTES[idx]
	var base := Player.team_color(id)
	var h := base.h
	return {
		"head_offsets": [0.05, 0.45, 0.85],
		"head_colors": [
			Color.from_hsv(fposmod(h - 0.07, 1.0), 0.45, 1.0),
			base,
			Color.from_hsv(fposmod(h + 0.10, 1.0), 0.95, 0.78),
		],
		"body_color": base.lerp(Color.WHITE, 0.2),
		"body_hue_min": -0.14,
		"body_hue_max": 0.14,
	}


func _make_tinted_body_material(palette: Dictionary) -> ParticleProcessMaterial:
	var mat := BODY_MATERIAL_TEMPLATE.duplicate() as ParticleProcessMaterial
	mat.color = palette["body_color"]
	mat.hue_variation_min = palette["body_hue_min"]
	mat.hue_variation_max = palette["body_hue_max"]
	return mat


func _make_tinted_head_material(palette: Dictionary) -> ParticleProcessMaterial:
	var mat := HEAD_MATERIAL_TEMPLATE.duplicate() as ParticleProcessMaterial
	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CUBIC
	var offsets := PackedFloat32Array()
	for o in palette["head_offsets"]:
		offsets.append(float(o))
	var colors := PackedColorArray()
	for c in palette["head_colors"]:
		colors.append(c)
	grad.offsets = offsets
	grad.colors = colors
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	mat.color_ramp = ramp
	return mat


func _make_tinted_hit_material(color: Color) -> ParticleProcessMaterial:
	var mat := HIT_MATERIAL_TEMPLATE.duplicate() as ParticleProcessMaterial
	mat.color = color
	return mat


## 头部判定区撞到东西：若对方处于冲刺无敌则忽略；否则上报给 Main 算分并令其死亡。
func _on_inspector_hit(victim: Node2D) -> void:
	if _is_dead or victim == self or not is_lethal():
		return
	if victim.has_method("is_invulnerable") and victim.is_invulnerable():
		return

	show_hit()
	hit_landed.emit(player_id, victim)

	if victim.has_method("die"):
		victim.die()
