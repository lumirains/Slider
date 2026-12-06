## 主菜单：开始对局、打开选项、退出游戏。
##
## 这是整个项目最薄的入口，想理解这个仓库可以从这里开始：
## 它只做三件事——把按钮接上回调、把鼠标放出来、把玩家送去该去的地方。
extends Node2D

## 选项面板场景，由 main_menu.tscn 指定。
@export var option_menu_scene: PackedScene

@onready var start: Button = %Start
@onready var quit: Button = %Quit
@onready var option: Button = %Option


func _ready() -> void:
	# 菜单里要用鼠标点按钮，从对局退回主菜单时鼠标是隐藏的，这里恢复。
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	start.pressed.connect(_on_start_pressed)
	quit.pressed.connect(_on_quit_pressed)
	option.pressed.connect(_on_option_pressed)
	if OS.has_feature("web"):
		quit.visible = false


func _on_start_pressed() -> void:
	SceneLoader.change_to("res://scene/main.tscn")


func _on_quit_pressed() -> void:
	get_tree().quit()


func _on_option_pressed() -> void:
	# 先铺遮罩，等屏幕变成纯色再把选项面板叠上来，
	# 否则玩家会看到面板"啪"地一下出现。
	if not await SceneLoader.cover():
		return

	var option_menu_instance: CanvasLayer = option_menu_scene.instantiate()
	add_child(option_menu_instance)
