## AI 难度参数组：一份数据描述一档难度，不存在"三份 AI 代码"。
##
## 负责：
## - 声明规则 AI 的全部可调参数；字段默认值就是"中等"难度，
##   new() 出来直接能跑（AiInput 的 difficulty 字段默认用它）
## - 提供三档预设（easy / normal / hard），全部走同一套感知与决策逻辑
##
## 不负责：
## - 参数怎么被消费：反应延迟与提前量在 AiInput / AiBrain 里取用，
##   瞄准误差与冲刺距离在 AiBrain 里取用
## - 运行中动态换难度：想要难度渐变，给 AiInput.difficulty 换一个实例即可
##
## 约束：
## - 新增参数必须给默认值，保证 new() 出来就是完整可用的中等难度
## - 单位写在行内注释里（秒 / px / 度），消费方只做一次换算、不做第二次解释
class_name AiDifficulty
extends Resource

@export_group("反应延迟")

## AI 看到的世界比真实世界慢这么多秒（快照缓冲按它回放，见 ai_input.gd）。
## 感知节拍是 0.1 秒一份，设得比 0.1 小不会有额外收益。
@export var reaction_delay: float = 0.18

@export_group("瞄准")

## 瞄准误差（度）：预测接触点会绕自身叠加 ± 这个范围内的随机偏角。
## 0 表示永远精确指向。内部使用时换算成弧度，只在 AiBrain 换一次。
@export_range(0.0, 45.0, 0.5) var aim_error_degrees: float = 6.0

## 提前量系数：预测接触点 = 对手位置 + 对手速度 × (距离 / 自身极速) × 它。
## 1.0 是理论完美提前量；偏低会追着对手刚离开的位置跑。
@export_range(0.0, 1.5, 0.05) var lead_scale: float = 0.8

@export_group("冲刺")

## 触发冲刺的距离，单位 px。冲刺实际滑行约 240px（见 player.gd 的
## DASH_BOOST/RECOVER 常量），触发距离比它大一点才够得着头。
@export var dash_trigger_distance: float = 260.0

@export_group("进攻倾向")

## 0 = 保守（多绕圈、乐意捡分），1 = 激进（死盯对手）。
## 它影响三处：STRAFE 触发距离、COLLECT 进入阈值、（间接的）绕圈频率。
@export_range(0.0, 1.0, 0.05) var aggression: float = 0.5


## 简单：反应慢、瞄不准、提前量跟不上、不爱冲刺也不爱捡分。
static func make_easy() -> AiDifficulty:
	var difficulty := AiDifficulty.new()
	difficulty.reaction_delay = 0.30
	difficulty.aim_error_degrees = 14.0
	difficulty.lead_scale = 0.4
	difficulty.dash_trigger_distance = 200.0
	difficulty.aggression = 0.25
	return difficulty


## 中等：与字段默认值一致，单独给出是为了让"三档"在调用处对称。
static func make_normal() -> AiDifficulty:
	return AiDifficulty.new()


## 困难：反应快、瞄得准、提前量几乎完美、冲刺更远也更凶。
static func make_hard() -> AiDifficulty:
	var difficulty := AiDifficulty.new()
	difficulty.reaction_delay = 0.08
	difficulty.aim_error_degrees = 2.0
	difficulty.lead_scale = 1.0
	difficulty.dash_trigger_distance = 320.0
	difficulty.aggression = 0.8
	return difficulty


## 性格 1（激进抢攻 Rusher）：高进攻、远距果断出剑、少骗招，负责主动开团搅局。
static func make_rusher() -> AiDifficulty:
	var difficulty := AiDifficulty.new()
	difficulty.reaction_delay = 0.14
	difficulty.aim_error_degrees = 5.5
	difficulty.lead_scale = 0.85
	difficulty.dash_trigger_distance = 300.0
	difficulty.aggression = 0.88
	return difficulty


## 性格 2（稳健反打 Counter）：低进攻、高骗招概率、偏好绕侧诱骗对手交冲刺后反杀。
static func make_counter() -> AiDifficulty:
	var difficulty := AiDifficulty.new()
	difficulty.reaction_delay = 0.14
	difficulty.aim_error_degrees = 4.0
	difficulty.lead_scale = 0.9
	difficulty.dash_trigger_distance = 245.0
	difficulty.aggression = 0.2
	return difficulty


## 性格 3（游击收割 Skirmisher）：均衡进攻、高提前量精度，擅长外围游走抓冷却虚弱目标。
static func make_skirmisher() -> AiDifficulty:
	var difficulty := AiDifficulty.new()
	difficulty.reaction_delay = 0.16
	difficulty.aim_error_degrees = 3.5
	difficulty.lead_scale = 1.0
	difficulty.dash_trigger_distance = 270.0
	difficulty.aggression = 0.5
	return difficulty


## 多 AI 混战按编号轮流分配三种性格（1/4 激进、2/5 反打、3/6 游击）。
static func make_brawl_persona(player_id: int) -> AiDifficulty:
	match (player_id - 1) % 3:
		0:
			return make_rusher()
		1:
			return make_counter()
		_:
			return make_skirmisher()
