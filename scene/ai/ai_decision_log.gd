## AI 决策日志：把一局里双方 AI 的状态切换按时间戳落盘，供赛后回放决策链。
##
## 负责：
## - 一局一个实例、一个文件：追加 "时间 P1 STRAFE->CHARGE" 一类的行
## - 文件头记当局的种子与模式——凭 seed 可以单独复现这一局
##   （自动对战 runner 每局种子 = 基础 seed + 局号，见 tests/ai_bench.gd）
## - 写不进 res://logs/（导出包里 res:// 只读）时退回 user://logs/
##
## 不负责：
## - 什么时候记：AiBrain 发 state_changed 信号、AiInput 转交，本类只落盘
## - 日志的清理：文件由运行方（.gitignore 的 logs/）兜着，不自动删
##
## 约束：
## - 只追加不重写；FileAccess 随本实例释放时关闭并落盘，无需显式 close
## - 行里的时间戳全部是 AI 时间轴（物理帧累计秒，暂停不走），
##   墙钟时间只出现在文件名上——决策链本身跨机可复现
class_name AiDecisionLog
extends RefCounted

## res://logs/ 建不出来时（导出包）的退路。
const FALLBACK_DIR := "user://logs"

# 文件名自增序号：同一墙钟秒内建多份（自动对战连跑多局）也不重名。
static var _serial := 0

## 打开的日志文件。null = 目录建不出来，整条链路静默停用（日志不是关键路径）。
var _file: FileAccess


## match_seed 写进文件头（用 main 播种后的实际值，随机对局也能复现）。
func _init(match_seed: int, mode_name: String) -> void:
	_file = _open_log_file()
	if _file == null:
		return

	_file.store_line("# slider AI 决策日志 | seed=%d | mode=%s | 行格式: AI秒 P编号 原状态->新状态"
			% [match_seed, mode_name])
	# AI 秒是每个 AI 自己的时间轴（物理帧累计，暂停不走）；它死后随新输入源
	# 归零，所以同一文件里两边的秒数不共轴——按行序读就是事件真实顺序，
	# 单看某一边就是它自己的决策链。
	_file.store_line("# 时间戳说明：AI 秒按各自输入源计（重生归零），跨玩家对齐看行序")


## 追加一条状态切换。side 直接用玩家编号（1/2），格式化成本类的事。
func append(player_id: int, from_state: String, to_state: String, at_time: float) -> void:
	if _file == null:
		return

	_file.store_line("%.3f P%d %s->%s" % [at_time, player_id, from_state, to_state])


## 显式收口（正常情况下随实例释放自动落盘，给想提前刷盘的调用方备用）。
func close() -> void:
	if _file == null:
		return

	_file.close()
	_file = null


## 建目录并打开本局的日志文件：先试 res://logs/（编辑器/源码运行可写），
## 失败退 user://logs/（导出包）。再失败返回 null，调用方按停用处理。
func _open_log_file() -> FileAccess:
	_serial += 1

	var stamp := Time.get_datetime_string_from_system().replace("-", "").replace(":", "").replace("T", "_")
	var file_name := "ai_decisions_%s_%03d.log" % [stamp, _serial]

	DirAccess.make_dir_recursive_absolute("res://logs")
	var file := FileAccess.open("res://logs".path_join(file_name), FileAccess.WRITE)
	if file != null:
		return file

	DirAccess.make_dir_recursive_absolute(FALLBACK_DIR)
	return FileAccess.open(FALLBACK_DIR.path_join(file_name), FileAccess.WRITE)
