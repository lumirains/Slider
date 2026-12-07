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
const HEAD_ORBIT_RADIUS: float = 36.0
## 街机宽容判定：人类玩家船头判定区略大、船身受击区略小；AI 之间保持对称。
const HUMAN_HEAD_HIT_RADIUS: float = 14.0
const HUMAN_BODY_HURT_RADIUS: float = 5.5
const AI_HEAD_HIT_RADIUS: float = 11.5
const AI_BODY_HURT_RADIUS: float = 8.0

## 冲刺提速阶段的时长，单位秒。
const DASH_BOOST_DURATION: float = 0.12
## 冲刺收尾阶段的时长，单位秒。
const DASH_RECOVER_DURATION: float = 0.08
## 冲刺结束后进入冷却的时长，单位秒。冷却期间不可再次冲刺，但保留完整机动手感。
const DASH_COOLDOWN_DURATION: float = 2.0

## 冲刺瞬间的速度倍率（相对 max_speed）。
const DASH_BOOST_SCALE: float = 2.0
## 超频冲刺增益期间的冲刺速度倍率与冷却时长。
const SUPER_DASH_BOOST_SCALE: float = 2.5
const SUPER_DASH_COOLDOWN_DURATION: float = 0.55
## 暴走超频增益期间的常规极速与转向加速度倍率（温和提速，保持可控手感）。
const OVERDRIVE_SPEED_SCALE: float = 1.22
const OVERDRIVE_ACCEL_SCALE: float = 1.50
## 冲刺收尾时的速度倍率（相对 max_speed）。
const DASH_RECOVER_SCALE: float = 0.2
## 重生短无敌保护时长（秒），防止被对手蹲守出生点秒杀。
const RESPAWN_INVULN_DURATION: float = 1.5

## 粒子材质母版：所有队伍（1P/2P/3P+）统一以 1P 的手调 .tres 为母版，
## 按黄金比例色轮（0.61803398875）做整体色相旋转（Hue-Shift）：
## - 1P（偏移 0.0）完整保留原版烈焰红橙金；
## - 2P+ 自动继承原版 Cubic 渐变冷暖跨度、纯白高光与宽色相流光尾迹，且任意人数永不撞色。
const BODY_MATERIAL_TEMPLATE := preload("res://scene/player/materials/body1.tres")
const HEAD_MATERIAL_TEMPLATE := preload("res://scene/player/materials/head1.tres")
const HIT_MATERIAL_TEMPLATE := preload("res://scene/player/materials/hit1.tres")
## 黄金比例共轭角：每新增一只船的色相都与前面所有船保持最大视觉分离。
const GOLDEN_HUE_STEP: float = 0.61803398875
## 1P 母版基准主色（用于按同一色相偏移推导所有队伍的 UI/信标颜色）。
const BASE_TEAM_COLOR := Color(1.0, 0.18, 0.196, 1.0)
## Option 界面可选的玩家（1P）主色预设：每项为相对 1P 母版的色相偏移（0.0..1.0）。
const COLOR_PRESET_SHIFTS: Array[float] = [0.0, 0.06, 0.13, 0.34, 0.50, 0.61, 0.76, 0.88]
const SETTINGS_PATH := "user://settings.cfg"

## 玩家（1P）当前选定的色相偏移；所有 AI 仍在其基础上按黄金角错开，永不撞色。
static var player1_hue_shift: float = 0.0
static var _settings_loaded: bool = false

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
@onready var body_shape: CollisionShape2D = $CollisionShape2D
@onready var head_shape: CollisionShape2D = $Visual/Head/Inspector/CollisionShape2D

## 自己死亡时发出。Main 收到后开始给这个玩家计时复活。
signal player_die(player_id: int, at: Vector2)

## 自己撞到了某个对象。分数不由玩家决定，所以这里只上报"撞到了谁"。
signal hit_landed(player_id: int, victim: Node2D)

var _is_dashing: bool = false
var _is_dead: bool = false
## 冲刺剩余冷却时间（秒），走物理帧递减以保证同 seed 确定性。
var _dash_cooldown_left: float = 0.0
var _dash_cooldown_total: float = DASH_COOLDOWN_DURATION
## 当前持有的所有增益（buff_type -> {"left": float, "duration": float}），支持同时叠加多种增益。
var _active_buffs: Dictionary = {}
var _buff_visual_time: float = 0.0
## 重生保护剩余无敌秒数（仅重生时赋予，走物理帧递减）。
var _respawn_invuln_left: float = 0.0

