## 背景音乐播放器（autoload 名：MusicPlayer）。
##
## 为什么做成 autoload：切场景不该打断音乐，也不该每次重新解码音频。
## 它是全项目唯一一个跨场景常驻的有状态节点。
##
## 负责：
## - 按 PLAYLIST 顺序放歌：一首放完隔 3 秒空白，再放下一首，末尾回绕到第一首
## - 首曲由这里指定并播放（不靠 autoplay）
##
## 不负责：
## - 静音开关（option_menu.gd 直接拨 stream_paused）
## - 挑歌策略：没有随机、没有断点记忆，顺序循环就是全部规则
##
## 约束：
## - process_mode = ALWAYS（在 tscn 里配置）：游戏暂停时音乐不断
## - 切歌逻辑只认下标、不认具体曲目：歌单增删只改 PLAYLIST，这里不用动
extends AudioStreamPlayer

## 歌单：按这个顺序循环播放，新歌在末尾追加即可。
const PLAYLIST: Array[AudioStream] = [
	preload("res://assets/Circuit Duel.mp3"),
	preload("res://assets/Systems Online.mp3"),
	preload("res://assets/Silent Standoff.mp3"),
]

@onready var timer: Timer = $Timer

## 当前曲目在 PLAYLIST 里的下标。
var _track_index := 0


func _ready() -> void:
	# autoplay 配在 null 流上会在场景加载时报错，所以 tscn 里不开 autoplay，
	# 首曲在这里指定并开始放。
	stream = PLAYLIST[_track_index]
	play()
	finished.connect(_on_music_finished)
	timer.timeout.connect(_on_timer_timeout)


## 一曲放完，开始等曲间空白。
func _on_music_finished() -> void:
	timer.start()


## 曲间空白结束：下标 +1 取模回绕，换 stream 从头放下一首。
## 这是全脚本唯一的切歌入口，tests/music_check.gd 直接调它验证回绕。
func _on_timer_timeout() -> void:
	_track_index = (_track_index + 1) % PLAYLIST.size()
	stream = PLAYLIST[_track_index]
	play()
