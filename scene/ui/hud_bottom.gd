## 底部极简战斗 HUD：辉光管装饰计时胶囊 + 全员拔河比例击杀条（附着各队冲刺冷却轨 + Shader 华丽增益特效）。
class_name HudBottom
extends MarginContainer

const BUFF_SHADER := preload("res://assets/shader/hud_buff_bar.gdshader")

## 单段最短保底占比上限（同时与 0.48 / N 取较小值）。
const MAX_MIN_SHARE: float = 0.08
## 拔河比例平滑推挤速率（1/s）。
const RATIO_LERP_SPEED: float = 7.5
## 击杀闪白衰减速率（1/s）。
const FLASH_DECAY_SPEED: float = 3.6
## 每两段色块之间的固定分割缝宽（px）。
const GAP_WIDTH: float = 2.0
## 附着在每段底部的全员冲刺冷却轨高度（px）。
const DASH_STRIP_HEIGHT: float = 3.0
const GAP_COLOR := Color(0.04, 0.03, 0.07, 1.0)

@onready var timer_capsule: PanelContainer = %TimerCapsule
@onready var time_label: Label = %TimeLabel
@onready var bar_canvas: Control = %BarCanvas
@onready var fx_layer: Control = %FxLayer

## 玩家容器引用（由 Main 注入），用于读取全员冲刺冷却与多增益叠加状态。
var players_container: Node2D = null

var _player_ids: Array[int] = []
var _kills: Dictionary = {}
var _base_colors: Dictionary = {}
var _current_shares: Dictionary = {}
var _target_shares: Dictionary = {}
var _flashes: Dictionary = {}
var _fx_rects: Dictionary = {}
var _pulse_time: float = 0.0
var _capsule_tween: Tween = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_canvas.draw.connect(_draw_bar_canvas)
	setup_players([1, 2])


## 按参战队伍编号初始化均分拔河条与每队专属增益 Shader 叠加层。
func setup_players(player_ids: Array[int]) -> void:
	for child in fx_layer.get_children():
		child.queue_free()

	_player_ids = player_ids.duplicate()
	_kills.clear()
	_base_colors.clear()
	_current_shares.clear()
	_target_shares.clear()
	_flashes.clear()
	_fx_rects.clear()

	var count := maxi(_player_ids.size(), 1)
	var equal_share := 1.0 / float(count)

	for id in _player_ids:
		_kills[id] = 0
		_base_colors[id] = Player.team_color(id)
		_current_shares[id] = equal_share
		_target_shares[id] = equal_share
		_flashes[id] = 0.0

		var fx := ColorRect.new()
		fx.name = "BuffFx%d" % id
		fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fx.visible = false
		var mat := ShaderMaterial.new()
		mat.shader = BUFF_SHADER
		fx.material = mat
		fx_layer.add_child(fx)
		_fx_rects[id] = fx

	if is_instance_valid(bar_canvas):
		bar_canvas.queue_redraw()


## 记录一次击杀：触发该队伍色块高亮闪白并重新计算各段目标占比。
func record_kill(killer_id: int) -> void:
	if not _kills.has(killer_id):
		return
	_kills[killer_id] = int(_kills[killer_id]) + 1
	_flashes[killer_id] = 1.0
	_recompute_target_shares()


## 更新底部辉光管计时胶囊文本；整分钟时轻微脉冲缩放一次。
func set_time(total_seconds: int) -> void:
	var minute := floori(float(total_seconds) / 60.0)
	var second := total_seconds % 60
	time_label.text = "%d:%02d" % [minute, second]
	if total_seconds > 0 and second == 0:
		_pulse_timer_capsule()


func _process(delta: float) -> void:
	_pulse_time += delta
	var lerp_t := 1.0 - exp(-RATIO_LERP_SPEED * delta)

	for id in _player_ids:
		var cur: float = _current_shares[id]
		var target: float = _target_shares[id]
		_current_shares[id] = lerpf(cur, target, lerp_t)
		_flashes[id] = maxf(float(_flashes[id]) - delta * FLASH_DECAY_SPEED, 0.0)

	if is_instance_valid(bar_canvas):
		bar_canvas.queue_redraw()


