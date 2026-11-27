## 选项面板：切换全屏、开关音乐、返回主菜单。
##
## 它是一个叠在主菜单上面的 CanvasLayer，不是独立场景。
## 所以"返回"只是把自己关掉，底下的主菜单一直在。
##
## 注意：按钮上的文字显示的是"当前状态"，不是"点了会变成什么"。
## 全屏时显示 Fullscreen，静音时显示 Mute Audio。
extends CanvasLayer

@onready var window_option: Button = %WindowOption
@onready var audio_option: Button = %AudioOption
@onready var back: Button = %Back

var _is_muted: bool = false


func _ready() -> void:
	window_option.pressed.connect(_on_window_option_pressed)
	audio_option.pressed.connect(_on_audio_option_pressed)
	back.pressed.connect(_on_back_pressed)


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		# 吃掉这次 ESC，避免同一次按键再被下面的主菜单或对局处理一遍。
		get_tree().root.set_input_as_handled()
		_on_back_pressed()


func _on_window_option_pressed() -> void:
	var mode := DisplayServer.window_get_mode()

	if mode != DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		window_option.text = "Fullscreen"
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		window_option.text = "Windowed"


func _on_audio_option_pressed() -> void:
	_is_muted = not _is_muted

	if _is_muted:
		audio_option.text = "Mute Audio"
		MusicPlayer.stream_paused = true
	else:
		audio_option.text = "Normal Audio"
		MusicPlayer.stream_paused = false


func _on_back_pressed() -> void:
	# 面板就在主菜单上，只要把自己移除，底下露出来的就是主菜单。
	# 不需要重新加载场景，那会多一次无谓的读盘。
	await SceneLoader.cover()
	queue_free()
