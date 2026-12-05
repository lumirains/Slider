## 底部华丽战斗 HUD：复古装饰计时胶囊 + Shader 霓虹拔河条 + 全员冲刺冷却轨 + 击杀/增益粒子火花。
class_name HudBottom
extends MarginContainer

const BUFF_SHADER := preload("res://assets/shader/hud_buff_bar.gdshader")

## 单段最短保底占比上限（同时与 0.48 / N 取较小值）。
const MAX_MIN_SHARE: float = 0.08
## 拔河比例平滑推挤速率（1/s）。
const RATIO_LERP_SPEED: float = 7.5
## 击杀闪白衰减速率（1/s）。
const FLASH_DECAY_SPEED: float = 3.4
## 每两段色块之间的固定分割缝宽（px）。
const GAP_WIDTH: float = 2.0
## 附着在每段底部的全员冲刺冷却轨高度（px）。
const DASH_STRIP_HEIGHT: float = 4.0
const GAP_COLOR := Color(0.04, 0.03, 0.07, 1.0)

@onready var timer_capsule: PanelContainer = %TimerCapsule
@onready var time_label: Label = %TimeLabel
@onready var fx_layer: Control = %FxLayer
@onready var bar_canvas: Control = %BarCanvas
@onready var spark_layer: Node2D = %SparkLayer

## 玩家容器引用（由 Main 注入），用于读取全员冲刺冷却与多增益叠加状态。
var players_container: Node2D = null

var _player_ids: Array[int] = []
var _kills: Dictionary = {}
var _base_colors: Dictionary = {}
var _current_shares: Dictionary = {}
var _target_shares: Dictionary = {}
var _flashes: Dictionary = {}
var _prev_buff_masks: Dictionary = {}
var _prev_dash_ready: Dictionary = {}
var _dash_ready_flash: Dictionary = {}
var _seg_rects: Dictionary = {}
var _seg_bounds: Dictionary = {}
var _capsule_tween: Tween = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_canvas.draw.connect(_draw_bar_overlay)
	setup_players([1, 2])


## 按参战队伍编号初始化均分拔河条与每队专属常驻霓虹 Shader 色块。
func setup_players(player_ids: Array[int]) -> void:
	for child in fx_layer.get_children():
		child.queue_free()

	_player_ids = player_ids.duplicate()
	_kills.clear()
	_base_colors.clear()
	_current_shares.clear()
	_target_shares.clear()
	_flashes.clear()
	_prev_buff_masks.clear()
	_prev_dash_ready.clear()
	_dash_ready_flash.clear()
	_seg_rects.clear()
	_seg_bounds.clear()

	var count := maxi(_player_ids.size(), 1)
	var equal_share := 1.0 / float(count)

	for id in _player_ids:
		var color := Player.team_color(id)
		_kills[id] = 0
		_base_colors[id] = color
		_current_shares[id] = equal_share
		_target_shares[id] = equal_share
		_flashes[id] = 0.0
		_prev_buff_masks[id] = 0
		_prev_dash_ready[id] = true
		_dash_ready_flash[id] = 0.0

		var seg := ColorRect.new()
		seg.name = "TeamSeg%d" % id
		seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var mat := ShaderMaterial.new()
		mat.shader = BUFF_SHADER
		mat.set_shader_parameter("base_color", color)
		seg.material = mat
		fx_layer.add_child(seg)
		_seg_rects[id] = seg

	if is_instance_valid(bar_canvas):
		bar_canvas.queue_redraw()


## 记录一次击杀：触发该队伍色块高亮闪白、爆出火花粒子，并重新计算各段目标占比。
func record_kill(killer_id: int) -> void:
	if not _kills.has(killer_id):
		return
	_kills[killer_id] = int(_kills[killer_id]) + 1
	_flashes[killer_id] = 1.0
	_recompute_target_shares()

	if _seg_bounds.has(killer_id):
		var bounds: Vector2 = _seg_bounds[killer_id]
		var spark_x := (bounds.x + bounds.y) * 0.5
		_spawn_sparks(spark_x, _base_colors[killer_id], 20)


