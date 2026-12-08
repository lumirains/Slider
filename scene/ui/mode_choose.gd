## 模式选择面板：对局开始前叠在对局场景上，选择对战模式与混战人数。
##
## 负责：
## - 切换对战模式（Human vs AI 1v1 / Human vs AI Brawl / AI vs AI / AI Brawl）与混战总人数
## - 按下开始后发出 mode_selected，然后把自己移除
##
## 不负责：
## - 真正启动计时（Main 收到 mode_selected 后处理）
##
## 约束：
## 本面板出现时整棵树是暂停的（见 _ready），所以 mode_choose.tscn 的根节点
## 必须设 process_mode = ALWAYS，否则按钮点不动、本脚本也不会响应输入。
class_name ModeChoose
extends CanvasLayer

const MIN_BRAWL_COUNT: int = 2
const MAX_BRAWL_COUNT: int = 8
const DEFAULT_BRAWL_COUNT: int = 4

## 按下开始时发出。opponent 为模式枚举，brawl_count 为混战总参战人数（2~8），
## use_rl_brain 控制所有 AI 使用强化学习大脑（RlBrain）还是规则大脑（RuleBrain）。
signal mode_selected(opponent: int, brawl_count: int, use_rl_brain: bool)

@onready var information: Label = %Information
@onready var human_brawl: Button = %HumanBrawl
@onready var ai_brawl: Button = %AIBrawl
@onready var count_minus: Button = %CountMinus
@onready var count_label: Label = %CountLabel
@onready var count_plus: Button = %CountPlus
@onready var brain_toggle: Button = %BrainToggle
@onready var start: Button = %Start

## 默认 4 人混战看海。
var _selected_opponent: int = Opponent.AI_BRAWL
var _brawl_count: int = DEFAULT_BRAWL_COUNT
var _use_rl_brain: bool = false
var _is_starting: bool = false


func _ready() -> void:
	# 对局场景已经在背后跑起来了，先冻住，等玩家选完模式再继续。
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	human_brawl.pressed.connect(_on_human_brawl_pressed)
	ai_brawl.pressed.connect(_on_ai_brawl_pressed)
	count_minus.pressed.connect(_on_count_minus_pressed)
	count_plus.pressed.connect(_on_count_plus_pressed)
	brain_toggle.pressed.connect(_on_brain_toggle_pressed)
	start.pressed.connect(_on_start_pressed)
	_refresh_labels()


func _input(event: InputEvent) -> void:
	if _is_starting:
		return
	if event.is_action_pressed("exit"):
		_is_starting = true
		get_tree().root.set_input_as_handled()
		get_tree().paused = false
		SceneLoader.change_to("res://scene/ui/main_menu.tscn")


func _on_human_brawl_pressed() -> void:
	_selected_opponent = Opponent.HUMAN_BRAWL
	_refresh_labels()


func _on_ai_brawl_pressed() -> void:
	_selected_opponent = Opponent.AI_BRAWL
	_refresh_labels()


func _on_count_minus_pressed() -> void:
	_brawl_count = maxi(_brawl_count - 1, MIN_BRAWL_COUNT)
	_refresh_labels()


func _on_count_plus_pressed() -> void:
	_brawl_count = mini(_brawl_count + 1, MAX_BRAWL_COUNT)
	_refresh_labels()


func _on_brain_toggle_pressed() -> void:
	_use_rl_brain = not _use_rl_brain
	_refresh_labels()


func _refresh_labels() -> void:
	var brain_label := "RL AI (PPO)" if _use_rl_brain else "Rule AI"
	count_label.text = "Total Ships: %d" % _brawl_count
	ai_brawl.text = "AI Brawl (%d)" % _brawl_count
	human_brawl.text = "Human vs 1 AI (1v1)" if _brawl_count == 2 else "Human vs %d AI" % (_brawl_count - 1)
	brain_toggle.text = "AI Brain: %s" % brain_label
	match _selected_opponent:
		Opponent.HUMAN_BRAWL:
			if _brawl_count == 2:
				information.text = "Human vs AI (1v1) · %s" % brain_label
			else:
				information.text = "Human vs %d AI Brawl · %s" % [_brawl_count - 1, brain_label]
		Opponent.AI_BRAWL:
			information.text = "AI Brawl (%d) · %s" % [_brawl_count, brain_label]


func _on_start_pressed() -> void:
	if _is_starting:
		return
	_is_starting = true

	# 总人数为 2 且选 Human vs AI 时，走原汁原味的 1v1（Opponent.AI）计分与演出。
	var effective_opponent := Opponent.AI if (_selected_opponent == Opponent.HUMAN_BRAWL and _brawl_count == 2) else _selected_opponent
	mode_selected.emit(effective_opponent, _brawl_count, _use_rl_brain)

	if not await SceneLoader.cover():
		_is_starting = false
		return
	get_tree().paused = false
	queue_free()
