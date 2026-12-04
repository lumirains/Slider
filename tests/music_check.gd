## BGM 歌单每轮洗牌顺序播放的永久测试资产（无头运行）：
##   Godot --headless --path <工程目录> --script res://tests/music_check.gd
## 全部通过打印 MUSIC-CHECK PASS 并以 0 退出；任何一条失败打印
## MUSIC-CHECK FAIL 并以 1 退出。
##
## 测的是 music_player.gd 的切歌机制：歌单长度、每轮不重复覆盖全部曲目、
## 放完一轮后重新洗牌进入下一轮，以及跨轮边界不连放同一首歌。
## 计时器本身（3 秒空白）不在这里测——那测的是引擎，不是我们的代码。
##
## --script 模式的两个坑，实测踩出来的，别"顺手改回去"：
## - 场景不能在常量里 preload：该场景同时是 MusicPlayer autoload 的实体，
##   --script 模式下引擎仍会注册 autoload，脚本编译期的 preload 和
##   autoload 的加载撞在同一路径上，场景直接残废（node count is 0）。
##   要在运行期 load()。
## - 树相关的事不能在 _initialize 里做：root 要等 SceneTree::initialize
##   的后半段才进树，_initialize 里 add_child 只挂不进树，_ready 不触发。
##   挪到首个 _process 帧：那时 autoload 已就位、root 已在树中。
##
## 退出时 ObjectDB 泄漏告警是 --script 模式的已知痕迹，不是本测试漏了清理：
## 泄的是 AudioServer 播放队列里的 AudioStreamPlaybackMP3 和 PLAYLIST 常量
## 持有的 AudioStreamMP3（强制退出时引擎收尾顺序导致），无节点级泄漏。
## 判定只看 MUSIC-CHECK 和退出码。
extends SceneTree

var _failures := 0


func _process(_delta: float) -> bool:
	# 保持无类型：下面要访问脚本成员（PLAYLIST、_on_timer_timeout），
	# 实例标成 AudioStreamPlayer 会让静态分析看不到这些脚本成员。
	var player = load("res://scene/ui/music_player.tscn").instantiate()
	player.name = "TestMusicPlayer"  # 避开与 autoload 实例（MusicPlayer）同名
	root.add_child(player)  # 进树触发 _ready：洗牌并指定首曲 play()

	var total: int = player.PLAYLIST.size()
	_check(total == 6, "PLAYLIST 应有 6 首，实际 %d 首" % total)

	# 第 1 轮：进树首曲 + 切歌 5 次，应无重复覆盖全部 6 首。
	var round_1 := _collect_round(player, total, false)
	_verify_round(round_1, player.PLAYLIST, "第 1 轮")

	# 第 2 轮：再切歌 6 次，首曲不能与第 1 轮末曲相同，且再次无重复覆盖全部 6 首。
	var round_2 := _collect_round(player, total, true)
	_check(round_2[0] != round_1[total - 1], "跨轮边界首曲不应与上一轮末曲相同")
	_verify_round(round_2, player.PLAYLIST, "第 2 轮")

	# 同步 stop + free 而不是 queue_free：quit() 会跳过本帧剩余处理，
	# 队列里的删除执行不到；不 stop 的话播放对象也会挂到退出报泄漏上。
	player.stop()
	player.free()

	if _failures == 0:
		print("MUSIC-CHECK PASS")
		quit(0)
	else:
		print("MUSIC-CHECK FAIL")
		quit(1)
	return true  # 告诉 MainLoop 该退出了


func _collect_round(player: Object, total: int, advance_first: bool) -> Array[AudioStream]:
	var tracks: Array[AudioStream] = []
	for i in total:
		if i > 0 or advance_first:
			player._on_timer_timeout()
		tracks.append(player.stream)
	return tracks


func _verify_round(tracks: Array[AudioStream], playlist: Array, label: String) -> void:
	var unique: Array[AudioStream] = []
	for s in tracks:
		if playlist.has(s) and not unique.has(s):
			unique.append(s)

	_check(unique.size() == playlist.size(),
			"%s应无重复播放全部 %d 首歌，实际覆盖 %d 首" % [label, playlist.size(), unique.size()])


func _check(condition: bool, message: String) -> void:
	if condition:
		print("  ok: ", message)
	else:
		print("  not ok: ", message)
		_failures += 1
