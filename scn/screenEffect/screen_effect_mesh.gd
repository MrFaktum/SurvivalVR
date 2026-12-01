class_name ScreenEffectMesh
extends MeshInstance3D

## Периферийная виньетка камеры с бинокулярным выравниванием под VR (Meta Quest 3) и каналами приоритета.

enum Channel {
	ENVIRONMENT = 0, ## Фоновая среда: жара пустыни, холод ночью (низший приоритет)
	STATUS = 1,      ## Состояния: отравление, обезвоживание, голод
	CRITICAL = 2,    ## Критическое состояние: низкое HP (высший из постоянных)
	FLASH = 3,       ## Краткие вспышки: всплеск воды, удар (наивысший приоритет)
}

const CHANNEL_COUNT: int = 4

const VIGNETTE_SHADER_CODE := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, unshaded, fog_disabled;

uniform vec4 effect_color : source_color = vec4(1.0, 1.0, 1.0, 0.0);
uniform float inner_radius : hint_range(0.0, 1.5) = 0.48;
uniform float outer_radius : hint_range(0.2, 2.2) = 1.25;
uniform float vignette_power : hint_range(0.5, 4.0) = 1.5;
uniform float center_fill : hint_range(0.0, 0.5) = 0.03;
uniform bool is_vr = false;
uniform float vr_nasal_open : hint_range(0.0, 1.0) = 0.85;
uniform float vr_eye_shift_x : hint_range(-0.4, 0.4) = 0.0;
uniform float vr_eye_offset_y : hint_range(-0.4, 0.4) = 0.0;

