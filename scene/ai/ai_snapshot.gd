## AI 感知快照：某一拍感知看到的世界的只读记录（纯数据，无行为）。
##
## 负责：
## - 承载一次感知的全部结果：双方位置/速度/朝向/冲刺冷却/致命状态、"是否处于对手冲刺路径上"
##
## 不负责：
## - 任何计算与决策：派生量（如双方距离）由消费方现算，不存第二份，
##   免得和字段打架（TASTE 反模式 3）
## - 视野过滤：看不见的东西根本不会出现在快照里
##
## 约束：
## - 对消费方只读：每拍由 AiPerception 新建一份，决策与行动不得改写字段
## - opponent_* 三组字段在"这拍没看见对手"时是最后目击值
##   （速度归零、朝向保持）；对手节点缺席（死亡到复活的窗口）与
##   "活着但没看见"同语义，绝不允许退回字段默认零值——
##   否则决策会把目标点算到场地左上角。消费方必须用 opponent_seen
##   区分实时与记忆
class_name AiSnapshot
extends RefCounted

## 本拍对应的 AI 时间轴（物理帧累计秒，暂停不走，见 ai_input.gd）。
var time: float = 0.0

# —— 自己：永远已知 ——

var self_position: Vector2 = Vector2.ZERO
var self_velocity: Vector2 = Vector2.ZERO
## 自身朝向（单位向量）。头部朝向由速度方向决定，慢速时保持上一拍。
var self_facing: Vector2 = Vector2.UP
## 自身极速，单位 px/s。决策用它估算"我多久能到"。
var self_max_speed: float = 0.0
var self_is_dead: bool = false
## 自身冲刺剩余冷却秒数（0.0 表示冲刺就绪且机动未受惩罚）。
var self_dash_cooldown: float = 0.0
## 自身船头当前是否具备击杀判定（达速、冲刺或持有暴走超频增益时为 true）。
var self_is_lethal: bool = false
## 自身当前是否处于无敌状态（冲刺、护盾或重生保护期间为 true）。
var self_is_invulnerable: bool = false
## 自身当前是否持有金色超频冲刺增益（激光列车）。
var self_has_super_dash: bool = false

# —— 对手：上帝视角全图感知 ——

## 这拍是否真的看见对手。false 时下面是记忆值，不是实时值。
var opponent_seen: bool = false
## 对手节点存在且没死。与"看见"无关：死了但没消失的尸体不算活对手。
var opponent_is_alive: bool = false
## 看见时是实时位置，没看见时是最后目击位置。
var opponent_position: Vector2 = Vector2.ZERO
## 看见时是实时速度，没看见时恒为零（记忆里的人不会动）。
var opponent_velocity: Vector2 = Vector2.ZERO
var opponent_facing: Vector2 = Vector2.UP
## 对手冲刺剩余冷却秒数（0.0 表示对手冲刺就绪）。
var opponent_dash_cooldown: float = 0.0
## 对手船头当前是否具备击杀判定（达速、冲刺或持有暴走超频增益时为 true）。
var opponent_is_lethal: bool = false
## 对手当前是否处于无敌状态（冲刺、护盾或重生保护期间为 true）。
var opponent_is_invulnerable: bool = false
## 对手当前是否持有金色超频冲刺增益（激光列车）。
var opponent_has_super_dash: bool = false
## 自己是否处于对手冲刺路径上（对手顶头高速瞄着我，或贴脸朝向我）。
var in_opponent_dash_path: bool = false

## 场地内最近的可拾取增益球。
var has_powerup: bool = false
var powerup_position: Vector2 = Vector2.ZERO
var powerup_distance: float = INF


## 双方的实时距离。没看见对手时是"到最后目击位置"的距离。
func opponent_distance() -> float:
	return self_position.distance_to(opponent_position)
