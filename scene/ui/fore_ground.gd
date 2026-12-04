## 全局 CRT 后处理层控制器（Autoload: ForeGround）。
##
## 负责：
## - 保存 CRT 材质的原始基础参数，提供有张力的短暂冲击特效（色散、扫描错位、噪点、暗角、曲面鼓起）
## - 每次触发前 kill 旧 Tween 并保证最终精确回归基础值，绝不残留漂移
class_name CrtForeground
extends CanvasLayer

@onready var _crt_rect: ColorRect = $CRTMoniter

var _mat: ShaderMaterial = null
var _effect_tween: Tween = null

var _base_aberration: float = 0.009
var _base_distort: float = 0.0025
var _base_static_noise: float = 0.015
var _base_vignette: float = 0.32
var _base_warp: float = 0.2


func _ready() -> void:
	if is_instance_valid(_crt_rect) and _crt_rect.material is ShaderMaterial:
		_mat = _crt_rect.material as ShaderMaterial
		_base_aberration = float(_mat.get_shader_parameter("aberration"))
		_base_distort = float(_mat.get_shader_parameter("distort_intensity"))
		_base_static_noise = float(_mat.get_shader_parameter("static_noise_intensity"))
		_base_vignette = float(_mat.get_shader_parameter("vignette_intensity"))
		_base_warp = float(_mat.get_shader_parameter("warp_amount"))


## 人类被击杀时的强冲击：色散撕裂 + 水平扫描错位 + 短暂雪花噪点 + 暗角收紧后迅速回弹。
func pulse_hit_glitch() -> void:
	if _mat == null:
		return
	_kill_tween()

	_mat.set_shader_parameter("aberration", 0.12)
	_mat.set_shader_parameter("distort_intensity", 0.032)
	_mat.set_shader_parameter("static_noise_intensity", 0.16)
	_mat.set_shader_parameter("vignette_intensity", 0.78)

	_effect_tween = create_tween().set_parallel(true)
	_effect_tween.tween_method(_set_param.bind("aberration"), 0.12, _base_aberration, 0.44)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_EXPO)
	_effect_tween.tween_method(_set_param.bind("distort_intensity"), 0.032, _base_distort, 0.36)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_EXPO)
	_effect_tween.tween_method(_set_param.bind("static_noise_intensity"), 0.16, _base_static_noise, 0.32)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_effect_tween.tween_method(_set_param.bind("vignette_intensity"), 0.78, _base_vignette, 0.48)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


## 人类击杀对手时的清脆张力冲击：轻色散脉冲 + CRT 曲面短暂鼓起，配合推镜特写。
func pulse_kill_punch() -> void:
	if _mat == null:
		return
	_kill_tween()

	_mat.set_shader_parameter("aberration", 0.045)
	_mat.set_shader_parameter("warp_amount", 0.38)

	_effect_tween = create_tween().set_parallel(true)
	_effect_tween.tween_method(_set_param.bind("aberration"), 0.045, _base_aberration, 0.30)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_effect_tween.tween_method(_set_param.bind("warp_amount"), 0.38, _base_warp, 0.36)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


## 立即复位所有 CRT 冲击参数（退回主菜单时调用）。
func reset_effects() -> void:
	_kill_tween()
	if _mat == null:
		return
	_mat.set_shader_parameter("aberration", _base_aberration)
	_mat.set_shader_parameter("distort_intensity", _base_distort)
	_mat.set_shader_parameter("static_noise_intensity", _base_static_noise)
	_mat.set_shader_parameter("vignette_intensity", _base_vignette)
	_mat.set_shader_parameter("warp_amount", _base_warp)


func _set_param(value: float, param_name: StringName) -> void:
	if _mat != null:
		_mat.set_shader_parameter(param_name, value)


func _kill_tween() -> void:
	if is_instance_valid(_effect_tween):
		_effect_tween.kill()