# 最后一次真正移动的方向。冲刺取方向时如果速度为零、也没按方向键，就用它，
# 否则"站着按冲刺"会静默失败。初值朝上，与头部初始朝向一致。
var _last_facing: Vector2 = Vector2.UP


func _ready() -> void:
	assert(input_source != null, "Player 没有输入源：由 main.gd 的 add_player 注入（见 InputSource 契约）")
	_apply_hitbox_tuning()
	_apply_team_materials()
	_update_combat_visuals()

	inspector.hit.connect(_on_inspector_hit)


## 按操控身份微调碰撞箱：为人类玩家提供温和的街机宽容判定，AI 之间保持完全对称。
func _apply_hitbox_tuning() -> void:
	var is_human := input_source is HumanInput
	if body_shape.shape is CircleShape2D:
		var bs := body_shape.shape.duplicate() as CircleShape2D
		bs.radius = HUMAN_BODY_HURT_RADIUS if is_human else AI_BODY_HURT_RADIUS
		body_shape.shape = bs
	if head_shape.shape is CircleShape2D:
		var hs := head_shape.shape.duplicate() as CircleShape2D
		hs.radius = HUMAN_HEAD_HIT_RADIUS if is_human else AI_HEAD_HIT_RADIUS
		head_shape.shape = hs


func _physics_process(delta: float) -> void:
	if _is_dead:
		return

	if _dash_cooldown_left > 0.0 and not _is_dashing:
		_dash_cooldown_left = maxf(_dash_cooldown_left - delta, 0.0)

	if _respawn_invuln_left > 0.0:
		_respawn_invuln_left = maxf(_respawn_invuln_left - delta, 0.0)
		_buff_visual_time += delta
		queue_redraw()

	if not _active_buffs.is_empty():
		_buff_visual_time += delta
		var expired: Array[int] = []
		for btype in _active_buffs.keys():
			var entry: Dictionary = _active_buffs[btype]
			entry["left"] = maxf(float(entry["left"]) - delta, 0.0)
			if float(entry["left"]) <= 0.0:
				expired.append(int(btype))
		for btype in expired:
			_active_buffs.erase(btype)
		queue_redraw()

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

	var has_overdrive := has_buff(Powerup.Type.OVERDRIVE)
	var accel_scale := OVERDRIVE_ACCEL_SCALE if has_overdrive else 1.0
	var speed_scale := OVERDRIVE_SPEED_SCALE if has_overdrive else 1.0
	velocity_component.accelerate_in_direction(
			input_source.get_movement_direction(), delta, accel_scale, speed_scale)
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
	var boost_scale := SUPER_DASH_BOOST_SCALE if has_buff(Powerup.Type.SUPER_DASH) else DASH_BOOST_SCALE
	velocity_component.velocity = direction * velocity_component.max_speed * boost_scale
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
	_dash_cooldown_total = SUPER_DASH_COOLDOWN_DURATION if has_buff(Powerup.Type.SUPER_DASH) else DASH_COOLDOWN_DURATION
	_dash_cooldown_left = _dash_cooldown_total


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


## 当前是否处于无敌状态：冲刺期间、持有护盾增益或处于重生保护期时免疫撞击伤害。
func is_invulnerable() -> bool:
	return _is_dashing or has_buff(Powerup.Type.SHIELD) or _respawn_invuln_left > 0.0


## 赋予重生短无敌保护（由 Main 在玩家复活重建时调用，开局首轮不触发）。
func grant_respawn_invulnerability(duration: float = RESPAWN_INVULN_DURATION) -> void:
	if _is_dead:
		return
	_respawn_invuln_left = maxf(_respawn_invuln_left, duration)
	queue_redraw()


