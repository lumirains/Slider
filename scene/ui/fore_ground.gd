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
var _base_scanlines: float = 0.14
var _base_noise_opacity: float = 0.0
var _base_roll_speed: float = 2.0
var _is_dead_state: bool = false


func _ready() -> void:
	if is_instance_valid(_crt_rect) and _crt_rect.material is ShaderMaterial:
		_mat = _crt_rect.material as ShaderMaterial
		_base_aberration = _get_param("aberration", _base_aberration)
		_base_distort = _get_param("distort_intensity", _base_distort)
		_base_static_noise = _get_param("static_noise_intensity", _base_static_noise)
		_base_vignette = _get_param("vignette_intensity", _base_vignette)
		_base_warp = _get_param("warp_amount", _base_warp)
		_base_scanlines = _get_param("scanlines_opacity", _base_scanlines)
		_base_noise_opacity = _get_param("noise_opacity", _base_noise_opacity)
		_base_roll_speed = _get_param("roll_speed", _base_roll_speed)


## 人类死亡等待复活态：
## - enabled = true：先瞬间强冲击，再停留在低饱和 + 清晰重扫描线 + 滚动干扰带直到复活
## - enabled = false：平滑恢复回正常清晰的 CRT 参数
func set_dead_state(enabled: bool) -> void:
	if _mat == null:
		return
	if not enabled and not _is_dead_state:
		return
	_is_dead_state = enabled
	_kill_tween()

	if enabled:
		_mat.set_shader_parameter("aberration", 0.12)
		_mat.set_shader_parameter("distort_intensity", 0.032)
		_mat.set_shader_parameter("static_noise_intensity", 0.16)
		_mat.set_shader_parameter("vignette_intensity", 0.80)
		_mat.set_shader_parameter("scanlines_opacity", 0.72)
		_mat.set_shader_parameter("noise_opacity", 0.55)
		_mat.set_shader_parameter("roll_speed", 6.5)

		_effect_tween = create_tween().set_parallel(true)
		_effect_tween.tween_method(_set_param.bind("desaturate"),
				_get_param("desaturate", 0.0), 0.46, 0.35)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("aberration"), 0.12, 0.028, 0.45)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_EXPO)
		_effect_tween.tween_method(_set_param.bind("distort_intensity"), 0.032, 0.010, 0.40)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_EXPO)
		_effect_tween.tween_method(_set_param.bind("static_noise_intensity"), 0.16, 0.055, 0.38)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("vignette_intensity"), 0.80, 0.58, 0.48)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("scanlines_opacity"), 0.72, 0.62, 0.42)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("noise_opacity"), 0.55, 0.42, 0.42)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	else:
		_effect_tween = create_tween().set_parallel(true)
		_effect_tween.tween_method(_set_param.bind("desaturate"),
				_get_param("desaturate", 0.0), 0.0, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("aberration"),
				_get_param("aberration", _base_aberration), _base_aberration, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("distort_intensity"),
				_get_param("distort_intensity", _base_distort), _base_distort, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("static_noise_intensity"),
				_get_param("static_noise_intensity", _base_static_noise), _base_static_noise, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("vignette_intensity"),
				_get_param("vignette_intensity", _base_vignette), _base_vignette, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("scanlines_opacity"),
				_get_param("scanlines_opacity", _base_scanlines), _base_scanlines, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("noise_opacity"),
				_get_param("noise_opacity", _base_noise_opacity), _base_noise_opacity, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		_effect_tween.tween_method(_set_param.bind("roll_speed"),
				_get_param("roll_speed", _base_roll_speed), _base_roll_speed, 0.32)\
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


## 人类被击杀时的瞬时强冲击（非持久态）。
func pulse_hit_glitch() -> void:
	set_dead_state(true)


## 人类击杀对手时的清脆张力冲击：轻色散脉冲 + CRT 曲面短暂鼓起，配合推镜特写。
func pulse_kill_punch() -> void:
	if _mat == null or _is_dead_state:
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
	_is_dead_state = false
	_kill_tween()
	if _mat == null:
		return
	_mat.set_shader_parameter("aberration", _base_aberration)
	_mat.set_shader_parameter("distort_intensity", _base_distort)
	_mat.set_shader_parameter("static_noise_intensity", _base_static_noise)
	_mat.set_shader_parameter("vignette_intensity", _base_vignette)
	_mat.set_shader_parameter("warp_amount", _base_warp)
	_mat.set_shader_parameter("scanlines_opacity", _base_scanlines)
	_mat.set_shader_parameter("noise_opacity", _base_noise_opacity)
	_mat.set_shader_parameter("roll_speed", _base_roll_speed)
	_mat.set_shader_parameter("desaturate", 0.0)


func _get_param(param_name: StringName, fallback: float) -> float:
	if _mat == null:
		return fallback
	var v: Variant = _mat.get_shader_parameter(param_name)
	return float(v) if (v is float or v is int) else fallback


func _set_param(value: float, param_name: StringName) -> void:
	if _mat != null:
		_mat.set_shader_parameter(param_name, value)


func _kill_tween() -> void:
	if is_instance_valid(_effect_tween):
		_effect_tween.kill()
