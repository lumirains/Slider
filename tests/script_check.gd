## 全量脚本编译检查（永久测试资产，无头运行）：
##   Godot --headless --path <工程目录> --script res://tests/script_check.gd
## 逐个 load() res:// 下的全部 .gd，任何编译失败打印 SCRIPT-CHECK FAIL
## 并以 1 退出；全部通过打印 SCRIPT-CHECK PASS <数量> 并以 0 退出。
## 跑之前先 --import 一遍：class_name 的全局类缓存要靠它生成，
## 新增的 class_name 脚本没 import 就直接查，会被误判成编译失败。
##
## 为什么不用 --check-only：上游已知问题 godotengine/godot#78587——
## --check-only 在 autoload 注册之前就退出，凡是引用 autoload 单例的脚本
## （main.gd 的 SceneLoader、option_menu.gd 的 MusicPlayer 等）都会误报
## "Identifier not found"。--script 起的会话里 autoload 已注册，裸标识符
## 照常解析。不要因为"看着像绕路"把它改回 --check-only。
##
## 负责：编译检查——只 load，不实例化、不进树、不跑逻辑
## 不负责：运行期行为——那由 --quit-after 跑真场景与各功能的 *_check 测试兜底
##
## --script 模式的坑见 music_check.gd 文件头：autoload 在首个 _process 帧
## 才保证就位，所以扫描放在 _process，不在 _initialize。
extends SceneTree

## 不扫描的目录（.godot 是引擎缓存，不是源码）。
const SKIP_DIRS: Array[String] = [".godot"]

var _scripts: Array[String] = []


func _process(_delta: float) -> bool:
	_collect("res://")
	_scripts.sort()

	var failed := false
	for path in _scripts:
		var script: Script = load(path)
		# 坑（负控实测踩出来的）：编译失败的脚本 load() 并不返回 null，
		# 引擎只是把编译错误打到 stderr，拿回来的对象 valid=false、不可实例化。
		# 所以必须用 can_instantiate() 判定，光判 null 会漏过带病脚本。
		if script == null:
			printerr("SCRIPT-CHECK FAIL %s: load 返回 null" % path)
			failed = true
		elif not script.can_instantiate():
			printerr("SCRIPT-CHECK FAIL %s: 编译失败（不可实例化）" % path)
			failed = true

	if failed:
		print("SCRIPT-CHECK FAIL 共检查 %d 个脚本，见上面的编译错误" % _scripts.size())
		quit(1)
	else:
		print("SCRIPT-CHECK PASS %d" % _scripts.size())
		quit(0)
	return true  # 告诉 MainLoop 该退出了


## 递归收集 res:// 下全部 .gd 路径。
func _collect(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return

	for entry in dir.get_directories():
		if entry in SKIP_DIRS or entry.begins_with("."):
			continue
		_collect(dir_path.path_join(entry))

	for entry in dir.get_files():
		if entry.ends_with(".gd") and not entry.begins_with("."):
			_scripts.append(dir_path.path_join(entry))
