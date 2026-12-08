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
## 普通冲刺收尾破绽时长，单位秒（收尾期解除无敌且降速至非致命，形成风险博弈）。
const DASH_RECOVER_DURATION: float = 0.10
## 冲刺结束后进入冷却的时长，单位秒。冷却期间不可再次冲刺，但保留完整机动手感。
const DASH_COOLDOWN_DURATION: float = 2.0

## 最低击杀速度阈值（px/s，约 39% max_speed）：常规移动需达此速度船头才进入致命态，
## 冲刺提速期间与持有暴走超频（OVERDRIVE）增益时无视此阈值。
const LETHAL_SPEED_THRESHOLD: float = 360.0
## 冲刺瞬间的速度倍率（相对 max_speed）。
const DASH_BOOST_SCALE: float = 2.0
## 金色超频冲刺（激光列车）参数：一次性无限时充能（未冲刺前常驻待发），
## 3.0x 极速、0.30s 横穿大半屏、2.4x 判定宽度；
## 冲刺期间完成击杀立刻重置充能（单颗金球最多重置 3 次，敏捷收尾 0.06s）；
## 若空冲未击杀，则立刻失去金球并承受 0.24s（撞墙 0.30s）过热破绽与常规 2.0s 冷却。
const SUPER_DASH_BOOST_SCALE: float = 3.0
const SUPER_DASH_BOOST_DURATION: float = 0.30
const SUPER_DASH_RECOVER_DURATION: float = 0.24
const SUPER_DASH_WALL_RECOVER_DURATION: float = 0.30
const SUPER_DASH_KILL_RECOVER_DURATION: float = 0.06
const SUPER_DASH_RESET_COOLDOWN: float = 0.12
const SUPER_DASH_MAX_RESETS: int = 3
const SUPER_DASH_HIT_RADIUS_SCALE: float = 2.4
const SUPER_DASH_VISUAL_SCALE: float = 1.85
## 暴走超频增益期间的常规极速与转向加速度倍率（温和提速，并无视最低击杀速度阈值）。
const OVERDRIVE_SPEED_SCALE: float = 1.22
const OVERDRIVE_ACCEL_SCALE: float = 1.50
## 冲刺收尾时的速度倍率（相对 max_speed）。
const DASH_RECOVER_SCALE: float = 0.2
## 重生短无敌保护时长（秒），防止被对手蹲守出生点秒杀。
const RESPAWN_INVULN_DURATION: float = 1.5
## 非致命弹反（低速未破防 / 撞击无敌）的法向推开速度与单目标防抖冷却。
const DEFLECT_IMPULSE_SPEED: float = 240.0
const DEFLECT_COOLDOWN: float = 0.20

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
## 全员共享的“速度达标（致命态）”纯白/电青破风粒子材质，一眼区分致命与非致命状态。
static var _shared_supersonic_material: ParticleProcessMaterial = null
## 全员共享的金色超频冲刺（激光列车）宽幅粒子光束材质。
static var _shared_super_dash_material: ParticleProcessMaterial = null

## 玩家编号：1 为 1P，2 为 2P。它决定三件事：用哪套材质、出生在左边还是右边、
## 信号里上报给 Main 的身份。读哪一组输入动作这件事归注入的输入源
## （见 HumanInput.player_id），两边都由 main.add_player 从同一个编号喂进去。
@export var player_id: int = 1

## 回答"想去哪、想不想冲刺"的输入源。由 Main 注入，实体不自己找输入。
## 没有它实体只能站着（见 InputSource 的默认回答）。
var input_source: InputSource

@onready var velocity_component: VelocityComponent = %VelocityComponent
@onready var inspector: Area2D = %Inspector
@onready var visual: Node2D = $Visual
@onready var body: GPUParticles2D = %Body
@onready var head: GPUParticles2D = %Head
@onready var supersonic_fx: GPUParticles2D = %SupersonicFx
@onready var super_dash_fx: GPUParticles2D = %SuperDashFx
@onready var hit: GPUParticles2D = %Hit
@onready var body_shape: CollisionShape2D = $CollisionShape2D
@onready var head_shape: CollisionShape2D = $Visual/Head/Inspector/CollisionShape2D