func _find_player(target_id: int) -> Player:
	if players_container == null or not is_instance_valid(players_container):
		return null
	for child in players_container.get_children():
		if child is Player and child.player_id == target_id:
			return child
	return null


func _draw_bar_canvas() -> void:
	var count := _player_ids.size()
	if count <= 0:
		return

	var total_w := bar_canvas.size.x
	var total_h := bar_canvas.size.y
	if total_w <= 1.0 or total_h <= 1.0:
		return

	var main_h := maxf(total_h - DASH_STRIP_HEIGHT - 1.0, 4.0)
	var dash_y := main_h + 1.0

	var total_kills := _total_kills()
	var sum_shares := 0.0
	for id in _player_ids:
		sum_shares += maxf(float(_current_shares[id]), 0.0001)

	var x := 0.0
	var boundaries: Array[float] = []
	for i in range(count):
		var id := _player_ids[i]
		var share := maxf(float(_current_shares[id]), 0.0001) / sum_shares
		var next_x := total_w if i == count - 1 else x + share * total_w
		var seg_w := maxf(next_x - x, 0.0)

		var base_col: Color = _base_colors[id]
		var flash: float = _flashes[id]
		var glow := 0.0
		if total_kills > 0 and share > 0.50:
			glow = 0.08 + 0.07 * sin(_pulse_time * 4.5)
		var col := base_col.lerp(Color.WHITE, clampf(flash * 0.72 + glow, 0.0, 0.85))

		# 1. 上部主拔河色块
		bar_canvas.draw_rect(Rect2(x, 0.0, seg_w, main_h), col, true)

		# 2. 紧贴底部的全员独立冲刺冷却轨（每个队伍都有）
		bar_canvas.draw_rect(Rect2(x, dash_y, seg_w, DASH_STRIP_HEIGHT), Color(0.06, 0.05, 0.11, 0.90), true)
		var p := _find_player(id)
		if p != null and not p.is_dead():
			var ready := 1.0 - p.get_dash_cooldown_ratio()
			var fill_w := seg_w * ready
			var dash_col := base_col.lerp(Color.WHITE, 0.68 if ready >= 0.999 else 0.25)
			dash_col.a = 0.95 if ready >= 0.999 else 0.70
			bar_canvas.draw_rect(Rect2(x, dash_y, fill_w, DASH_STRIP_HEIGHT), dash_col, true)

		# 3. 同步更新该段的华丽多增益 Shader 叠加层（支持 1~3 种增益同时融合显示）
		_sync_buff_fx_rect(id, p, x, seg_w, main_h)

		if i < count - 1:
			boundaries.append(next_x)
		x = next_x

	# 统一在交界处画等宽 2px 垂直分割线，彻底避免缝隙宽窄不一
	for bx in boundaries:
		var gx := roundf(bx) - GAP_WIDTH * 0.5
		bar_canvas.draw_rect(Rect2(gx, 0.0, GAP_WIDTH, total_h), GAP_COLOR, true)


func _sync_buff_fx_rect(id: int, p: Player, x: float, seg_w: float, main_h: float) -> void:
	var fx: ColorRect = _fx_rects.get(id)
	if not is_instance_valid(fx):
		return
	if p == null or p.get_buff_mask() == 0 or seg_w < 4.0:
		fx.visible = false
		return

	fx.visible = true
	fx.position = Vector2(x, 0.0)
	fx.size = Vector2(seg_w, main_h)
	var mat := fx.material as ShaderMaterial
	mat.set_shader_parameter("segment_width", seg_w)
	mat.set_shader_parameter("super_dash_amt", 1.0 if p.has_buff(Powerup.Type.SUPER_DASH) else 0.0)
	mat.set_shader_parameter("shield_amt", 1.0 if p.has_buff(Powerup.Type.SHIELD) else 0.0)
	mat.set_shader_parameter("overdrive_amt", 1.0 if p.has_buff(Powerup.Type.OVERDRIVE) else 0.0)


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
