## 全局转场服务（autoload 名：SceneLoader）。
##
## 为什么需要它：
## "铺一层遮罩 → 等遮罩盖满 → 切换场景" 这段流程，在主菜单、模式选择、
## 暂停菜单、对局退出四处都要用。复制四遍的后果是四处会慢慢走形，
## 改一处忘三处。放在这里只写一次。
##
## 用法：
##   SceneLoader.change_to("res://scene/main.tscn")   # 盖满后切场景
##   await SceneLoader.cover()                          # 只要遮罩，不切场景
##
## 注意：SceneLoader 是 autoload 单例，裸标识符只在 autoload 已注册的会话里
## 能编译。逐脚本 --check-only 在 autoload 注册之前就退出，对引用它的脚本
## 会误报 "Identifier not found"（上游 godotengine/godot#78587）。所以全量
## 编译检查走 res://tests/script_check.gd（--script 会话里 autoload 已就位），
## 不要把引用了 autoload 的脚本拿去 --check-only 单测。
##
## 不负责：决定切到哪个场景（由调用方决定）。
extends Node

const OVERLAY_SCENE := preload("res://scene/ui/change_scene.tscn")

var _is_transitioning: bool = false


## 播一次遮罩并等它完全盖满，然后返回 true；若正在转场中则忽略本次调用返回 false。
## 用于"留在当前场景，只是换界面"的场合，例如在主菜单上叠一层选项面板。
func cover() -> bool:
	if _is_transitioning:
		return false
	_is_transitioning = true

	var overlay: SceneTransitionOverlay = OVERLAY_SCENE.instantiate()

	# 挂在 root 而不是当前场景下面：当前场景马上就要被换掉了，
	# 挂它下面的话遮罩会跟着一起消失，正好露出切换那一帧的空白。
	get_tree().root.add_child(overlay)

	await overlay.change_scene_ready
	_is_transitioning = false
	return true


## 盖满遮罩后切换到 scene_path。调用方不需要 await，本函数自己会走完。
func change_to(scene_path: String) -> void:
	if not await cover():
		return
	Engine.time_scale = 1.0
	if ForeGround != null and ForeGround.has_method("reset_effects"):
		ForeGround.reset_effects()
	get_tree().change_scene_to_file(scene_path)