## 自己死亡时发出。Main 收到后开始给这个玩家计时复活。
signal player_die(player_id: int, at: Vector2)

## 自己撞到了某个对象。分数不由玩家决定，所以这里只上报"撞到了谁"。
signal hit_landed(player_id: int, victim: Node2D)

## 金色超频冲刺关键演出事件（"start" / "wall_hit"），供 Main 联动轻度镜头震动。
signal super_dash_event(event_type: String, at: Vector2)

var _is_dashing: bool = false
var _dash_phase: int = 0 # 0=IDLE, 1=BOOST, 2=RECOVER
var _dash_phase_left: float = 0.0
var _is_super_dashing: bool = false
var _super_dash_got_kill: bool = false
var _super_dash_resets_left: int = 0
var _dash_dir: Vector2 = Vector2.UP
var _is_dead: bool = false
## 冲刺剩余冷却时间（秒），走物理帧递减以保证同 seed 确定性。
var _dash_cooldown_left: float = 0.0
var _dash_cooldown_total: float = DASH_COOLDOWN_DURATION
## 当前持有的所有增益（buff_type -> {"left": float, "duration": float}），支持同时叠加多种增益。
var _active_buffs: Dictionary = {}
var _buff_visual_time: float = 0.0
## 重生保护剩余无敌秒数（仅重生时赋予，走物理帧递减）。
var _respawn_invuln_left: float = 0.0
## 碰撞箱基准半径（供扫掠判定与金色冲刺动态缩放共用）。
var _base_head_hit_radius: float = AI_HEAD_HIT_RADIUS
var _base_body_hurt_radius: float = AI_BODY_HURT_RADIUS
## 单目标弹反冷却（victim instance_id -> 剩余秒数），防连续帧重复弹反。
var _deflect_cooldowns: Dictionary = {}
var _was_drawing_overlay: bool = false
## 速度达标破风粒子的平滑燃起强度（0..1），避免刚越过速度阈值时瞬间满喷显得突兀。
var _supersonic_intensity: float = 0.0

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
	_base_body_hurt_radius = HUMAN_BODY_HURT_RADIUS if is_human else AI_BODY_HURT_RADIUS
	_base_head_hit_radius = HUMAN_HEAD_HIT_RADIUS if is_human else AI_HEAD_HIT_RADIUS
	if body_shape.shape is CircleShape2D:
		var bs := body_shape.shape.duplicate() as CircleShape2D
		bs.radius = _base_body_hurt_radius
		body_shape.shape = bs
	if head_shape.shape is CircleShape2D:
		var hs := head_shape.shape.duplicate() as CircleShape2D
		hs.radius = _base_head_hit_radius
		head_shape.shape = hs


## 同步冲刺体型膨胀：金色列车冲刺期间同步放大视觉与船头判定半径。
func _set_super_dash_scale(active: bool) -> void:
	visual.scale = Vector2.ONE * (SUPER_DASH_VISUAL_SCALE if active else 1.0)
	if head_shape.shape is CircleShape2D:
		(head_shape.shape as CircleShape2D).radius = get_effective_head_radius()


func get_effective_head_radius() -> float:
	if _is_super_dashing and _dash_phase == 1:
		return _base_head_hit_radius * SUPER_DASH_HIT_RADIUS_SCALE
	return _base_head_hit_radius


func get_body_hurt_radius() -> float:
	return _base_body_hurt_radius


