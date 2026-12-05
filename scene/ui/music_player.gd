## 背景音乐播放器（autoload 名：MusicPlayer）。
##
## 为什么做成 autoload：切场景不该打断音乐，也不该每次重新解码音频。
## 它是全项目唯一一个跨场景常驻的有状态节点。
##
## 负责：
## - 每次启动游戏先将 PLAYLIST 随机洗牌，再按该顺序逐首播放（一首放完隔 3 秒空白）
## - 整轮全部放完后重新洗牌进入下一轮，且跨轮衔接避免连播同一首
##
## 不负责：
## - 静音开关（option_menu.gd 直接拨 stream_paused）
##
## 约束：
## - process_mode = ALWAYS（在 tscn 里配置）：游戏暂停时音乐不断
## - 切歌逻辑只认播放队列下标、不认具体曲目：歌单增删只改 PLAYLIST，这里不用动
extends AudioStreamPlayer

## 歌单：新歌在末尾追加即可，每轮播放前会基于它随机洗牌生成播放队列。
const PLAYLIST: Array[AudioStream] = [
	preload("res://assets/audio/Circuit Duel.mp3"),
	preload("res://assets/audio/Orbital Glide.mp3"),
	preload("res://assets/audio/Zero-G Duel.mp3"),
	preload("res://assets/audio/Systems Online.mp3"),
	preload("res://assets/audio/Deep Space Drift.mp3"),
	preload("res://assets/audio/Silent Standoff.mp3"),
]

@onready var timer: Timer = $Timer

var _rng := RandomNumberGenerator.new()
var _queue: Array[AudioStream] = []
## 当前曲目在 _queue 里的下标。
var _track_index := 0


func _ready() -> void:
	# autoplay 配在 null 流上会在场景加载时报错，所以 tscn 里不开 autoplay，
	# 这里随机排好首轮队列后指定第一首并播放。
	_rng.randomize()
	_refill_queue(null)
	_track_index = 0
	stream = _queue[_track_index]
	play()
	finished.connect(_on_music_finished)
	timer.timeout.connect(_on_timer_timeout)


## 用 Fisher-Yates 洗牌生成新一轮顺序播放队列；
## 若上一轮最后一首与新一轮第一首撞车，与后续随机位置交换，避免跨轮连放同一首。
func _refill_queue(last_stream: AudioStream) -> void:
	_queue = PLAYLIST.duplicate()
	for i in range(_queue.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp: AudioStream = _queue[i]
		_queue[i] = _queue[j]
		_queue[j] = tmp

	if _queue.size() > 1 and last_stream != null and _queue[0] == last_stream:
		var swap_index := _rng.randi_range(1, _queue.size() - 1)
		var first: AudioStream = _queue[0]
		_queue[0] = _queue[swap_index]
		_queue[swap_index] = first


## 一曲放完，开始等曲间空白。
func _on_music_finished() -> void:
	timer.start()


## 曲间空白结束：按本轮顺序推进到下一首；放完一整轮后重新洗牌开启下一轮。
## 这是全脚本唯一的切歌入口，tests/music_check.gd 直接调它验证轮内全覆盖与跨轮重启。
func _on_timer_timeout() -> void:
	_track_index += 1
	if _track_index >= _queue.size():
		var prev_stream := stream
		_refill_queue(prev_stream)
		_track_index = 0

	stream = _queue[_track_index]
	play()
