## 对手选择面板：对局开始前叠在对局场景上，选择人类或 AI 对手。
##
## 负责：
## - 切换对手（人类 / AI），定义见 Opponent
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

## 按下开始时发出。opponent 是对手维度（人类 / AI）。
signal mode_selected(opponent: int)

@onready var information: Label = %Information
@onready var human_opponent: Button = %HumanOpponent
@onready var ai_opponent: Button = %AIOpponent
@onready var ai_vs_ai: Button = %AIVsAI
@onready var ai_brawl: Button = %AIBrawl
@onready var start: Button = %Start

## 默认人类对手——等价于双人本地对战。
var _selected_opponent: int = Opponent.HUMAN
var _is_starting: bool = false


func _ready() -> void:
	# 对局场景已经在背后跑起来了，先冻住，等玩家选完对手再继续。
	get_tree().paused = true

	human_opponent.pressed.connect(_on_human_opponent_pressed)
	ai_opponent.pressed.connect(_on_ai_opponent_pressed)
	ai_vs_ai.pressed.connect(_on_ai_vs_ai_pressed)
	ai_brawl.pressed.connect(_on_ai_brawl_pressed)
	start.pressed.connect(_on_start_pressed)


func _on_human_opponent_pressed() -> void:
	information.text = "Human opponent selected"
	_selected_opponent = Opponent.HUMAN


func _on_ai_opponent_pressed() -> void:
	information.text = "AI opponent selected"
	_selected_opponent = Opponent.AI


func _on_ai_vs_ai_pressed() -> void:
	information.text = "AI vs AI selected"
	_selected_opponent = Opponent.AI_VS_AI


func _on_ai_brawl_pressed() -> void:
	information.text = "AI Brawl (6) selected"
	_selected_opponent = Opponent.AI_BRAWL


func _on_start_pressed() -> void:
	if _is_starting:
		return
	_is_starting = true

	# 先通知 Main 开始（它会挂上计时与 AI 输入源），再盖一层遮罩把自己撤掉。
	# 顺序不能反：遮罩铺满需要 0.3 秒，这期间 Main 应该已经在跑了。
	mode_selected.emit(_selected_opponent)

	if not await SceneLoader.cover():
		_is_starting = false
		return
	get_tree().paused = false
	queue_free()