func _physics_process(delta: float) -> void:
	if _is_dead:
		return

	_buff_visual_time += delta

	if _dash_cooldown_left > 0.0 and not _is_dashing:
		_dash_cooldown_left = maxf(_dash_cooldown_left - delta, 0.0)

	if _respawn_invuln_left > 0.0:
		_respawn_invuln_left = maxf(_respawn_invuln_left - delta, 0.0)

	if not _deflect_cooldowns.is_empty():
		var expired_deflects: Array[int] = []
		for vid in _deflect_cooldowns.keys():
			var rem := float(_deflect_cooldowns[vid]) - delta
			if rem <= 0.0:
				expired_deflects.append(int(vid))
			else:
				_deflect_cooldowns[vid] = rem
		for vid in expired_deflects:
			_deflect_cooldowns.erase(vid)

	if not _active_buffs.is_empty():
		var expired: Array[int] = []
		for btype in _active_buffs.keys():
			# 金球为一次性无限时充能：只要尚未冲刺发射就永久常驻（直至冲刺消耗或死亡）
			if int(btype) == Powerup.Type.SUPER_DASH:
				continue
			var entry: Dictionary = _active_buffs[btype]
			entry["left"] = maxf(float(entry["left"]) - delta, 0.0)
			if float(entry["left"]) <= 0.0:
				expired.append(int(btype))
		for btype in expired:
			_active_buffs.erase(btype)

	# 冲刺判定轮询输入契约。wants_dash() 是一次性回答，且必须放在移动推进之前消费。
	if input_source.wants_dash():
		dash(_dash_direction())

	var prev_head_pos := head.global_position

	if _is_dashing:
		velocity_component.move(self)
		_update_head_transform()
		_check_swept_player_contacts(prev_head_pos, head.global_position)
		if _is_dead:
			return
		_advance_dash_phase(delta)
	else:
		var has_overdrive := has_buff(Powerup.Type.OVERDRIVE)
		var accel_scale := OVERDRIVE_ACCEL_SCALE if has_overdrive else 1.0
		var speed_scale := OVERDRIVE_SPEED_SCALE if has_overdrive else 1.0
		velocity_component.accelerate_in_direction(
				input_source.get_movement_direction(), delta, accel_scale, speed_scale)
		velocity_component.move(self)
		_update_head_transform()
		_check_swept_player_contacts(prev_head_pos, head.global_position)
		if _is_dead:
			return
		# 记录朝向。加下限以忽略刹停残余微小速度的抖动。
		if velocity.length() > 1.0:
			_last_facing = velocity.normalized()

	_update_combat_visuals(delta)
	var needs_overlay := _respawn_invuln_left > 0.0 or not _active_buffs.is_empty()
	if needs_overlay or _was_drawing_overlay:
		queue_redraw()
	_was_drawing_overlay = needs_overlay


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


## 沿 direction 冲刺：物理帧状态机驱动（BOOST → RECOVER → 冷却），
## 彻底消除旧版重复 move() 瞬移，并支持金色超频冲刺撞墙提前急停。
func dash(direction: Vector2) -> void:
	if _is_dashing or _is_dead or _dash_cooldown_left > 0.0:
		return

	var dir := direction.normalized() if direction.length_squared() > 0.0001 else _last_facing
	_is_dashing = true
	_dash_phase = 1
	_dash_dir = dir
	_last_facing = dir
	_is_super_dashing = has_buff(Powerup.Type.SUPER_DASH)

	var boost_scale := SUPER_DASH_BOOST_SCALE if _is_super_dashing else DASH_BOOST_SCALE
	_dash_phase_left = SUPER_DASH_BOOST_DURATION if _is_super_dashing else DASH_BOOST_DURATION
	velocity_component.velocity = dir * velocity_component.max_speed * boost_scale
	_update_head_transform()

	if _is_super_dashing:
		# 一次性消费金球：发射瞬间消耗，仅在冲刺期内击杀对手时重置返还
		_super_dash_got_kill = false
		_active_buffs.erase(Powerup.Type.SUPER_DASH)
		queue_redraw()
		_set_super_dash_scale(true)
		super_dash_event.emit("start", global_position)


