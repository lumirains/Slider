## 预出生信标标记：在地图上标出待复活飞船的精确出生点与倒计时进度。
##
## 造型与人类四芒星光标明显区分：
## - 外圈四角瞄准括弧（静态方框角标）+ 顺时针填充的队伍色进度环
## - 中心随倒计时逐渐聚拢的空心菱形，临近出生时微微加速闪烁，出生瞬间扩散淡出销毁
class_name RespawnMarker
extends Node2D

const RING_RADIUS: float = 22.0
const BRACKET_RADIUS: float = 28.0
const BRACKET_LEN: float = 8.0
const DIAMOND_MAX_RADIUS: float = 11.0
const DIAMOND_MIN_RADIUS: float = 4.5
const BURST_DURATION: float = 0.22

var team_color: Color = Color.WHITE
var total_duration: float = 3.5
## 人类玩家与 AI 采用不同几何造型：人类为双层圆环 + 旋转小四芒星，AI 为方角括弧 + 空心菱形。
var is_human: bool = false

var _elapsed: float = 0.0
var _bursting: bool = false
var _burst_elapsed: float = 0.0


func _physics_process(delta: float) -> void:
	if _bursting:
		_burst_elapsed += delta
		queue_redraw()
		if _burst_elapsed >= BURST_DURATION:
			queue_free()
		return

	_elapsed += delta
	if _elapsed >= total_duration:
		_bursting = true
		_burst_elapsed = 0.0
	queue_redraw()


func _draw() -> void:
	if _bursting:
		var bt := clampf(_burst_elapsed / BURST_DURATION, 0.0, 1.0)
		var ease_out := 1.0 - pow(1.0 - bt, 3.0)
		var r := lerpf(RING_RADIUS, RING_RADIUS * 2.1, ease_out)
		var col := team_color.lerp(Color.WHITE, 0.35)
		col.a = (1.0 - bt) * 0.85
		draw_arc(Vector2.ZERO, r, 0.0, TAU, 36, col, 2.5 * (1.0 - bt) + 0.5, true)
		return

	var progress := clampf(_elapsed / maxf(total_duration, 0.01), 0.0, 1.0)
	var remaining := maxf(total_duration - _elapsed, 0.0)
	var pulse := 1.0
	if remaining < 0.7:
		pulse = 0.72 + 0.28 * sin(_elapsed * 26.0)

	# 底圈淡色轨道
	var track_col := team_color
	track_col.a = 0.22
	draw_arc(Vector2.ZERO, RING_RADIUS, 0.0, TAU, 32, track_col, 2.0, true)

	# 顺时针填充的倒计时圆弧
	var arc_col := (Color(1.0, 0.92, 0.72) if is_human else team_color.lerp(Color.WHITE, 0.20))
	arc_col.a = 0.94 * pulse
	draw_arc(Vector2.ZERO, RING_RADIUS, -PI * 0.5, -PI * 0.5 + TAU * progress, 36, arc_col, 3.0 if is_human else 2.6, true)

	if is_human:
		_draw_human_badge(progress, pulse)
	else:
		_draw_ai_badge(progress, pulse)


## 人类预出生标志：外圈轻呼吸双环 + 中心旋转小四芒星（与人类准星一脉相承）。
func _draw_human_badge(progress: float, pulse: float) -> void:
	var outer_col := team_color.lerp(Color.WHITE, 0.35)
	outer_col.a = 0.65 * pulse
	var outer_r := (RING_RADIUS + 8.0) * lerpf(1.08, 0.96, progress)
	draw_arc(Vector2.ZERO, outer_r, 0.0, TAU, 36, outer_col, 1.6, true)

	var star_outer := lerpf(11.0, 7.5, progress)
	var star_inner := star_outer * 0.32
	var rot := _elapsed * 1.6
	var pts := PackedVector2Array()
	pts.resize(8)
	for i in range(8):
		var r := star_outer if i % 2 == 0 else star_inner
		var a := rot + float(i) * (PI * 0.25)
		pts[i] = Vector2(cos(a) * r, sin(a) * r)
	var star_fill := Color(1.0, 0.96, 0.90, 0.90 * pulse)
	var star_line := PackedVector2Array(pts)
	star_line.append(pts[0])
	draw_colored_polygon(pts, star_fill)
	draw_polyline(star_line, team_color, 1.6, true)


## AI 预出生标志：队伍色四角瞄准括弧 + 中心逐渐聚拢的空心菱形。
func _draw_ai_badge(progress: float, pulse: float) -> void:
	var br_col := team_color.lerp(Color.WHITE, 0.35)
	br_col.a = 0.78 * pulse
	var half := BRACKET_RADIUS * lerpf(1.08, 0.96, progress)
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var corner := Vector2(sx * half, sy * half)
			draw_line(corner, corner + Vector2(-sx * BRACKET_LEN, 0.0), br_col, 2.0, true)
			draw_line(corner, corner + Vector2(0.0, -sy * BRACKET_LEN), br_col, 2.0, true)

	var dr := lerpf(DIAMOND_MAX_RADIUS, DIAMOND_MIN_RADIUS, progress)
	var diamond := PackedVector2Array([
		Vector2(0.0, -dr),
		Vector2(dr, 0.0),
		Vector2(0.0, dr),
		Vector2(-dr, 0.0),
		Vector2(0.0, -dr),
	])
	var dia_col := team_color.lerp(Color.WHITE, 0.45)
	dia_col.a = lerpf(0.45, 0.95, progress) * pulse
	draw_polyline(diamond, dia_col, 1.8, true)
