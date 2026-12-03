## AI 调试可视化（F3 切换）：画出 AI 的当前状态、导航目标点、预测接触点。
##
## 负责：
## - F3 开关显示（默认隐藏，调试工具不抢画面）
## - 每渲染帧重画：状态文本（左上）、目标点标记（黄）、
##   预测接触点标记与连线（红）——数据全部来自 AiInput 的 debug_* 只读接口
##
## 不负责：
## - AI 的任何逻辑；这里只读，不写 AI 或玩家的任何字段
## - 记住 AI 输入源是谁：输入源随复活重建，所以每帧从容器现查，
##   覆盖层不需要外部维护"当前那份输入源"
##
## 约束：
## - 挂在 BackGround 画布层下（由 main 注入容器并添加），与玩家同一坐标系，
##   不引入摄像机（世界=视口，见 main.gd 文件头）
## - 场上没有 AI（双人人类局）时不画任何东西，F3 也无效果可观察
class_name AiDebugOverlay
extends Node2D

## F3：开关显示。
const TOGGLE_KEY: Key = KEY_F3

## 状态文本的世界坐标。左上角，避开顶部计时与两侧出生点。
const LABEL_POSITION := Vector2(24, 96)
const FONT_SIZE: int = 18

## 标记圈的半径，单位 px。
const MARK_RADIUS: float = 10.0

## 导航目标点与预测接触点颜色（P1 冷色系，P2 暖色系，便于 AI vs AI 区分）。
const TARGET_COLOR_P1 := Color(0.25, 0.9, 1.0, 0.9)
const CONTACT_COLOR_P1 := Color(0.75, 0.4, 1.0, 0.9)
const TARGET_COLOR_P2 := Color(1.0, 0.85, 0.2, 0.9)
const CONTACT_COLOR_P2 := Color(1.0, 0.3, 0.25, 0.9)
const TEXT_COLOR := Color(1.0, 1.0, 1.0, 0.85)
const LINE_COLOR := Color(1.0, 1.0, 1.0, 0.15)

## 玩家容器，由 main 注入。AI 输入源随复活重建，每帧从这里现查当前那份。
var players_container: Node2D
## 可选击杀计数字典（player_id -> kills），由 main 在混战模式下注入。
var kill_counts: Dictionary = {}

var _font: Font = ThemeDB.fallback_font


func _ready() -> void:
	# Node2D 默认可见，而调试工具默认不抢画面：进来先藏好，等 F3。
	visible = false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and (event.keycode == TOGGLE_KEY or event.physical_keycode == TOGGLE_KEY):
		visible = not visible


func _process(_delta: float) -> void:
	# 状态和目标点每拍都可能变，渲染帧整帧重画（简易实现，量小无所谓）。
	if visible:
		queue_redraw()


func _draw() -> void:
	var ai_players := _find_ai_players()
	if ai_players.is_empty():
		draw_string(_font, LABEL_POSITION, "AI: 场上没有 AI 输入源",
				HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, TEXT_COLOR)
		return

	var line_index := 0
	for player in ai_players:
		var ai_input := player.input_source as AiInput
		var label_pos := LABEL_POSITION + Vector2(0, line_index * (FONT_SIZE + 8))
		var line_text := "P%d AI: %s" % [player.player_id, ai_input.debug_state_name()]
		if kill_counts.has(player.player_id):
			line_text += "  (kills: %d)" % int(kill_counts[player.player_id])
		draw_string(_font, label_pos, line_text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, TEXT_COLOR)
		line_index += 1

		if not ai_input.debug_has_points():
			continue

		var target_color := _target_color_for(player.player_id)
		var contact_color := target_color.lerp(Color.WHITE, 0.35)
		var self_position := player.global_position
		var target := ai_input.debug_target_point()
		var contact := ai_input.debug_contact_point()

		# 导航目标点：十字圈。
		draw_line(self_position, target, LINE_COLOR, 1.0)
		draw_line(target + Vector2(-MARK_RADIUS, 0), target + Vector2(MARK_RADIUS, 0), target_color, 1.5)
		draw_line(target + Vector2(0, -MARK_RADIUS), target + Vector2(0, MARK_RADIUS), target_color, 1.5)
		draw_arc(target, MARK_RADIUS, 0.0, TAU, 24, target_color, 1.5, true)

		# 预测接触点（对手预计所在位置）：实心点 + 圈，半透明细线连到自身。
		draw_line(self_position, contact, contact_color * Color(1, 1, 1, 0.35), 1.0)
		draw_arc(contact, MARK_RADIUS, 0.0, TAU, 24, contact_color, 1.5, true)
		draw_circle(contact, 3.0, contact_color)


## 为任意编号的 AI 分配调试颜色（1P/2P 保持原配色，3P+ 按色相均匀区分）。
func _target_color_for(player_id: int) -> Color:
	if player_id == 1:
		return TARGET_COLOR_P1
	if player_id == 2:
		return TARGET_COLOR_P2
	return Color.from_hsv(fmod(float(player_id - 2) * 0.27, 1.0), 0.85, 1.0, 0.9)


## 场上全部由 AI 驱动的玩家。输入源随复活重建，每次现查，
## 不缓存节点引用（复活会换新节点，缓存的会指到旧尸体）。
func _find_ai_players() -> Array[Player]:
	var result: Array[Player] = []
	if players_container == null:
		return result

	for child in players_container.get_children():
		if child is Player and child.input_source is AiInput:
			result.append(child)

	return result