## 推进物理帧冲刺状态机：处理金色列车撞墙提前急停、过热收尾破绽与击杀重置冷却。
func _advance_dash_phase(delta: float) -> void:
	if _dash_phase == 1 and _is_super_dashing:
		for i in range(get_slide_collision_count()):
			var col := get_slide_collision(i)
			if col != null and col.get_normal().dot(_dash_dir) < -0.25:
				_end_dash_boost(true, col.get_position(), col.get_normal())
				return

	_dash_phase_left -= delta
	if _dash_phase == 1 and _dash_phase_left <= 0.0:
		_end_dash_boost(false, Vector2.ZERO, Vector2.ZERO)
	elif _dash_phase == 2 and _dash_phase_left <= 0.0:
		var got_reset := _is_super_dashing and _super_dash_got_kill and has_buff(Powerup.Type.SUPER_DASH)
		_is_dashing = false
		_dash_phase = 0
		_is_super_dashing = false
		_super_dash_got_kill = false
		# 冲刺击杀触发重置时进入 0.12s 敏捷连斩间隔；空冲或普通冲刺走常规 2.0s 冷却
		_dash_cooldown_total = SUPER_DASH_RESET_COOLDOWN if got_reset else DASH_COOLDOWN_DURATION
		_dash_cooldown_left = _dash_cooldown_total


func _end_dash_boost(hit_wall: bool, wall_pos: Vector2, wall_normal: Vector2) -> void:
	var recover_dur := DASH_RECOVER_DURATION
	if _is_super_dashing:
		if _super_dash_got_kill:
			recover_dur = SUPER_DASH_KILL_RECOVER_DURATION
		else:
			recover_dur = SUPER_DASH_WALL_RECOVER_DURATION if hit_wall else SUPER_DASH_RECOVER_DURATION
		if hit_wall:
			CombatFx.spawn_wall_burst(get_parent(), wall_pos, wall_normal)
			super_dash_event.emit("wall_hit", wall_pos)
		_set_super_dash_scale(false)

	_dash_phase = 2
	_dash_phase_left = recover_dur
	var recover_dir := velocity.normalized() if velocity.length_squared() > 1.0 else _dash_dir
	velocity_component.velocity = recover_dir * velocity_component.max_speed * DASH_RECOVER_SCALE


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


## 船头当前是否具备击杀判定：
## - 冲刺提速期（BOOST）强制致命；收尾破绽期（RECOVER）降速解除强制致命；
## - 持有粉球暴走超频（OVERDRIVE）时无视最低速度阈值，全程致命；
## - 常规滑行需速度达到 LETHAL_SPEED_THRESHOLD（360 px/s）以上才进入致命态。
func is_lethal() -> bool:
	if _is_dead:
		return false
	if (_is_dashing and _dash_phase == 1) or has_buff(Powerup.Type.OVERDRIVE):
		return true
	return velocity.length() >= LETHAL_SPEED_THRESHOLD


## 当前是否处于无敌状态：仅冲刺提速期（BOOST）、持有护盾增益或重生保护期免疫撞击；
## 冲刺收尾阶段（RECOVER）解除无敌，成为可被对手抓住反杀的过热破绽。
func is_invulnerable() -> bool:
	return (_is_dashing and _dash_phase == 1) or has_buff(Powerup.Type.SHIELD) or _respawn_invuln_left > 0.0


## 是否正处于冲刺提速段（供 RL 准确识别本次是否触发了冲刺，不受护盾/重生无敌干扰）。
func is_dashing_boost() -> bool:
	return _is_dashing and _dash_phase == 1


## 当前冲刺是否正在执行金色激光列车冲刺（含其能量已耗尽的最后一发）。
func is_super_dashing() -> bool:
	return _is_dashing and _is_super_dashing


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
		_super_dash_resets_left = SUPER_DASH_MAX_RESETS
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


## 同心多层光环展示所有同时持有的增益与重生保护无敌环（速度达标与激光冲刺均由 GPU 粒子呈现）。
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


