## 暂停菜单：按暂停键继续，按退出键回主菜单。
##
## 由 Main 在收到暂停输入时实例化并挂到自己下面，所以它在场景树里
## 只有一个，_has_pause_menu() 也是靠这一点判断的。
##
## 约束：
## - _ready 里把整棵树暂停，所以 pause_menu.tscn 的根节点必须设
##   process_mode = ALWAYS，否则自己也会被暂停，按键没反应。
## - 继续/退出都必须先把 paused 关掉再走，否则新场景一开场就是冻结的。
class_name PauseMenu
extends CanvasLayer

func _ready() -> void:
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		# 吃掉这次按键，不然 Main 那边也会收到，立刻又弹出一个菜单。
		get_tree().root.set_input_as_handled()
		back_to_game()

	if event.is_action_pressed("exit"):
		get_tree().root.set_input_as_handled()
		back_to_menu()


func back_to_game() -> void:
	get_tree().paused = false
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
	queue_free()


func back_to_menu() -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	if ForeGround != null and ForeGround.has_method("reset_effects"):
		ForeGround.reset_effects()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	SceneLoader.change_to("res://scene/ui/main_menu.tscn")
