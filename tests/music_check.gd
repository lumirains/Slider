## BGM 歌单循环的永久测试资产（无头运行）：
##   Godot --headless --path <工程目录> --script res://tests/music_check.gd
## 全部通过打印 MUSIC-CHECK PASS 并以 0 退出；任何一条失败打印
## MUSIC-CHECK FAIL 并以 1 退出。
##
## 测的是 music_player.gd 的切歌机制：歌单长度、首曲指定、
## _on_timer_timeout 顺序推进且末尾回绕。计时器本身（3 秒空白）
## 不在这里测——那测的是引擎，不是我们的代码。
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
	var player = load("res://Scene/UI/music_player.tscn").instantiate()
	player.name = "TestMusicPlayer"  # 避开与 autoload 实例（MusicPlayer）同名
	root.add_child(player)  # 进树触发 _ready：指定首曲并 play()

	_check(player.PLAYLIST.size() == 3,
			"PLAYLIST 应有 3 首，实际 %d 首" % player.PLAYLIST.size())
	_check(player.stream == player.PLAYLIST[0],
			"进树后首曲应是 PLAYLIST[0]（Circuit Duel）")

	# 连切三次：应依次经过第 2、3 首，第三次回绕到第 1 首。
	for i in 3:
		player._on_timer_timeout()
		var expected_index: int = (i + 1) % player.PLAYLIST.size()
		_check(player.stream == player.PLAYLIST[expected_index],
				"第 %d 次切歌后应是 PLAYLIST[%d]" % [i + 1, expected_index])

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


func _check(condition: bool, message: String) -> void:
	if condition:
		print("  ok: ", message)
	else:
		print("  not ok: ", message)
		_failures += 1