## 通过 GPU 粒子密度（amount_ratio）、流速（speed_scale）与共享音爆粒子表现战斗状态：
## - 船身（Body）/ 船头（Head）：表达冲刺冷却与冲刺爆发；
## - 共享破风粒子（SupersonicFx）：通过 emitting 开关 + 平滑渐入密度实现自然燃起与飘散，绝不突兀显隐。
func _update_combat_visuals(delta: float = 0.0) -> void:
	if _is_dashing and _dash_phase == 1:
		body.amount_ratio = 1.0
		body.speed_scale = 2.8 if _is_super_dashing else 2.0
		head.amount_ratio = 1.0
		head.speed_scale = 3.2 if _is_super_dashing else 2.5
	elif _is_dashing and _dash_phase == 2:
		# 收尾过热破绽期：粒子明显稀疏缓慢，直观提示对手此时无护体、可反杀
		body.amount_ratio = 0.18
		body.speed_scale = 0.28
		head.amount_ratio = 0.15
		head.speed_scale = 0.25
	elif _dash_cooldown_left > 0.0:
		var progress := 1.0 - clampf(_dash_cooldown_left / maxf(_dash_cooldown_total, 0.01), 0.0, 1.0)
		body.amount_ratio = lerpf(0.25, 0.85, progress)
		body.speed_scale = lerpf(0.35, 0.85, progress)
		head.amount_ratio = 0.22
		head.speed_scale = 0.35
	else:
		body.amount_ratio = 1.0
		body.speed_scale = 1.0
		head.amount_ratio = 0.75
		head.speed_scale = 1.0

	if is_instance_valid(super_dash_fx):
		super_dash_fx.emitting = _is_super_dashing and _dash_phase == 1

	if is_instance_valid(supersonic_fx):
		var lethal := is_lethal() and not (_is_super_dashing and _dash_phase == 1)
		var has_overdrive := has_buff(Powerup.Type.OVERDRIVE)
		var base_col := Color(1.0, 0.68, 0.94, 1.0) if has_overdrive else Color.WHITE
		# 保持 amount_ratio 恒为 1.0（绝不在运行中压低它去截断场上正在飘散的旧粒子）：
		# - 达标时打开 emitting，并用平滑淡入的透明度与流速渐燃；
		# - 离开阈值时仅关闭 emitting（不改透明度、不截断），让已发射粒子完整走完 0.48s 尾迹自然消散。
		supersonic_fx.amount_ratio = 1.0
		if lethal:
			var target_speed := 1.80
			if not _is_dashing:
				if has_overdrive:
					target_speed = 1.30
				else:
					var speed_t := clampf((velocity.length() - LETHAL_SPEED_THRESHOLD) / 740.0, 0.0, 1.0)
					target_speed = lerpf(0.90, 1.50, speed_t)
			var blend := 1.0 - exp(-7.0 * maxf(delta, 0.016))
			_supersonic_intensity = lerpf(_supersonic_intensity, 1.0, blend)
			supersonic_fx.speed_scale = target_speed
			base_col.a = _supersonic_intensity
			supersonic_fx.modulate = base_col
			if not supersonic_fx.emitting:
				supersonic_fx.emitting = true
		else:
			if supersonic_fx.emitting:
				supersonic_fx.emitting = false
			# 仅在未发射且尾流自然消散后缓慢回落，避免中途瞬间闪暗或再次点燃时截断旧粒子
			var decay := 1.0 - exp(-3.5 * maxf(delta, 0.016))
			_supersonic_intensity = lerpf(_supersonic_intensity, 0.0, decay)
			base_col.a = maxf(_supersonic_intensity, 0.25)
			supersonic_fx.modulate = base_col


## 进入死亡流程。幂等：已死或处于无敌期（冲刺/护盾/重生）时直接忽略。
func die() -> void:
	if _is_dead or is_invulnerable():
		return
	_is_dead = true
	_is_dashing = false
	_dash_phase = 0
	_is_super_dashing = false
	_super_dash_got_kill = false
	_super_dash_resets_left = 0
	_set_super_dash_scale(false)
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
	if is_instance_valid(supersonic_fx):
		supersonic_fx.emitting = false
	if is_instance_valid(super_dash_fx):
		super_dash_fx.emitting = false

	player_die.emit(player_id, global_position)

	# 死亡慢放由 Main 统一接管防并发；尸体自身按物理相位保留 0.4 秒后释放（暂停时冻结）。
	await get_tree().create_timer(0.4, false, true).timeout
	if is_instance_valid(self):
		queue_free()