## 施加场地增益球效果（支持多种增益同时叠加；同名增益刷新时长；超频冲刺立即清空当前冷却）。
func apply_buff(buff_type: int, duration: float) -> void:
	if _is_dead or buff_type == Powerup.Type.NONE:
		return
	var dur := maxf(duration, 0.1)
	_active_buffs[buff_type] = {"left": dur, "duration": dur}
	if buff_type == Powerup.Type.SUPER_DASH:
		_dash_cooldown_left = 0.0
	queue_redraw()


func has_buff(buff_type: int) -> bool:
	return not _is_dead and _active_buffs.has(buff_type)


func get_buff_mask() -> int:
	if _is_dead or _active_buffs.is_empty():
		return 0
	var mask := 0
	for btype in _active_buffs.keys():
		mask |= Powerup.bit_for(int(btype))
	return mask


func get_buff_ratio(buff_type: int) -> float:
	if _is_dead or not _active_buffs.has(buff_type):
		return 0.0
	var entry: Dictionary = _active_buffs[buff_type]
	return clampf(float(entry["left"]) / maxf(float(entry["duration"]), 0.01), 0.0, 1.0)


func get_dash_cooldown_ratio() -> float:
	if _dash_cooldown_left <= 0.0:
		return 0.0
	return clampf(_dash_cooldown_left / maxf(_dash_cooldown_total, 0.01), 0.0, 1.0)


## 同心多层光环展示所有同时持有的增益与重生保护无敌环。
func _draw() -> void:
	if _is_dead:
		return
	if _respawn_invuln_left > 0.0:
		var ratio := clampf(_respawn_invuln_left / RESPAWN_INVULN_DURATION, 0.0, 1.0)
		var blink := 0.55 + 0.45 * sin(_buff_visual_time * 18.0)
		var ring_col := Color(0.88, 0.96, 1.0, 0.85 * blink)
		draw_arc(Vector2.ZERO, 22.0, -PI * 0.5, -PI * 0.5 + TAU * ratio, 28, ring_col, 2.0, true)
	if _active_buffs.is_empty():
		return
	var pulse := 0.85 + 0.15 * sin(_buff_visual_time * 8.0)
	var ring_idx := 0
	for btype in [Powerup.Type.SUPER_DASH, Powerup.Type.SHIELD, Powerup.Type.OVERDRIVE]:
		if not _active_buffs.has(btype):
			continue
		var col := Powerup.color_for(btype)
		var ratio := get_buff_ratio(btype)
		var radius := 26.0 + float(ring_idx) * 6.5
		var arc_col := col.lerp(Color.WHITE, 0.30)
		arc_col.a = 0.88 * pulse
		draw_arc(Vector2.ZERO, radius, -PI * 0.5, -PI * 0.5 + TAU * ratio, 32, arc_col, 2.2, true)
		if btype == Powerup.Type.SHIELD:
			var fill := col
			fill.a = 0.13 * pulse
			draw_circle(Vector2.ZERO, radius - 2.0, fill)
		ring_idx += 1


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


## 进入死亡流程。幂等：已死或处于无敌期（冲刺/护盾）时直接忽略。
func die() -> void:
	if _is_dead or is_invulnerable():
		return
	_is_dead = true
	_active_buffs.clear()
	_respawn_invuln_left = 0.0
	queue_redraw()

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


## 按队伍挂上对应颜色的粒子材质：
## 全部队伍统一基于 1P 手调母版做黄金比例色相旋转（偏移为 0 时直接复用原版母版）。
func _apply_team_materials() -> void:
	var shift := Player.hue_shift_for_player(player_id)
	body.process_material = Player.create_body_material(shift)
	head.process_material = Player.create_head_material(shift)
	hit.process_material = Player.create_hit_material(shift)


## 读取本地保存的玩家色相偏移（仅首次访问时加载）。
static func _ensure_settings_loaded() -> void:
	if _settings_loaded:
		return
	_settings_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		player1_hue_shift = fposmod(float(cfg.get_value("player", "hue_shift", 0.0)), 1.0)


## 设置并持久化玩家（1P）的色相偏移。
static func set_player1_hue_shift(shift: float) -> void:
	_settings_loaded = true
	player1_hue_shift = fposmod(shift, 1.0)
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("player", "hue_shift", player1_hue_shift)
	cfg.save(SETTINGS_PATH)


## 获取当前玩家（1P）的色相偏移。
static func get_player1_hue_shift() -> float:
	_ensure_settings_loaded()
	return player1_hue_shift