## 更新底部装饰计时胶囊文本；整分钟时轻微脉冲缩放一次。
func set_time(total_seconds: int) -> void:
	var minute := floori(float(total_seconds) / 60.0)
	var second := total_seconds % 60
	time_label.text = "%d:%02d" % [minute, second]
	if total_seconds > 0 and second == 0:
		_pulse_timer_capsule()


func _process(delta: float) -> void:
	var lerp_t := 1.0 - exp(-RATIO_LERP_SPEED * delta)

	for id in _player_ids:
		_current_shares[id] = lerpf(float(_current_shares[id]), float(_target_shares[id]), lerp_t)
		_flashes[id] = maxf(float(_flashes[id]) - delta * FLASH_DECAY_SPEED, 0.0)
		_dash_ready_flash[id] = maxf(float(_dash_ready_flash[id]) - delta * 4.5, 0.0)

	_sync_segments()
	if is_instance_valid(bar_canvas):
		bar_canvas.queue_redraw()


func _find_player(target_id: int) -> Player:
	if players_container == null or not is_instance_valid(players_container):
		return null
	for child in players_container.get_children():
		if child is Player and child.player_id == target_id:
			return child
	return null


func _sync_segments() -> void:
	var count := _player_ids.size()
	if count <= 0 or not is_instance_valid(bar_canvas):
		return
	var total_w := bar_canvas.size.x
	var total_h := bar_canvas.size.y
	if total_w <= 1.0 or total_h <= 1.0:
		return

	var main_h := maxf(total_h - DASH_STRIP_HEIGHT - 1.0, 4.0)
	var total_kills := _total_kills()
	var sum_shares := 0.0
	for id in _player_ids:
		sum_shares += maxf(float(_current_shares[id]), 0.0001)

	var x := 0.0
	for i in range(count):
		var id := _player_ids[i]
		var share := maxf(float(_current_shares[id]), 0.0001) / sum_shares
		var next_x := total_w if i == count - 1 else x + share * total_w
		var seg_w := maxf(next_x - x, 0.0)
		_seg_bounds[id] = Vector2(x, next_x)

		var p := _find_player(id)
		var buff_mask := p.get_buff_mask() if p != null else 0
		var prev_mask: int = int(_prev_buff_masks.get(id, 0))
		var gained := buff_mask & (~prev_mask)
		if gained != 0:
			var spark_col := Powerup.color_for(Powerup.Type.SUPER_DASH)
			if (gained & Powerup.bit_for(Powerup.Type.SHIELD)) != 0:
				spark_col = Powerup.color_for(Powerup.Type.SHIELD)
			elif (gained & Powerup.bit_for(Powerup.Type.OVERDRIVE)) != 0:
				spark_col = Powerup.color_for(Powerup.Type.OVERDRIVE)
			_spawn_sparks((x + next_x) * 0.5, spark_col, 24)
		_prev_buff_masks[id] = buff_mask

		var is_ready := (p != null and not p.is_dead() and p.get_dash_cooldown_ratio() <= 0.0)
		if is_ready and not bool(_prev_dash_ready.get(id, true)):
			_dash_ready_flash[id] = 1.0
		_prev_dash_ready[id] = is_ready

		var seg: ColorRect = _seg_rects.get(id)
		if is_instance_valid(seg):
			seg.position = Vector2(x, 0.0)
			seg.size = Vector2(seg_w, main_h)
			var mat := seg.material as ShaderMaterial
			mat.set_shader_parameter("segment_width", seg_w)
			mat.set_shader_parameter("flash_amt", float(_flashes[id]))
			mat.set_shader_parameter("leader_amt", 1.0 if (total_kills > 0 and share > 0.50) else 0.0)
			mat.set_shader_parameter("super_dash_amt", 1.0 if (p != null and p.has_buff(Powerup.Type.SUPER_DASH)) else 0.0)
			mat.set_shader_parameter("shield_amt", 1.0 if (p != null and p.has_buff(Powerup.Type.SHIELD)) else 0.0)
			mat.set_shader_parameter("overdrive_amt", 1.0 if (p != null and p.has_buff(Powerup.Type.OVERDRIVE)) else 0.0)

		x = next_x