## 按队伍挂上对应颜色的粒子材质，并为速度达标与金色列车冲刺绑定全员共享粒子材质。
func _apply_team_materials() -> void:
	var shift := Player.hue_shift_for_player(player_id)
	body.process_material = Player.create_body_material(shift)
	head.process_material = Player.create_head_material(shift)
	hit.process_material = Player.create_hit_material(shift)
	if is_instance_valid(supersonic_fx):
		supersonic_fx.process_material = Player.get_shared_supersonic_material()
	if is_instance_valid(super_dash_fx):
		super_dash_fx.process_material = Player.get_shared_super_dash_material()


## 全员共享的“速度达标（致命态）”破风流光粒子材质（无 trail_enabled，WebGL2 兼容）。
static func get_shared_supersonic_material() -> ParticleProcessMaterial:
	if _shared_supersonic_material != null:
		return _shared_supersonic_material
	var mat := ParticleProcessMaterial.new()
	mat.particle_flag_disable_z = true
	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	mat.emission_ring_radius = 12.0
	mat.emission_ring_inner_radius = 6.0
	mat.emission_ring_height = 0.0
	mat.direction = Vector3(0.0, 1.0, 0.0)
	mat.spread = 15.0
	mat.initial_velocity_min = 240.0
	mat.initial_velocity_max = 390.0
	mat.radial_accel_min = -42.0
	mat.radial_accel_max = -18.0
	mat.damping_min = 120.0
	mat.damping_max = 220.0
	mat.gravity = Vector3.ZERO
	mat.angle_min = -180.0
	mat.angle_max = 180.0
	mat.scale_min = 4.5
	mat.scale_max = 8.5
	mat.color = Color.WHITE

	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.0))
	scale_curve.add_point(Vector2(0.18, 1.0))
	scale_curve.add_point(Vector2(0.65, 0.55))
	scale_curve.add_point(Vector2(1.0, 0.0))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve
	mat.scale_curve = scale_tex

	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CUBIC
	grad.offsets = PackedFloat32Array([0.0, 0.14, 0.42, 0.74, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 0.0),
		Color(1.0, 1.0, 1.0, 1.0),
		Color(0.82, 0.97, 1.0, 0.92),
		Color(0.38, 0.80, 1.0, 0.48),
		Color(0.20, 0.55, 1.0, 0.0),
	])
	var ramp_tex := GradientTexture1D.new()
	ramp_tex.gradient = grad
	mat.color_ramp = ramp_tex

	_shared_supersonic_material = mat
	return _shared_supersonic_material


## 全员共享的金色超频冲刺（激光列车）宽幅高能粒子光束材质。
static func get_shared_super_dash_material() -> ParticleProcessMaterial:
	if _shared_super_dash_material != null:
		return _shared_super_dash_material
	var mat := ParticleProcessMaterial.new()
	mat.particle_flag_disable_z = true
	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mat.emission_box_extents = Vector3(22.0, 10.0, 0.0)
	mat.direction = Vector3(0.0, 1.0, 0.0)
	mat.spread = 12.0
	mat.initial_velocity_min = 70.0
	mat.initial_velocity_max = 190.0
	mat.damping_min = 140.0
	mat.damping_max = 260.0
	mat.gravity = Vector3.ZERO
	mat.angle_min = -180.0
	mat.angle_max = 180.0
	mat.scale_min = 9.0
	mat.scale_max = 18.0
	mat.color = Color.WHITE

	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.65))
	scale_curve.add_point(Vector2(0.18, 1.0))
	scale_curve.add_point(Vector2(0.70, 0.62))
	scale_curve.add_point(Vector2(1.0, 0.0))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve
	mat.scale_curve = scale_tex

	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CUBIC
	grad.offsets = PackedFloat32Array([0.0, 0.25, 0.62, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 0.94, 1.0),
		Color(1.0, 0.88, 0.30, 0.98),
		Color(1.0, 0.56, 0.08, 0.68),
		Color(0.95, 0.28, 0.02, 0.0),
	])
	var ramp_tex := GradientTexture1D.new()
	ramp_tex.gradient = grad
	mat.color_ramp = ramp_tex

	_shared_super_dash_material = mat
	return _shared_super_dash_material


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