## 按任意色相偏移计算对应的代表色（用于 Option 色块预览与队伍主色推导）。
static func color_for_hue_shift(shift: float) -> Color:
	return Color.from_hsv(fposmod(BASE_TEAM_COLOR.h + shift, 1.0), BASE_TEAM_COLOR.s, BASE_TEAM_COLOR.v, 1.0)


## 按玩家编号返回色相偏移（1P = 玩家自选色，2P+ 按黄金角均匀打散整个色轮）。
static func hue_shift_for_player(id: int) -> float:
	_ensure_settings_loaded()
	return fposmod(player1_hue_shift + float(maxi(id - 1, 0)) * GOLDEN_HUE_STEP, 1.0)


## 按玩家编号返回队伍主色（与粒子 Hue-Shift 严格同步），供拔河条、信标与 HUD 共用。
static func team_color(id: int) -> Color:
	return color_for_hue_shift(Player.hue_shift_for_player(id))


## 生成指定色相偏移的船身粒子材质（供对局与 Option 动态演示共用）。
static func create_body_material(hue_shift: float) -> ParticleProcessMaterial:
	if is_zero_approx(fposmod(hue_shift, 1.0)):
		return BODY_MATERIAL_TEMPLATE
	return _hue_shift_body_material(BODY_MATERIAL_TEMPLATE, hue_shift)


## 生成指定色相偏移的船头粒子材质（供对局与 Option 动态演示共用）。
static func create_head_material(hue_shift: float) -> ParticleProcessMaterial:
	if is_zero_approx(fposmod(hue_shift, 1.0)):
		return HEAD_MATERIAL_TEMPLATE
	return _hue_shift_ramp_material(HEAD_MATERIAL_TEMPLATE, hue_shift)


## 生成指定色相偏移的命中爆裂粒子材质。
static func create_hit_material(hue_shift: float) -> ParticleProcessMaterial:
	if is_zero_approx(fposmod(hue_shift, 1.0)):
		return HIT_MATERIAL_TEMPLATE
	return _hue_shift_ramp_material(HIT_MATERIAL_TEMPLATE, hue_shift)


## 对船身母版做整体色相平移：保留原版宽色相漂移范围的跨度，仅整体旋转到目标色域。
static func _hue_shift_body_material(template: ParticleProcessMaterial, hue_shift: float) -> ParticleProcessMaterial:
	var mat := template.duplicate() as ParticleProcessMaterial
	var span := template.hue_variation_max - template.hue_variation_min
	var center := fposmod((template.hue_variation_min + template.hue_variation_max) * 0.5 + hue_shift, 1.0)
	if center > 0.5:
		center -= 1.0
	mat.hue_variation_min = clampf(center - span * 0.5, -1.0, 1.0)
	mat.hue_variation_max = clampf(center + span * 0.5, -1.0, 1.0)
	return mat


## 对带 color_ramp 的母版（Head / Hit）做色相整体旋转：
## 保留每个色标的原始饱和度 S、明度 V 与 Cubic 插值，只旋转色相 H，原汁原味复刻手调渐变质感。
static func _hue_shift_ramp_material(template: ParticleProcessMaterial, hue_shift: float) -> ParticleProcessMaterial:
	var mat := template.duplicate() as ParticleProcessMaterial
	mat.color = Color.WHITE
	if template.color_ramp is GradientTexture1D:
		var src_tex := template.color_ramp as GradientTexture1D
		if src_tex.gradient != null:
			var src_grad := src_tex.gradient
			var new_grad := Gradient.new()
			new_grad.interpolation_mode = src_grad.interpolation_mode
			new_grad.offsets = src_grad.offsets.duplicate()
			var shifted_colors := PackedColorArray()
			for c in src_grad.colors:
				if c.s < 0.02:
					# 纯白/中性灰高光点保持原样，不染色。
					shifted_colors.append(c)
				else:
					shifted_colors.append(Color.from_hsv(fposmod(c.h + hue_shift, 1.0), c.s, c.v, c.a))
			new_grad.colors = shifted_colors
			var new_tex := GradientTexture1D.new()
			new_tex.gradient = new_grad
			mat.color_ramp = new_tex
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