## 在 Shader 色块上层绘制：全员独立冲刺冷却轨 + 绝对等宽 2px 垂直分割线。
func _draw_bar_overlay() -> void:
	var count := _player_ids.size()
	if count <= 0:
		return

	var total_w := bar_canvas.size.x
	var total_h := bar_canvas.size.y
	if total_w <= 1.0 or total_h <= 1.0:
		return

	var main_h := maxf(total_h - DASH_STRIP_HEIGHT - 1.0, 4.0)
	var dash_y := main_h + 1.0

	# 主色块与冷却轨之间的 1px 深色隔离细线
	bar_canvas.draw_rect(Rect2(0.0, main_h, total_w, 1.0), GAP_COLOR, true)

	for i in range(count):
		var id := _player_ids[i]
		if not _seg_bounds.has(id):
			continue
		var b: Vector2 = _seg_bounds[id]
		var seg_w := maxf(b.y - b.x, 0.0)
		bar_canvas.draw_rect(Rect2(b.x, dash_y, seg_w, DASH_STRIP_HEIGHT), Color(0.05, 0.04, 0.10, 0.94), true)

		var p := _find_player(id)
		if p != null and not p.is_dead():
			var ready := 1.0 - p.get_dash_cooldown_ratio()
			var fill_w := seg_w * ready
			var base_col: Color = _base_colors[id]
			var r_flash: float = float(_dash_ready_flash[id])
			var dash_col := base_col.lerp(Color.WHITE, clampf((0.68 if ready >= 0.999 else 0.25) + r_flash * 0.4, 0.0, 1.0))
			dash_col.a = 0.96 if ready >= 0.999 else 0.72
			bar_canvas.draw_rect(Rect2(b.x, dash_y, fill_w, DASH_STRIP_HEIGHT), dash_col, true)

		if i < count - 1:
			var gx := roundf(b.y) - GAP_WIDTH * 0.5
			bar_canvas.draw_rect(Rect2(gx, 0.0, GAP_WIDTH, total_h), GAP_COLOR, true)


## 在进度条上方迸溅一簇真实 GPUParticles2D 火花（击杀或拾取增益时触发）。
func _spawn_sparks(local_x: float, color: Color, amount: int) -> void:
	if not is_instance_valid(spark_layer) or not is_instance_valid(bar_canvas):
		return
	var fx := GPUParticles2D.new()
	fx.one_shot = true
	fx.explosiveness = 0.92
	fx.amount = amount
	fx.lifetime = 0.42
	fx.position = Vector2(local_x, 2.0)

	var mat := ParticleProcessMaterial.new()
	mat.particle_flag_disable_z = true
	mat.direction = Vector3(0.0, -1.0, 0.0)
	mat.spread = 68.0
	mat.initial_velocity_min = 65.0
	mat.initial_velocity_max = 175.0
	mat.gravity = Vector3(0.0, 260.0, 0.0)
	mat.scale_min = 3.0
	mat.scale_max = 6.0
	mat.color = color.lerp(Color.WHITE, 0.35)
	fx.process_material = mat

	spark_layer.add_child(fx)
	fx.emitting = true
	fx.finished.connect(fx.queue_free)


func _recompute_target_shares() -> void:
	var count := _player_ids.size()
	if count <= 0:
		return

	var total := _total_kills()
	if total <= 0:
		var equal := 1.0 / float(count)
		for id in _player_ids:
			_target_shares[id] = equal
		return

	var min_share := minf(MAX_MIN_SHARE, 0.48 / float(count))
	var flex_pool := maxf(1.0 - min_share * float(count), 0.0)
	for id in _player_ids:
		var ratio := float(_kills[id]) / float(total)
		_target_shares[id] = min_share + flex_pool * ratio


func _total_kills() -> int:
	var total := 0
	for id in _player_ids:
		total += int(_kills[id])
	return total


func _pulse_timer_capsule() -> void:
	if not is_instance_valid(timer_capsule):
		return
	if is_instance_valid(_capsule_tween):
		_capsule_tween.kill()
	timer_capsule.pivot_offset = timer_capsule.size * 0.5
	_capsule_tween = create_tween()
	_capsule_tween.tween_property(timer_capsule, "scale", Vector2(1.14, 1.14), 0.12)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)
	_capsule_tween.tween_property(timer_capsule, "scale", Vector2.ONE, 0.20)\
		.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)
