## 模式选择面板：对局开始前叠在对局场景上，选模式、对手和时长。
##
## 负责：
## - 切换模式（纯净 / 限时）
## - 切换对手（人类 / AI），与模式是两个独立维度，定义见 Opponent
## - 调整限时模式的时长
## - 按下开始后发出 mode_selected，然后把自己移除
##
## 不负责：
## - 真正启动计时和敌人生成（Main 收到 mode_selected 后处理）
##
## 约束：
## 本面板出现时整棵树是暂停的（见 _ready），所以 mode_choose.tscn 的根节点
## 必须设 process_mode = ALWAYS，否则按钮点不动、本脚本也不会响应输入。
extends CanvasLayer

## 按下开始时发出。opponent 是对手维度（人类 / AI），与 mode 正交；
## duration_seconds 只在限时模式有意义。
signal mode_selected(mode: int, opponent: int, duration_seconds: int)

## 时长调整的步长，单位秒。
const TIME_STEP: int = 30

## 初始时长，单位秒。
const DEFAULT_DURATION: int = 120

## 时长文本"抖一下"的持续时间，单位秒。
const POP_DURATION: float = 0.1

@onready var information: Label = %Information
@onready var adjust_time: HBoxContainer = %AdjustTime
@onready var minus: Button = %Minus
@onready var time: RichTextLabel = %Time
@onready var plus: Button = %Plus
@onready var timing_mode: Button = %TimingMode
@onready var pure_mode: Button = %PureMode
@onready var human_opponent: Button = %HumanOpponent
@onready var ai_opponent: Button = %AIOpponent
@onready var start: Button = %Start

var _selected_mode: int = GameMode.PURE
## 对手与模式相互独立、各自记忆；默认人类——等价于改动前的双人局。
var _selected_opponent: int = Opponent.HUMAN
var _duration: int = DEFAULT_DURATION

# 时长文本抖动的序号，用处和 Main._score_pop_id 一样：
# 连按加号时，前一次的回调不能把后一次刚设好的文本抹掉。
var _pop_id: int = 0


func _ready() -> void:
	# 对局场景已经在背后跑起来了，先冻住，等玩家选完模式再继续。
	get_tree().paused = true

	timing_mode.pressed.connect(_on_timing_mode_pressed)
	pure_mode.pressed.connect(_on_pure_mode_pressed)
	human_opponent.pressed.connect(_on_human_opponent_pressed)
	ai_opponent.pressed.connect(_on_ai_opponent_pressed)
	start.pressed.connect(_on_start_pressed)
	plus.pressed.connect(_on_plus_pressed)
	minus.pressed.connect(_on_minus_pressed)


## 显示时长，并让数字抖一下，给出"确实改了"的反馈。
func _update_time_text() -> void:
	_pop_id += 1
	var current_pop: int = _pop_id

	var minute := floori(_duration / 60.0)
	var second := _duration % 60

	time.text = "[center][wave freq=50 amp=80]%d:%02d" % [minute, second]
	await get_tree().create_timer(POP_DURATION).timeout

	if current_pop != _pop_id:
		return

	time.text = "[center]%d:%02d" % [minute, second]


func _on_timing_mode_pressed() -> void:
	adjust_time.visible = true
	information.text = "Timing mode selected"
	_selected_mode = GameMode.TIMED


func _on_pure_mode_pressed() -> void:
	adjust_time.visible = false
	information.text = "Pure mode selected"
	_selected_mode = GameMode.PURE


func _on_human_opponent_pressed() -> void:
	information.text = "Human opponent selected"
	_selected_opponent = Opponent.HUMAN


func _on_ai_opponent_pressed() -> void:
	information.text = "AI opponent selected"
	_selected_opponent = Opponent.AI


func _on_start_pressed() -> void:
	# 先通知 Main 开始（它会把计时和敌人生成挂上），再盖一层遮罩把自己撤掉。
	# 顺序不能反：遮罩铺满需要 0.3 秒，这期间 Main 应该已经在跑了。
	mode_selected.emit(_selected_mode, _selected_opponent, _duration)

	# SceneLoader 是 autoload 单例；裸标识符在逐脚本 --check-only 的会话里编译不过
	# （见 scene_loader.gd 文件头），所以用 /root 路径取，运行期与裸标识符等价。
	await get_node("/root/SceneLoader").cover()
	get_tree().paused = false
	queue_free()


func _on_plus_pressed() -> void:
	_duration += TIME_STEP
	_update_time_text()


func _on_minus_pressed() -> void:
	_duration = maxi(0, _duration - TIME_STEP)
	_update_time_text()
