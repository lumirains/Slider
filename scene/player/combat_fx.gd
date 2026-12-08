## 轻量世界坐标战斗特效（闪光环 _draw() + 全员共享材质 one_shot GPUParticles2D）：
## - DEFLECT：低速未破防（冷白）或撞击无敌目标（电青）时的冲击波闪光环 + 爆裂 GPU 火花
## - WALL_BURST：金色超频冲刺撞墙刹停时的扇形冲击弧 + 高能炽金爆裂 GPU 火花
##
## 生命周期走 _physics_process，确保暂停时同步冻结且与物理时钟一致；所有粒子材质静态缓存复用。
class_name CombatFx
extends Node2D

enum Kind {
	DEFLECT,
	WALL_BURST,
	RESET_RING,
}

static var _mat_deflect_white: ParticleProcessMaterial = null
static var _mat_deflect_shield: ParticleProcessMaterial = null
static var _mat_wall_gold: ParticleProcessMaterial = null
static var _mat_reset_gold: ParticleProcessMaterial = null

var _kind: int = Kind.DEFLECT
var _elapsed: float = 0.0
var _flash_duration: float = 0.22
var _life_duration: float = 0.36
var _color: Color = Color(0.90, 0.95, 1.0, 1.0)
var _normal: Vector2 = Vector2.UP


## 在 parent 下生成一次非致命弹反闪光 + GPU 粒子火花。
static func spawn_deflect(parent: Node, world_pos: Vector2, normal: Vector2,
		is_invuln_block: bool = false) -> void:
	if not is_instance_valid(parent):
		return
	var fx := CombatFx.new()
	fx._kind = Kind.DEFLECT
	fx.global_position = world_pos
	fx._flash_duration = 0.22
	fx._life_duration = 0.36
	fx._normal = normal.normalized() if normal.length_squared() > 0.001 else Vector2.UP
	fx._color = Color(0.45, 0.96, 1.0, 1.0) if is_invuln_block else Color(0.88, 0.92, 0.98, 1.0)
	fx._attach_burst_particles(
			_get_deflect_material(is_invuln_block), 36, 0.30, 0.92, 0.0)
	parent.add_child(fx)


## 在 parent 下生成一次金色激光列车撞墙爆裂闪光 + GPU 粒子火花。
static func spawn_wall_burst(parent: Node, world_pos: Vector2, wall_normal: Vector2) -> void:
	if not is_instance_valid(parent):
		return
	var fx := CombatFx.new()
	fx._kind = Kind.WALL_BURST
	fx.global_position = world_pos
	fx._flash_duration = 0.24
	fx._life_duration = 0.42
	fx._normal = wall_normal.normalized() if wall_normal.length_squared() > 0.001 else Vector2.UP
	fx._color = Color(1.0, 0.86, 0.26, 1.0)
	fx._attach_burst_particles(
			_get_wall_gold_material(), 64, 0.36, 0.90, fx._normal.angle())
	parent.add_child(fx)


## 在 parent 下生成一次“一闪连斩”金色再充能脉冲环 + 璀璨金星粒子。
static func spawn_reset_ring(parent: Node, world_pos: Vector2) -> void:
	if not is_instance_valid(parent):
		return
	var fx := CombatFx.new()
	fx._kind = Kind.RESET_RING
	fx.global_position = world_pos
	fx._flash_duration = 0.28
	fx._life_duration = 0.40
	fx._color = Color(1.0, 0.90, 0.30, 1.0)
	fx._attach_burst_particles(_get_reset_gold_material(), 28, 0.34, 0.95, 0.0)
	parent.add_child(fx)


func _attach_burst_particles(mat: ParticleProcessMaterial, amount: int,
		lifetime: float, explosiveness: float, rot: float) -> void:
	var p := GPUParticles2D.new()
	p.process_material = mat
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = true
	p.explosiveness = explosiveness
	p.randomness = 0.35
	p.fixed_fps = 60
	p.visibility_rect = Rect2(-1600.0, -1600.0, 3200.0, 3200.0)
	p.rotation = rot
	p.emitting = true
	add_child(p)


static func _get_deflect_material(is_invuln_block: bool) -> ParticleProcessMaterial:
	if is_invuln_block and _mat_deflect_shield != null:
		return _mat_deflect_shield
	if not is_invuln_block and _mat_deflect_white != null:
		return _mat_deflect_white

	var mat := ParticleProcessMaterial.new()
	mat.particle_flag_disable_z = true
	mat.direction = Vector3(1.0, 0.0, 0.0)
	mat.spread = 180.0
	mat.initial_velocity_min = 130.0
	mat.initial_velocity_max = 310.0
	mat.damping_min = 340.0
	mat.damping_max = 520.0
	mat.gravity = Vector3.ZERO
	mat.angle_min = -180.0
	mat.angle_max = 180.0
	mat.scale_min = 3.5
	mat.scale_max = 6.5
	mat.color = Color.WHITE

	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 1.0))
	sc.add_point(Vector2(0.55, 0.65))
	sc.add_point(Vector2(1.0, 0.0))
	var st := CurveTexture.new()
	st.curve = sc
	mat.scale_curve = st

	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CUBIC
	grad.offsets = PackedFloat32Array([0.0, 0.38, 1.0])
	if is_invuln_block:
		grad.colors = PackedColorArray([
			Color(1.0, 1.0, 1.0, 1.0),
			Color(0.35, 0.96, 1.0, 0.95),
			Color(0.15, 0.62, 1.0, 0.0),
		])
	else:
		grad.colors = PackedColorArray([
			Color(1.0, 1.0, 1.0, 1.0),
			Color(0.84, 0.89, 0.96, 0.92),
			Color(0.58, 0.64, 0.74, 0.0),
		])
	var rt := GradientTexture1D.new()
	rt.gradient = grad
	mat.color_ramp = rt

	if is_invuln_block:
		_mat_deflect_shield = mat
	else:
		_mat_deflect_white = mat
	return mat


