## AI 大脑抽象基类：吃只读世界快照（AiSnapshot），吐单拍行动（AiAction）。
##
## 负责：
## - 定义所有可插拔大脑（规则状态机 RuleBrain、未来 RL 策略 RlBrain 等）的统一接口
## - 声明通用的状态切换信号 state_changed，供 AiInput 转交给决策日志
##
## 不负责：
## - 接触任何场景树节点（大脑必须是纯 RefCounted 逻辑，才能在无头训练与压测中自由复用）
## - 感知节拍、反应延迟回放、冲刺一次性消费（统一由 AiInput 负责）
class_name AiBrainBase
extends RefCounted

## 大脑内部状态/意图切换时发出。label 为可读名称，at_time 为 AI 时间轴秒数。
signal state_changed(from_label: String, to_label: String, at_time: float)

## 场地范围（世界坐标，已内收留白），由 AiInput 在 reset() 时注入。
var arena: Rect2 = Rect2()
## 随机源，由 AiInput 注入（同 seed 同结果）。
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
## 难度参数组，由 AiInput 注入。
var difficulty: AiDifficulty = AiDifficulty.new()


## 重置大脑内部状态并注入环境参数。AiInput._ready() 会调用一次，
## 未来 RL 环境跨回合重置也可直接复用本方法。
func reset(p_arena: Rect2, p_rng: RandomNumberGenerator = null,
		p_difficulty: AiDifficulty = null) -> void:
	arena = p_arena
	if p_rng != null:
		rng = p_rng
	if p_difficulty != null:
		difficulty = p_difficulty


## 每拍决策入口（子类必须重写）。
## snap：经过反应延迟回放的只读快照；dt：距上一拍的 AI 时间间隔（秒）。
func decide(_snap: AiSnapshot, _dt: float) -> AiAction:
	return AiAction.new()
