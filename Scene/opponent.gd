## 对手类型。
##
## 单独成一个文件，是为了让 Main 和 ModeChoose 引用同一份定义。
## 它和 GameMode 是两个独立的维度：GameMode 说"这局怎么算赢"，
## Opponent 说"对面是谁"。两维正交，不要合并成 PURE_AI / TIMED_AI
## 这种枚举爆炸——任何一维加选项，合并后的组合数都会成倍涨。
##
## 用法：
##   var opponent: int = Opponent.HUMAN
##   if opponent == Opponent.AI:
##
## 为什么用枚举而不是字符串：字符串写错不会报错，枚举写错编辑器立刻标红。
class_name Opponent
enum {
	## 人类对手：2P 由第二个人用自己的键位操控。
	HUMAN,
	## AI 对手：2P 由 AI 输入源操控（本阶段是桩 ai_input.gd，真 AI 见 ROADMAP 第 3 节）。
	AI,
}
