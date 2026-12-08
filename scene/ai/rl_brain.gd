## 纯 GDScript 强化学习策略大脑：加载导出的轻量 JSON MLP 权重并离线推理。
##
## 负责：
## - 继承 AiBrainBase，与 RuleBrain 共享完全一致的 AiInput / AiFlightController 管道
## - 加载由 rl/export_weights.py 导出的全连接网络权重（支持任意隐藏层数，激活函数 tanh/relu）
## - 零外部依赖：不依赖 Python、C#/.NET 或插件，桌面端与 Web 导出均可直接运行
##
## 不负责：
## - 在线训练通信（由 tests/rl_server.gd 承担）
## - 观测向量定义（统一复用 AiObsEncoder，防止训练与推理口径漂移）
class_name RlBrain
extends AiBrainBase

const DEFAULT_WEIGHTS_PATH := "res://scene/ai/weights/ppo_policy.json"

## 静态权重缓存（path -> {"obs_dim": int, "use_powerups": bool, "layers": Array[Dictionary]}），
## 8 AI 混战与复活重建共享同一份只读只解析一次的权重数组，零重复磁盘 IO 与内存开销。
static var _weight_cache: Dictionary = {}

## 是否启用共享飞控层（惯性补偿 + 向心牵引），需与训练时保持一致。
var use_steering: bool = true
## 该权重是否在开启增益球的环境中训练。false 时将观测向量中的增益球槽位清零，
## 避免把未训练过的随机初始权重激活噪声注入网络。
var use_powerups: bool = false

## 每层存储 {"w": PackedFloat32Array, "b": PackedFloat32Array, "in_dim": int, "out_dim": int, "act": String}
var _layers: Array[Dictionary] = []
var _obs_dim: int = AiObsEncoder.OBS_DIM
var _last_label: String = ""


func _init(weights_path: String = "") -> void:
	if not weights_path.is_empty():
		load_weights(weights_path)


func is_loaded() -> bool:
	return not _layers.is_empty()


## 从 JSON 权重文件加载 MLP 参数（命中静态缓存时零解析开销）。返回是否加载成功。
func load_weights(path: String) -> bool:
	_layers.clear()
	if _weight_cache.has(path):
		var cached: Dictionary = _weight_cache[path]
		_obs_dim = int(cached["obs_dim"])
		use_powerups = bool(cached["use_powerups"])
		_layers = cached["layers"]
		return not _layers.is_empty()

	if not FileAccess.file_exists(path):
		push_warning("RlBrain: 权重文件不存在: %s" % path)
		return false

	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_warning("RlBrain: 权重 JSON 格式非法: %s" % path)
		return false

	var data: Dictionary = parsed
	_obs_dim = int(data.get("obs_dim", AiObsEncoder.OBS_DIM))
	use_powerups = bool(data.get("use_powerups", false))
	var raw_layers: Variant = data.get("layers", [])
	if not (raw_layers is Array) or (raw_layers as Array).is_empty():
		push_warning("RlBrain: 权重缺少 layers 数组: %s" % path)
		return false

	for item in raw_layers:
		if not (item is Dictionary):
			_layers.clear()
			return false
		var layer_dict: Dictionary = item
		var weights_2d: Array = layer_dict.get("w", [])
		var bias_arr: Array = layer_dict.get("b", [])
		var out_dim := weights_2d.size()
		if out_dim == 0 or bias_arr.size() != out_dim:
			_layers.clear()
			return false
		var in_dim := (weights_2d[0] as Array).size()

		var flat_w := PackedFloat32Array()
		flat_w.resize(out_dim * in_dim)
		var idx := 0
		for row in weights_2d:
			for val in (row as Array):
				flat_w[idx] = float(val)
				idx += 1

		var flat_b := PackedFloat32Array()
		flat_b.resize(out_dim)
		for o in range(out_dim):
			flat_b[o] = float(bias_arr[o])

		_layers.append({
			"w": flat_w,
			"b": flat_b,
			"in_dim": in_dim,
			"out_dim": out_dim,
			"act": String(layer_dict.get("activation", "none")),
		})

	_weight_cache[path] = {
		"obs_dim": _obs_dim,
		"use_powerups": use_powerups,
		"layers": _layers,
	}
	return true


func decide(snap: AiSnapshot, _dt: float) -> AiAction:
	if _layers.is_empty():
		return AiAction.new()

	var obs := AiObsEncoder.encode(snap, arena)
	if not use_powerups and obs.size() >= 20:
		obs[17] = 0.0
		obs[18] = 0.0
		obs[19] = 0.0
	var logits := _forward(obs)
	var best_action := _argmax(logits)
	var action := AiObsEncoder.decode_action(best_action, snap, use_steering)

	if action.state_label != _last_label:
		if not _last_label.is_empty():
			state_changed.emit(_last_label, action.state_label, snap.time)
		_last_label = action.state_label

	return action


## 纯 GDScript 全连接前向推理（可无缝替换为可选 GDExtension 后端）。
func _forward(input_vec: PackedFloat32Array) -> PackedFloat32Array:
	var x := input_vec
	for layer in _layers:
		var w: PackedFloat32Array = layer["w"]
		var b: PackedFloat32Array = layer["b"]
		var in_dim: int = layer["in_dim"]
		var out_dim: int = layer["out_dim"]
		var act: String = layer["act"]

		var y := PackedFloat32Array()
		y.resize(out_dim)
		for o in range(out_dim):
			var acc := b[o]
			var row_offset := o * in_dim
			for i in range(in_dim):
				acc += w[row_offset + i] * x[i]
			if act == "tanh":
				acc = tanh(acc)
			elif act == "relu":
				acc = maxf(acc, 0.0)
			y[o] = acc
		x = y
	return x


static func _argmax(values: PackedFloat32Array) -> int:
	if values.is_empty():
		return 0
	var best_idx := 0
	var best_val := values[0]
	for i in range(1, values.size()):
		if values[i] > best_val:
			best_val = values[i]
			best_idx = i
	return best_idx