void fragment() {
	// Переводим луч из пространства глаза в пространство головы (убирает смещение IPD и наклона линз)
	vec3 ray_world = normalize(mat3(INV_VIEW_MATRIX) * (-VIEW));
	vec3 head_right = normalize(MODEL_MATRIX[0].xyz);
	vec3 head_up = normalize(MODEL_MATRIX[1].xyz);
	vec3 head_fwd = -normalize(MODEL_MATRIX[2].xyz);
	float fwd_z = max(dot(ray_world, head_fwd), 0.05);
	vec2 optical_xy = vec2(dot(ray_world, head_right), dot(ray_world, head_up)) / fwd_z;

	if (is_vr) {
		// Автокомпенсация асимметричного вертикального FOV у линз Quest 3
		vec4 c_clip = INV_PROJECTION_MATRIX * vec4(0.0, 0.0, 0.5, 1.0);
		vec3 c_ray_world = normalize(mat3(INV_VIEW_MATRIX) * (c_clip.xyz / c_clip.w));
		float center_y = dot(c_ray_world, head_up) / max(dot(c_ray_world, head_fwd), 0.05);
		optical_xy.y -= (center_y + vr_eye_offset_y);

		// Левый глаз (VIEW_INDEX=0): eye_sign=-1 -> "(" | Правый глаз (VIEW_INDEX=1): eye_sign=+1 -> ")"
		float eye_sign = mix(-1.0, 1.0, float(VIEW_INDEX));
		optical_xy.x += eye_sign * vr_eye_shift_x;
		float outer_side = optical_xy.x * eye_sign;
		if (outer_side < 0.0) {
			optical_xy.x *= (1.0 - vr_nasal_open);
		}
	}

	float dist = length(optical_xy);
	float edge = smoothstep(inner_radius, outer_radius, dist);
	// Защита от pow(0.0) на мобильных драйверах GLES3 (Adreno / Quest 3)
	edge = pow(max(edge, 0.0001), vignette_power);
	float mask = mix(center_fill, 1.0, edge);
	ALBEDO = effect_color.rgb;
	ALPHA = clamp(effect_color.a * mask, 0.0, 1.0);
}
"""

@export_group("Геометрия виньетки")
## Радиус чистого центра обзора (в тангенсах угла взгляда; 0.48 ≈ 25° полуугол)
@export_range(0.0, 1.5, 0.02) var vignette_inner_radius: float = 0.48
## Внешний радиус, где виньетка достигает 100% плотности
@export_range(0.2, 2.2, 0.02) var vignette_outer_radius: float = 1.25
## Плавность нарастания к краям
@export_range(0.5, 4.0, 0.05) var vignette_power: float = 1.5
## Слабая остаточная тонировка в центре (0.0 = абсолютно чистый центр)
@export_range(0.0, 0.3, 0.01) var vignette_center_fill: float = 0.03

@export_group("VR-сведение (Meta Quest 3)")
## Открытие носовой стороны каждого глаза: формирует "(" на левом и ")" на правом
@export_range(0.0, 1.0, 0.05) var vr_nasal_open: float = 0.85
## Дополнительный горизонтальный сдвиг полукругов в VR
@export_range(-0.4, 0.4, 0.02) var vr_eye_shift_x: float = 0.0
## Дополнительный вертикальный сдвиг виньетки в VR (+ поднимает, - опускает)
@export_range(-0.4, 0.4, 0.01) var vr_eye_offset_y: float = 0.0

var _shader_mat: ShaderMaterial
var _warming_up: bool = false
var _pulse_time: float = 0.0

var _ch_active: Array[bool] = [false, false, false, false]
var _ch_color: Array[Color] = [Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]
var _ch_alpha: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _ch_target_alpha: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _ch_fade_in_rate: Array[float] = [1.0, 1.0, 1.0, 1.0]
var _ch_fade_out_rate: Array[float] = [1.0, 1.0, 1.0, 1.0]
var _ch_hold_timer: Array[float] = [-1.0, -1.0, -1.0, -1.0]
var _ch_pulse_speed: Array[float] = [0.0, 0.0, 0.0, 0.0]


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var shader := Shader.new()
	shader.code = VIGNETTE_SHADER_CODE

	_shader_mat = ShaderMaterial.new()
	_shader_mat.shader = shader
	_shader_mat.render_priority = 100
	_sync_vignette_shape()
	_shader_mat.set_shader_parameter(&"effect_color", Color(1.0, 1.0, 1.0, 0.0))

	material_override = _shader_mat
	visible = false
	set_process(false)

	_warmup_shader.call_deferred()


func _process(delta: float) -> void:
	if _warming_up:
		return

	_pulse_time += delta
	var any_visible := false

	for i: int in CHANNEL_COUNT:
		if _ch_hold_timer[i] > 0.0:
			_ch_hold_timer[i] -= delta
			if _ch_hold_timer[i] <= 0.0:
				_ch_hold_timer[i] = -1.0
				_ch_active[i] = false
				_ch_target_alpha[i] = 0.0

		var target_a := _ch_target_alpha[i]
		var rate := _ch_fade_in_rate[i] if target_a > _ch_alpha[i] else _ch_fade_out_rate[i]
		_ch_alpha[i] = move_toward(_ch_alpha[i], target_a, rate * delta)

		if _ch_active[i] or _ch_alpha[i] > 0.001:
			any_visible = true

	var final_color := _compose_channels()
	_shader_mat.set_shader_parameter(&"effect_color", final_color)

	if not any_visible and final_color.a <= 0.001:
		visible = false
		_pulse_time = 0.0
		set_process(false)


## Постоянный эффект на указанном канале (работает, пока не вызван clear_channel)
func set_channel(
	channel: Channel,
	target_color: Color,
	target_alpha: float = 0.55,
	fade_in: float = 1.5,
	pulse_speed: float = 0.0
) -> void:
	var idx: int = channel
	_ch_active[idx] = true
	_ch_color[idx] = Color(target_color.r, target_color.g, target_color.b, 1.0)
	_ch_target_alpha[idx] = clampf(target_alpha, 0.0, 1.0)
	_ch_fade_in_rate[idx] = maxf(target_alpha / maxf(fade_in, 0.01), 0.1)
	_ch_hold_timer[idx] = -1.0
	_ch_pulse_speed[idx] = pulse_speed
	_activate_rendering()


## Временный эффект на указанном канале с автоматическим затуханием
func trigger_channel(
	channel: Channel,
	target_color: Color,
	hold_duration: float = 2.0,
	peak_alpha: float = 0.68,
	fade_in: float = 0.25,
	fade_out: float = 0.9,
	pulse_speed: float = 0.0
) -> void:
	var idx: int = channel
	_ch_active[idx] = true
	_ch_color[idx] = Color(target_color.r, target_color.g, target_color.b, 1.0)
	_ch_target_alpha[idx] = clampf(peak_alpha, 0.0, 1.0)
	_ch_fade_in_rate[idx] = maxf(peak_alpha / maxf(fade_in, 0.01), 0.2)
	_ch_fade_out_rate[idx] = maxf(peak_alpha / maxf(fade_out, 0.01), 0.2)
	_ch_hold_timer[idx] = maxf(hold_duration, 0.05) + fade_in
	_ch_pulse_speed[idx] = pulse_speed
	_activate_rendering()


## Плавно выключает конкретный канал
func clear_channel(channel: Channel, fade_out: float = 1.2) -> void:
	var idx: int = channel
	_ch_active[idx] = false
	_ch_hold_timer[idx] = -1.0
	_ch_fade_out_rate[idx] = maxf(maxf(_ch_alpha[idx], 0.5) / maxf(fade_out, 0.01), 0.2)
	_ch_target_alpha[idx] = 0.0
	if _ch_alpha[idx] > 0.001:
		_activate_rendering()


## Сбрасывает все каналы сразу (например, при смерти или рестарте)
func clear_all(fade_out: float = 0.4) -> void:
	for i: int in CHANNEL_COUNT:
		clear_channel(i as Channel, fade_out)


## Совместимость: короткая вспышка поверх всех эффектов (канал FLASH)
func trigger_effect(target_color: Color, duration: float = 3.0) -> void:
	trigger_channel(Channel.FLASH, target_color, duration, 0.68, 0.25, 0.9, 0.0)


## Совместимость: постоянный эффект среды (канал ENVIRONMENT, например пустыня)
func set_constant(target_color: Color) -> void:
	set_channel(Channel.ENVIRONMENT, target_color, 0.52, 1.5, 0.0)


## Совместимость: очистка эффекта среды (канал ENVIRONMENT)
func clear() -> void:
	clear_channel(Channel.ENVIRONMENT, 1.5)


func _compose_channels() -> Color:
	var final_rgb := Color.BLACK
	var final_a: float = 0.0

	for i: int in CHANNEL_COUNT:
		var a := _ch_alpha[i]
		if a <= 0.001:
			continue

		if _ch_pulse_speed[i] > 0.0:
			a *= 0.72 + 0.28 * sin(_pulse_time * _ch_pulse_speed[i])

		var col := _ch_color[i]
		if final_a <= 0.001:
			final_rgb = col
			final_a = a
		else:
			var blend_w := clampf(a * 1.45, 0.0, 1.0)
			final_rgb = final_rgb.lerp(col, blend_w)
			final_a = maxf(final_a, a)

	return Color(final_rgb.r, final_rgb.g, final_rgb.b, final_a)


func _activate_rendering() -> void:
	_sync_vignette_shape()
	if _warming_up:
		return
	visible = true
	set_process(true)


func _sync_vignette_shape() -> void:
	if not _shader_mat:
		return
	var is_vr := is_inside_tree() and get_viewport() != null and get_viewport().use_xr
	_shader_mat.set_shader_parameter(&"inner_radius", vignette_inner_radius)
	_shader_mat.set_shader_parameter(&"outer_radius", vignette_outer_radius)
	_shader_mat.set_shader_parameter(&"vignette_power", vignette_power)
	_shader_mat.set_shader_parameter(&"center_fill", vignette_center_fill)
	_shader_mat.set_shader_parameter(&"is_vr", is_vr)
	_shader_mat.set_shader_parameter(&"vr_nasal_open", vr_nasal_open)
	_shader_mat.set_shader_parameter(&"vr_eye_shift_x", vr_eye_shift_x)
	_shader_mat.set_shader_parameter(&"vr_eye_offset_y", vr_eye_offset_y)


func _warmup_shader() -> void:
	if not is_inside_tree() or not _shader_mat:
		return

	if is_processing():
		return

	_warming_up = true
	_sync_vignette_shape()
	_shader_mat.set_shader_parameter(&"effect_color", Color(1.0, 1.0, 1.0, 0.004))
	visible = true

	await get_tree().process_frame
	if not is_inside_tree():
		return

	_warming_up = false

	var any_active := false
	for i: int in CHANNEL_COUNT:
		if _ch_active[i] or _ch_alpha[i] > 0.001:
			any_active = true
			break

	if any_active:
		_activate_rendering()
	else:
		_shader_mat.set_shader_parameter(&"effect_color", Color(1.0, 1.0, 1.0, 0.0))
		visible = false
