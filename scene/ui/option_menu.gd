## 选项面板：切换全屏、开关音乐、返回主菜单。
##
## 它是一个叠在主菜单上面的 CanvasLayer，不是独立场景。
## 所以"返回"只是把自己关掉，底下的主菜单一直在。
##
## 注意：按钮上的文字显示的是"当前状态"，不是"点了会变成什么"。
## 全屏时显示 Fullscreen，静音时显示 Mute Audio。
extends CanvasLayer

const LABEL_FONT := preload("res://assets/fonts/SpaceMono-Bold.ttf")

@onready var controls_guide: ControlsGuide = %ControlsGuide
@onready var color_picker_box: VBoxContainer = %ColorPickerBox
@onready var window_option: Button = %WindowOption
@onready var audio_option: Button = %AudioOption
@onready var back: Button = %Back

var _is_closing: bool = false
var _swatch_buttons: Array[Button] = []


func _ready() -> void:
	window_option.pressed.connect(_on_window_option_pressed)
	audio_option.pressed.connect(_on_audio_option_pressed)
	back.pressed.connect(_on_back_pressed)
	_build_color_picker()
	_refresh_button_texts()
	_refresh_color_swatches()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("exit"):
		# 吃掉这次 ESC，避免同一次按键再被下面的主菜单处理一遍。
		get_tree().root.set_input_as_handled()
		_on_back_pressed()


func _refresh_button_texts() -> void:
	var mode := DisplayServer.window_get_mode()
	window_option.text = "Fullscreen" if mode == DisplayServer.WINDOW_MODE_FULLSCREEN else "Windowed"
	audio_option.text = "Mute Audio" if MusicPlayer.stream_paused else "Normal Audio"


func _on_window_option_pressed() -> void:
	var mode := DisplayServer.window_get_mode()

	if mode != DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	_refresh_button_texts()


func _on_audio_option_pressed() -> void:
	MusicPlayer.stream_paused = not MusicPlayer.stream_paused
	_refresh_button_texts()


func _build_color_picker() -> void:
	var title := Label.new()
	title.text = "SHIP COLOR"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", LABEL_FONT)
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", Color(0.92, 0.90, 0.98, 0.85))
	color_picker_box.add_child(title)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	color_picker_box.add_child(row)

	_swatch_buttons.clear()
	for i in range(Player.COLOR_PRESET_SHIFTS.size()):
		var shift := Player.COLOR_PRESET_SHIFTS[i]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(34, 34)
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(_on_color_swatch_pressed.bind(shift))
		row.add_child(btn)
		_swatch_buttons.append(btn)


func _on_color_swatch_pressed(shift: float) -> void:
	Player.set_player1_hue_shift(shift)
	_refresh_color_swatches()
	controls_guide.refresh_player_color()


func _refresh_color_swatches() -> void:
	var current_shift := Player.get_player1_hue_shift()
	for i in range(_swatch_buttons.size()):
		var btn := _swatch_buttons[i]
		var shift := Player.COLOR_PRESET_SHIFTS[i]
		var col := Player.color_for_hue_shift(shift)
		var is_selected := absf(current_shift - shift) < 0.02
		var normal := _make_swatch_style(col, is_selected, false)
		var hover := _make_swatch_style(col.lightened(0.14), is_selected, true)
		var pressed := _make_swatch_style(col.darkened(0.08), true, true)
		btn.add_theme_stylebox_override("normal", normal)
		btn.add_theme_stylebox_override("hover", hover)
		btn.add_theme_stylebox_override("pressed", pressed)


func _make_swatch_style(fill: Color, selected: bool, hovered: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(8)
	if selected:
		sb.border_color = Color(1.0, 1.0, 1.0, 0.98)
		sb.set_border_width_all(3)
		sb.shadow_color = Color(fill.r, fill.g, fill.b, 0.55)
		sb.shadow_size = 6
	elif hovered:
		sb.border_color = Color(1.0, 1.0, 1.0, 0.65)
		sb.set_border_width_all(2)
	else:
		sb.border_color = Color(0.08, 0.07, 0.14, 0.85)
		sb.set_border_width_all(2)
	return sb


func _on_back_pressed() -> void:
	if _is_closing:
		return
	_is_closing = true

	# 面板就在主菜单上，只要把自己移除，底下露出来的就是主菜单。
	# 不需要重新加载场景，那会多一次无谓的读盘。
	if not await SceneLoader.cover():
		_is_closing = false
		return
	queue_free()
