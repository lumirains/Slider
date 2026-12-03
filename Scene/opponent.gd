## 对手类型。
##
## 单独成一个文件，是为了让 Main 和 ModeChoose 引用同一份定义。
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
	## AI 对手：2P 由 AI 输入源操控（见 ai_input.gd）。
	AI,
}
