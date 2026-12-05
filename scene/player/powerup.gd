## 场地增益球（Powerup）：复用原 enemy.tscn 的双层旋转碎环 + 中心粒子美术资源，
## 按增益类型染色并叠加极简核心几何图标（支持玩家同时叠加多种增益）。
class_name Powerup
extends Area2D

enum Type {
	NONE,
	SUPER_DASH,
	SHIELD,
	OVERDRIVE,
}

const PICKUP_RADIUS: float = 24.0
const BURST_DURATION: float = 0.26

const BUFF_DURATIONS := {
	Type.SUPER_DASH: 6.0,
	Type.SHIELD: 5.0,
	Type.OVERDRIVE: 6.0,
}

const BUFF_COLORS := {
	Type.SUPER_DASH: Color(1.0, 0.84, 0.20, 1.0),
	Type.SHIELD: Color(0.28, 0.94, 1.0, 1.0),
	Type.OVERDRIVE: Color(1.0, 0.26, 0.72, 1.0),
}

@onready var outline_fx: GPUParticles2D = %OutLine
@onready var body_fx: GPUParticles2D = %Body

var buff_type: int = Type.SUPER_DASH

var _time: float = 0.0
var _collected: bool = false
var _burst_elapsed: float = 0.0


static func color_for(type: int) -> Color:
	return BUFF_COLORS.get(type, Color.WHITE)


static func duration_for(type: int) -> float:
	return float(BUFF_DURATIONS.get(type, 5.0))


static func bit_for(type: int) -> int:
	match type:
		Type.SUPER_DASH:
			return 1
		Type.SHIELD:
			return 2
		Type.OVERDRIVE:
			return 4
	return 0


func is_collectible() -> bool:
	return not _collected


func _ready() -> void:
	_apply_buff_tint()
	body_entered.connect(_on_body_entered)


func _apply_buff_tint() -> void:
	var col := Powerup.color_for(buff_type)
	if is_instance_valid(outline_fx) and outline_fx.material is ShaderMaterial:
		var sm := (outline_fx.material as ShaderMaterial).duplicate() as ShaderMaterial
		sm.set_shader_parameter("color", col.lerp(Color.WHITE, 0.22))
		outline_fx.material = sm
	if is_instance_valid(body_fx) and body_fx.process_material is ParticleProcessMaterial:
		var pm := (body_fx.process_material as ParticleProcessMaterial).duplicate() as ParticleProcessMaterial
		pm.color = col
		body_fx.process_material = pm


func _physics_process(delta: float) -> void:
	_time += delta
	if _collected:
		_burst_elapsed += delta
		queue_redraw()
		if _burst_elapsed >= BURST_DURATION:
			queue_free()
		return
	queue_redraw()


func _on_body_entered(body: Node2D) -> void:
	if _collected or not (body is Player):
		return
	var player := body as Player
	if player.is_dead():
		return

	_collected = true
	set_deferred("monitoring", false)
	if is_instance_valid(outline_fx):
		outline_fx.emitting = false
	if is_instance_valid(body_fx):
		body_fx.emitting = false
	player.apply_buff(buff_type, Powerup.duration_for(buff_type))


func _draw() -> void:
	var col := Powerup.color_for(buff_type)
	if _collected:
		var bt := clampf(_burst_elapsed / BURST_DURATION, 0.0, 1.0)
		var ease_out := 1.0 - pow(1.0 - bt, 3.0)
		var r := lerpf(PICKUP_RADIUS * 0.7, PICKUP_RADIUS * 2.5, ease_out)
		var burst_col := col.lerp(Color.WHITE, 0.45)
		burst_col.a = (1.0 - bt) * 0.92
		draw_arc(Vector2.ZERO, r, 0.0, TAU, 32, burst_col, 2.8 * (1.0 - bt) + 0.6, true)
		return

	# 在 enemy 双层粒子的正中叠一颗清晰高对比小徽章，一眼区分三种增益
	var core_col := col.lerp(Color.WHITE, 0.55)
	match buff_type:
		Type.SUPER_DASH:
			var pts := PackedVector2Array([
				Vector2(0.0, -9.0),
				Vector2(7.5, 6.0),
				Vector2(0.0, 2.2),
				Vector2(-7.5, 6.0),
			])
			draw_colored_polygon(pts, core_col)
		Type.SHIELD:
			var pts := PackedVector2Array()
			pts.resize(7)
			for i in range(7):
				var ang := float(i) * (TAU / 6.0) - PI * 0.5
				pts[i] = Vector2(cos(ang), sin(ang)) * 8.0
			draw_polyline(pts, core_col, 2.2, true)
			draw_circle(Vector2.ZERO, 3.0, Color.WHITE)
		Type.OVERDRIVE:
			var pts := PackedVector2Array()
			pts.resize(8)
			for i in range(8):
				var r := 9.5 if i % 2 == 0 else 3.2
				var ang := -_time * 2.2 + float(i) * (PI * 0.25)
				pts[i] = Vector2(cos(ang) * r, sin(ang) * r)
			draw_colored_polygon(pts, core_col)
