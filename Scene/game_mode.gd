## 对局模式。
##
## 单独成一个文件，是为了让 Main 和 ModeChoose 引用同一份定义。
## 以前这里是两套表示：一个 bool（game_mode）加一个 String（select_mode），
## 同一个概念有两个来源，改一处必漏一处。枚举只有一份定义。
##
## 用法：
##   var mode: int = GameMode.PURE
##   if mode == GameMode.TIMED:
##
## 为什么用枚举而不是字符串：字符串写错不会报错，枚举写错编辑器立刻标红。
class_name GameMode
enum {
	## 纯净模式：不限时，没有敌人，只分胜负。
	PURE,
	## 限时模式：倒计时结束比分数，期间会刷出敌人。
	TIMED,
}
