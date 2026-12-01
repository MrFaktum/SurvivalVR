@tool
class_name SkyBirds
extends MultiMeshInstance3D

## Стая фоновых птиц (1 draw call через MultiMeshInstance3D), затухающая на ночь и оживающая перед рассветом.

@export_group("Стая и орбита")
@export_range(1, 40, 1) var bird_count: int = 14
@export_range(15.0, 300.0, 5.0) var orbit_radius: float = 95.0
@export_range(0.0, 150.0, 5.0) var orbit_spread: float = 45.0
@export_range(0.0, 50.0, 1.0) var height_spread: float = 16.0
@export_range(4.0, 35.0, 0.5) var flight_speed: float = 13.5
@export_range(0.5, 3.0, 0.1) var bird_scale: float = 1.2

@export_group("Цикл день / ночь")
## Высота солнца, ниже которой после заката птицы начинают растворяться
@export_range(-0.25, 0.15, 0.01) var sunset_hide_height: float = -0.01
## Высота солнца до рассвета, начиная с которой птицы постепенно появляются
@export_range(-0.30, 0.10, 0.01) var predawn_show_height: float = -0.10
## Длительность плавного появления и растворения в секундах
@export_range(0.5, 10.0, 0.25) var fade_duration: float = 3.5

const BIRD_SHADER_CODE := """
shader_type spatial;
render_mode cull_disabled, blend_mix;

uniform float flock_alpha : hint_range(0.0, 1.0) = 1.0;

void vertex() {
	float wing_factor = clamp(abs(VERTEX.x) / 0.92, 0.0, 1.0);
	float bend = wing_factor * wing_factor;
	float phase = INSTANCE_CUSTOM.r * 6.28318;
	float flap_freq = INSTANCE_CUSTOM.g;
	// Чередование серии взмахов и парения на потоке воздуха
	float glide_mask = smoothstep(-0.3, 0.25, sin(TIME * 0.45 + phase));
	float flap = sin(TIME * flap_freq + phase) * glide_mask;
	VERTEX.y += flap * 0.34 * bend + glide_mask * 0.04 * wing_factor;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.85;
	ALPHA = flock_alpha;
}
"""

var _shader_mat: ShaderMaterial
var _day_night: Node
var _alpha: float = 1.0
var _target_alpha: float = 1.0
var _last_sent_alpha: float = -1.0
var _prev_sun_height: float = 0.7
var _elapsed: float = 0.0

var _radii := PackedFloat32Array()
var _heights := PackedFloat32Array()
var _angles := PackedFloat32Array()
var _angular_speeds := PackedFloat32Array()
var _bob_phases := PackedFloat32Array()
var _scales := PackedFloat32Array()


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_setup_flock()

	if Engine.is_editor_hint():
		_update_bird_transforms(0.0)
		return

	_day_night = get_tree().get_first_node_in_group(&"day_night_cycle")
	if _day_night and "sun_height" in _day_night:
		var h: float = float(_day_night.get(&"sun_height"))
		_prev_sun_height = h
		var start_visible := h >= predawn_show_height
		_alpha = 1.0 if start_visible else 0.0
		_target_alpha = _alpha
		visible = start_visible
		_apply_alpha_to_shader()
	else:
		_alpha = 1.0
		_target_alpha = 1.0
		visible = true
		_apply_alpha_to_shader()

	_update_bird_transforms(0.0)


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		_elapsed += delta
		_update_bird_transforms(_elapsed)
		return

	_update_day_night_fade(delta)

	if not visible:
		return

	_elapsed += delta
	_update_bird_transforms(_elapsed)


func _update_day_night_fade(delta: float) -> void:
	if not is_instance_valid(_day_night):
		_day_night = get_tree().get_first_node_in_group(&"day_night_cycle")

	if is_instance_valid(_day_night) and "sun_height" in _day_night:
		var h: float = float(_day_night.get(&"sun_height"))
		var dh := h - _prev_sun_height

		if absf(dh) > 0.25:
			# Резкая смена времени суток (кнопки теста L/;/'/\ или X/Y)
			_target_alpha = 1.0 if h >= predawn_show_height else 0.0
		elif dh > 0.00001:
			# Солнце поднимается: появляемся заранее до рассвета
			if h >= predawn_show_height:
				_target_alpha = 1.0
		elif dh < -0.00001:
			# Солнце опускается: затухаем после захода за горизонт
			if h <= sunset_hide_height:
				_target_alpha = 0.0
		else:
			_target_alpha = 1.0 if h >= 0.0 else 0.0

		_prev_sun_height = h

	_alpha = move_toward(_alpha, _target_alpha, delta / maxf(fade_duration, 0.1))

	if _alpha <= 0.002 and _target_alpha <= 0.0:
		_alpha = 0.0
		_apply_alpha_to_shader()
		visible = false
		return

	if not visible:
		visible = true

	_apply_alpha_to_shader()


func _apply_alpha_to_shader() -> void:
	if not _shader_mat or is_equal_approx(_alpha, _last_sent_alpha):
		return
	_last_sent_alpha = _alpha
	_shader_mat.set_shader_parameter(&"flock_alpha", _alpha)