## 连续路径扫掠判定（Swept Capsule）：沿本物理帧船头轨迹 prev_head → curr_head
## 检测是否扫过任何存活对手的身体圆，彻底消除高速 Dash / 迎面对冲 / 金色激光穿模。
func _check_swept_player_contacts(prev_head_pos: Vector2, curr_head_pos: Vector2) -> void:
	var container := get_parent()
	if container == null:
		return
	var my_head_r := get_effective_head_radius()
	for sibling in container.get_children():
		if sibling == self or not (sibling is Player):
			continue
		var other := sibling as Player
		if other.is_dead():
			continue
		var combined_r := my_head_r + other.get_body_hurt_radius()
		var closest := Geometry2D.get_closest_point_to_segment(
				other.global_position, prev_head_pos, curr_head_pos)
		if closest.distance_squared_to(other.global_position) <= combined_r * combined_r:
			_resolve_player_contact(other, closest)
			if _is_dead:
				return


## 统一结算船头与另一名玩家的接触：
## - 我方致命且对方非无敌 → 击杀；
## - 否则（我方未达速未破防，或对方处于护盾/冲刺/重生无敌）→ 非致命弹反火花 + 法向轻推。
func _resolve_player_contact(victim: Player, contact_pos: Vector2) -> void:
	if _is_dead or victim == self or victim.is_dead():
		return

	var victim_invuln := victim.is_invulnerable()
	if is_lethal() and not victim_invuln:
		# 一闪连斩：超级激光提速期间击杀对手，在重置次数上限内立刻返还金球（单发多杀去重）
		if _is_super_dashing and _dash_phase == 1 and not _super_dash_got_kill:
			_super_dash_got_kill = true
			if _super_dash_resets_left > 0:
				_super_dash_resets_left -= 1
				_active_buffs[Powerup.Type.SUPER_DASH] = {
					"left": 1.0,
					"duration": 1.0,
				}
				CombatFx.spawn_reset_ring(get_parent(), global_position)
				queue_redraw()
		show_hit()
		hit_landed.emit(player_id, victim)
		victim.die()
		return

	var vid := victim.get_instance_id()
	if _deflect_cooldowns.has(vid):
		return
	_deflect_cooldowns[vid] = DEFLECT_COOLDOWN

	var away := global_position - victim.global_position
	var normal := away.normalized() if away.length_squared() > 0.001 else -_last_facing
	CombatFx.spawn_deflect(get_parent(), contact_pos, normal, victim_invuln)

	# 非致命闷撞：将未破防的己方轻柔弹开（不干扰冲刺中的自身或冲刺中的对手）
	if not _is_dashing:
		velocity_component.velocity = velocity_component.velocity + normal * DEFLECT_IMPULSE_SPEED
	if not victim._is_dashing:
		victim.velocity_component.velocity = victim.velocity_component.velocity - normal * (DEFLECT_IMPULSE_SPEED * 0.35)


## 头部判定区撞到东西（保留给静态靶 enemy.tscn，以及作为 Player 接触的兜底入口）。
func _on_inspector_hit(victim: Node2D) -> void:
	if _is_dead or victim == self:
		return
	if victim is Player:
		_resolve_player_contact(victim as Player, head.global_position)
		return
	if not is_lethal():
		return
	if victim.has_method("is_invulnerable") and victim.is_invulnerable():
		return

	show_hit()
	hit_landed.emit(player_id, victim)

	if victim.has_method("die"):
		victim.die()
