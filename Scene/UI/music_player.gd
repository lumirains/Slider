## 背景音乐播放器（autoload 名：MusicPlayer）。
##
## 为什么做成 autoload：切场景不该打断音乐，也不该每次重新解码音频。
## 它是全项目唯一一个跨场景常驻的有状态节点。
##
## 播放模式在 music_player.tscn 里配置：
## - autoplay = true：进游戏就开始放
## - process_mode = ALWAYS：暂停游戏时音乐继续，只有选项菜单里的静音能停住它
## - Timer.wait_time = 3.0：两遍曲子之间的空白间隔
extends AudioStreamPlayer

@onready var timer: Timer = $Timer


func _ready() -> void:
	finished.connect(_on_music_finished)
	timer.timeout.connect(_on_timer_timeout)


## 一遍放完，开始等间隔。
func _on_music_finished() -> void:
	timer.start()


## 间隔结束，从头再放一遍。
func _on_timer_timeout() -> void:
	play()