func _setup_flock() -> void:
	var shader := Shader.new()
	shader.code = BIRD_SHADER_CODE
	_shader_mat = ShaderMaterial.new()
	_shader_mat.shader = shader
	_shader_mat.set_shader_parameter(&"flock_alpha", 1.0)

	var bird_mesh := _build_bird_mesh()
	bird_mesh.surface_set_material(0, _shader_mat)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = bird_mesh
	mm.instance_count = bird_count
	multimesh = mm

	var max_r := orbit_radius + orbit_spread + 10.0
	var max_h := height_spread + 10.0
	custom_aabb = AABB(Vector3(-max_r, -max_h, -max_r), Vector3(max_r * 2.0, max_h * 2.0, max_r * 2.0))

	_radii.resize(bird_count)
	_heights.resize(bird_count)
	_angles.resize(bird_count)
	_angular_speeds.resize(bird_count)
	_bob_phases.resize(bird_count)
	_scales.resize(bird_count)

	var rng := RandomNumberGenerator.new()
	rng.seed = 202605

	for i: int in bird_count:
		var r := maxf(12.0, orbit_radius + rng.randf_range(-orbit_spread, orbit_spread))
		var dir := 1.0 if (i % 3 != 0) else -1.0
		var speed := flight_speed * rng.randf_range(0.82, 1.18)

		_radii[i] = r
		_heights[i] = rng.randf_range(-height_spread, height_spread)
		_angles[i] = rng.randf_range(0.0, TAU)
		_angular_speeds[i] = (speed / r) * dir
		_bob_phases[i] = rng.randf_range(0.0, TAU)
		_scales[i] = bird_scale * rng.randf_range(0.82, 1.25)

		mm.set_instance_custom_data(i, Color(rng.randf(), rng.randf_range(7.0, 10.5), 0.0, 0.0))


func _update_bird_transforms(t: float) -> void:
	if not multimesh:
		return

	for i: int in bird_count:
		var r := _radii[i]
		var w := _angular_speeds[i]
		var angle := _angles[i] + w * t
		var bob := sin(t * 0.8 + _bob_phases[i]) * 1.4
		var pos := Vector3(cos(angle) * r, _heights[i] + bob, sin(angle) * r)

		var dir_sign := 1.0 if w >= 0.0 else -1.0
		var tangent := Vector3(-sin(angle) * dir_sign, 0.0, cos(angle) * dir_sign)
		var b := Basis.looking_at(tangent, Vector3.UP)
		# Реалистичный крен крыла внутрь круга при повороте
		b = b * Basis(Vector3.FORWARD, deg_to_rad(14.0 * dir_sign))
		b = b.scaled(Vector3.ONE * _scales[i])

		multimesh.set_instance_transform(i, Transform3D(b, pos))


func _build_bird_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var body_col := Color(0.92, 0.92, 0.90)
	var wing_mid_col := Color(0.76, 0.78, 0.80)
	var wing_tip_col := Color(0.22, 0.24, 0.28)

	var nose := Vector3(0.0, 0.0, -0.45)
	var back := Vector3(0.0, 0.06, -0.05)
	var keel := Vector3(0.0, -0.06, -0.04)
	var tail_l := Vector3(-0.14, 0.02, 0.48)
	var tail_r := Vector3(0.14, 0.02, 0.48)

	var l_mid_f := Vector3(-0.44, 0.07, -0.14)
	var l_mid_b := Vector3(-0.40, 0.05, 0.14)
	var l_tip := Vector3(-0.92, 0.02, 0.22)

	var r_mid_f := Vector3(0.44, 0.07, -0.14)
	var r_mid_b := Vector3(0.40, 0.05, 0.14)
	var r_tip := Vector3(0.92, 0.02, 0.22)

	# Тело (верх и киль)
	_add_tri(st, nose, back, keel, body_col, body_col, body_col)
	_add_tri(st, back, tail_l, tail_r, body_col, wing_mid_col, wing_mid_col)
	_add_tri(st, nose, keel, tail_l, body_col, body_col, wing_mid_col)
	_add_tri(st, nose, tail_r, keel, body_col, wing_mid_col, body_col)

	# Левое крыло (внутренняя секция + тёмный кончик)
	_add_tri(st, nose, l_mid_f, back, body_col, wing_mid_col, body_col)
	_add_tri(st, back, l_mid_f, l_mid_b, body_col, wing_mid_col, wing_mid_col)
	_add_tri(st, back, l_mid_b, tail_l, body_col, wing_mid_col, wing_mid_col)
	_add_tri(st, l_mid_f, l_tip, l_mid_b, wing_mid_col, wing_tip_col, wing_mid_col)

	# Правое крыло (внутренняя секция + тёмный кончик)
	_add_tri(st, nose, back, r_mid_f, body_col, body_col, wing_mid_col)
	_add_tri(st, back, r_mid_f, r_mid_b, body_col, wing_mid_col, wing_mid_col)
	_add_tri(st, back, tail_r, r_mid_b, body_col, wing_mid_col, wing_mid_col)
	_add_tri(st, r_mid_f, r_mid_b, r_tip, wing_mid_col, wing_mid_col, wing_tip_col)

	st.generate_normals()
	return st.commit()


func _add_tri(
	st: SurfaceTool,
	a: Vector3, b: Vector3, c: Vector3,
	ca: Color, cb: Color, cc: Color
) -> void:
	st.set_color(ca)
	st.add_vertex(a)
	st.set_color(cb)
	st.add_vertex(b)
	st.set_color(cc)
	st.add_vertex(c)