static func _get_wall_gold_material() -> ParticleProcessMaterial:
	if _mat_wall_gold != null:
		return _mat_wall_gold
	var mat := ParticleProcessMaterial.new()
	mat.particle_flag_disable_z = true
	mat.direction = Vector3(1.0, 0.0, 0.0)
	mat.spread = 78.0
	mat.initial_velocity_min = 180.0
	mat.initial_velocity_max = 480.0
	mat.damping_min = 300.0
	mat.damping_max = 520.0
	mat.gravity = Vector3.ZERO
	mat.angle_min = -180.0
	mat.angle_max = 180.0
	mat.scale_min = 5.5
	mat.scale_max = 11.5
	mat.color = Color.WHITE

	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 1.0))
	sc.add_point(Vector2(0.5, 0.72))
	sc.add_point(Vector2(1.0, 0.0))
	var st := CurveTexture.new()
	st.curve = sc
	mat.scale_curve = st

	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CUBIC
	grad.offsets = PackedFloat32Array([0.0, 0.30, 0.70, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 0.94, 1.0),
		Color(1.0, 0.88, 0.28, 0.98),
		Color(1.0, 0.52, 0.08, 0.72),
		Color(0.95, 0.24, 0.02, 0.0),
	])
	var rt := GradientTexture1D.new()
	rt.gradient = grad
	mat.color_ramp = rt

	_mat_wall_gold = mat
	return _mat_wall_gold


static func _get_reset_gold_material() -> ParticleProcessMaterial:
	if _mat_reset_gold != null:
		return _mat_reset_gold
	var mat := ParticleProcessMaterial.new()
	mat.particle_flag_disable_z = true
	mat.direction = Vector3(1.0, 0.0, 0.0)
	mat.spread = 180.0
	mat.initial_velocity_min = 110.0
	mat.initial_velocity_max = 260.0
	mat.damping_min = 240.0
	mat.damping_max = 380.0
	mat.gravity = Vector3.ZERO
	mat.angle_min = -180.0
	mat.angle_max = 180.0
	mat.scale_min = 4.0
	mat.scale_max = 8.0
	mat.color = Color.WHITE

	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 1.0))
	sc.add_point(Vector2(0.55, 0.7))
	sc.add_point(Vector2(1.0, 0.0))
	var st := CurveTexture.new()
	st.curve = sc
	mat.scale_curve = st

	var grad := Gradient.new()
	grad.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CUBIC
	grad.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 0.96, 1.0),
		Color(1.0, 0.88, 0.30, 0.96),
		Color(1.0, 0.60, 0.08, 0.0),
	])
	var rt := GradientTexture1D.new()
	rt.gradient = grad
	mat.color_ramp = rt

	_mat_reset_gold = mat
	return _mat_reset_gold


func _physics_process(delta: float) -> void:
	_elapsed += delta
	if _elapsed >= _life_duration:
		queue_free()
		return
	if _elapsed <= _flash_duration + delta:
		queue_redraw()


func _draw() -> void:
	if _elapsed >= _flash_duration:
		return
	var t := clampf(_elapsed / maxf(_flash_duration, 0.01), 0.0, 1.0)
	var ease_out := 1.0 - pow(1.0 - t, 3.0)
	var alpha := 1.0 - t

	match _kind:
		Kind.DEFLECT:
			var ring_r := lerpf(8.0, 32.0, ease_out)
			var ring_col := _color
			ring_col.a = alpha * 0.90
			draw_arc(Vector2.ZERO, ring_r, 0.0, TAU, 24, ring_col, 2.4 * alpha + 0.5, true)
			if t < 0.45:
				var core_col := Color(1.0, 1.0, 1.0, (1.0 - t / 0.45) * 0.88)
				draw_circle(Vector2.ZERO, lerpf(9.5, 2.0, t / 0.45), core_col)

		Kind.WALL_BURST:
			var arc_r := lerpf(16.0, 64.0, ease_out)
			var base_ang := _normal.angle()
			var arc_col := _color.lerp(Color.WHITE, 0.35)
			arc_col.a = alpha * 0.88
			draw_arc(Vector2.ZERO, arc_r, base_ang - 1.30, base_ang + 1.30, 20, arc_col, 3.2 * alpha + 0.6, true)

		Kind.RESET_RING:
			var r_outer := lerpf(16.0, 56.0, ease_out)
			var r_inner := lerpf(10.0, 38.0, ease_out)
			var col_outer := _color
			col_outer.a = alpha * 0.92
			var col_inner := Color(1.0, 1.0, 0.92, alpha * 0.85)
			draw_arc(Vector2.ZERO, r_outer, 0.0, TAU, 32, col_outer, 3.0 * alpha + 0.7, true)
			draw_arc(Vector2.ZERO, r_inner, 0.0, TAU, 24, col_inner, 1.8 * alpha + 0.4, true)
