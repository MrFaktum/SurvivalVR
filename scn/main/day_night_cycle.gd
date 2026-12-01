class_name DayNightCycle
extends DirectionalLight3D

## Цикл дня и ночи: управляет солнцем, ночным лунным светом, небом и фоновым освещением.

signal day_started
signal night_started

const ENV_UPDATE_INTERVAL: float = 0.05

const DAY_LIGHT_COLOR := Color(1.0, 0.96, 0.88)
const SUNSET_LIGHT_COLOR := Color(1.0, 0.45, 0.18)

const DAY_SKY_TOP := Color(0.22, 0.50, 0.88)
const DUSK_SKY_TOP := Color(0.10, 0.14, 0.30)

const DAY_SKY_HORIZON := Color(0.58, 0.76, 0.92)
const SUNSET_SKY_HORIZON := Color(0.92, 0.42, 0.20)

const DAY_GROUND := Color(0.24, 0.22, 0.18)
const DUSK_GROUND := Color(0.12, 0.09, 0.08)
const NIGHT_GROUND := Color(0.03, 0.04, 0.07)

const DAY_AMBIENT_COLOR := Color(0.45, 0.58, 0.78)
const DUSK_AMBIENT_COLOR := Color(0.35, 0.25, 0.30)

## Скорость вращения солнца (град/сек). 5.0 = полный цикл за ~72 сек, 1.0 = за 6 мин.
@export_range(0.0, 60.0, 0.1) var day_speed: float = 5.0
## Поставить смену времени на паузу
@export var pause_cycle: bool = false
## Ссылка на WorldEnvironment (если пусто — найдётся соседняя нода "WorldEnvironment")
@export var world_environment: WorldEnvironment
## Выводить в консоль замеры лагов (кадры > 25 мс и время прогрева)
@export var debug_perf_log: bool = true

@export_group("Дневной свет и сумерки")
@export_range(0.1, 3.0, 0.05) var day_light_energy: float = 1.2
@export_range(0.0, 1.5, 0.05) var day_ambient_energy: float = 0.55
@export_range(0.0, 1.0, 0.02) var dusk_ambient_energy: float = 0.38

@export_group("Ночной свет (Луна и окружение)")
## Цвет направленного света ночью (работает только ночью, без теней)
@export var moon_light_color := Color(0.55, 0.68, 0.95)
## Яркость направленного света ночью (0 = кромешная тьма, 0.25-0.4 = комфортный ночной обзор)
@export_range(0.0, 1.5, 0.02) var moon_light_energy: float = 0.30
## Цвет ночного фонового освещения (Ambient)
@export var night_ambient_color := Color(0.18, 0.24, 0.38)
## Яркость ночного фонового освещения (Ambient)
@export_range(0.0, 1.0, 0.02) var night_ambient_energy: float = 0.35
## Цвет верхней части ночного неба
@export var night_sky_top_color := Color(0.04, 0.06, 0.14)
## Цвет ночного горизонта
@export var night_sky_horizon_color := Color(0.09, 0.13, 0.24)

## Высота солнца над горизонтом [-1.0 .. +1.0]
var sun_height: float = 0.7
## Коэффициент дневного света [0.0 .. 1.0]
var daylight_factor: float = 1.0

var _env: Environment
var _sky_mat: ProceduralSkyMaterial
var _moon_light: DirectionalLight3D
var _env_timer: float = 0.0
var _was_night: bool = false
var _warming_up: bool = false
var _warmup_done: bool = false


func _ready() -> void:
	if not world_environment and get_parent():
		world_environment = get_parent().get_node_or_null(^"WorldEnvironment") as WorldEnvironment

	if world_environment and world_environment.environment:
		_env = world_environment.environment
		_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		if _env.sky:
			# Оптимизация неба для мобильного GPU Quest 3: инкрементальное обновление + лёгкий размер radiance
			_env.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
			_env.sky.radiance_size = Sky.RADIANCE_SIZE_64
			if _env.sky.sky_material is ProceduralSkyMaterial:
				_sky_mat = _env.sky.sky_material as ProceduralSkyMaterial
			else:
				push_warning("[DayNightCycle] У WorldEnvironment не найден ProceduralSkyMaterial.")
	else:
		push_warning("[DayNightCycle] Не найден WorldEnvironment или его Environment.")

	_setup_moon_light()
	_was_night = global_basis.z.y < 0.0
	_apply_cycle(true)
	_warmup_shaders.call_deferred()


func _process(delta: float) -> void:
	if _warming_up:
		return

	if not pause_cycle and day_speed > 0.0:
		rotate_x(deg_to_rad(day_speed * delta))

	_env_timer += delta
	var should_update_env := _env_timer >= ENV_UPDATE_INTERVAL
	if should_update_env:
		_env_timer = 0.0

	var prev_sun_vis := visible
	var prev_moon_vis := is_instance_valid(_moon_light) and _moon_light.visible

	var t_start := Time.get_ticks_usec()
	_apply_cycle(should_update_env)
	var apply_ms := (Time.get_ticks_usec() - t_start) * 0.001

	if debug_perf_log and _warmup_done:
		var moon_vis := is_instance_valid(_moon_light) and _moon_light.visible
		var light_switched := (prev_sun_vis != visible) or (prev_moon_vis != moon_vis)
		if delta > 0.025 or light_switched or apply_ms > 5.0:
			print(
				"[DayNightPerf] frame=%.1fms | apply=%.2fms | h=%.3f | Sun=%s | Moon=%s | switched=%s | upd_env=%s"
				% [delta * 1000.0, apply_ms, sun_height, str(visible), str(moon_vis), str(light_switched), str(should_update_env)]
			)


## Возвращает true, когда наступила ночь (солнце за горизонтом)
func is_night() -> bool:
	return sun_height < 0.0


func _setup_moon_light() -> void:
	var parent := get_parent()
	if not parent:
		return

	_moon_light = parent.get_node_or_null(^"MoonLight") as DirectionalLight3D
	if not _moon_light:
		_moon_light = DirectionalLight3D.new()
		_moon_light.name = "MoonLight"
		# Тени на луне строго выключены ради производительности Quest 3
		_moon_light.shadow_enabled = false
		_moon_light.visible = false
		_moon_light.light_energy = 0.0
		parent.add_child.call_deferred(_moon_light)


func _warmup_shaders() -> void:
	# Ждём 3 кадра, чтобы OpenXR-сессия на Quest 3 успела запуститься и начать вывод в шлем
	for _i: int in 3:
		if not is_inside_tree():
			return
		await get_tree().process_frame

	if not is_inside_tree() or not is_instance_valid(_moon_light) or not _moon_light.is_inside_tree():
		return

	_warming_up = true
	var t_start := Time.get_ticks_usec()

	# Прогреваем альтернативный вариант освещения на реальном отрисованном кадре GPU
	if global_basis.z.y >= 0.0:
		visible = false
		_moon_light.visible = true
		_moon_light.light_color = moon_light_color
		_moon_light.light_energy = maxf(moon_light_energy, 0.05)
		_moon_light.global_basis = global_basis.rotated(global_basis.x.normalized(), PI)
	else:
		visible = true
		light_energy = maxf(day_light_energy, 0.1)
		_moon_light.visible = false

	await RenderingServer.frame_post_draw
	if not is_inside_tree():
		return

	var warmup_ms := (Time.get_ticks_usec() - t_start) * 0.001
	_warming_up = false
	_warmup_done = true
	_apply_cycle(true)

	if debug_perf_log:
		print("[DayNightPerf] Прогрев ночного/дневного шейдера завершён за %.1f мс." % warmup_ms)


func _apply_cycle(update_env: bool) -> void:
	# В Godot DirectionalLight3D светит вдоль -Z, значит направление НА солнце в небе = +Z
	sun_height = global_basis.z.y
	daylight_factor = clampf((sun_height + 0.12) / 0.37, 0.0, 1.0)

	var night_now := is_night()
	if night_now != _was_night:
		_was_night = night_now
		if night_now:
			night_started.emit()
		else:
			day_started.emit()

	# 1. Строго 1 активный DirectionalLight3D за раз (без перекрытия Sun + MoonLight)
	if sun_height >= 0.0:
		if sun_height >= 0.25:
			light_energy = day_light_energy
			light_color = DAY_LIGHT_COLOR
		else:
			var t := sun_height / 0.25
			var smooth_t := t * t * (3.0 - 2.0 * t)
			light_energy = lerpf(0.02, day_light_energy, smooth_t)
			light_color = SUNSET_LIGHT_COLOR.lerp(DAY_LIGHT_COLOR, t)
		visible = true

		if is_instance_valid(_moon_light):
			_moon_light.light_energy = 0.0
			_moon_light.visible = false
	else:
		light_energy = 0.0
		visible = false

		if is_instance_valid(_moon_light) and _moon_light.is_inside_tree():
			var moon_t := clampf(-sun_height / 0.12, 0.0, 1.0)
			_moon_light.light_color = moon_light_color
			_moon_light.light_energy = maxf(0.01, moon_light_energy * moon_t)
			_moon_light.visible = moon_light_energy > 0.005
			if _moon_light.visible:
				_moon_light.global_basis = global_basis.rotated(global_basis.x.normalized(), PI)

	if not update_env or not _env:
		return

	# 2. Небо и фоновый свет (20 Гц)
	var sky_top: Color
	var sky_horizon: Color
	var ground_col: Color
	var ambient_col: Color
	var ambient_en: float

	if sun_height >= 0.25:
		sky_top = DAY_SKY_TOP
		sky_horizon = DAY_SKY_HORIZON
		ground_col = DAY_GROUND
		ambient_col = DAY_AMBIENT_COLOR
		ambient_en = day_ambient_energy
	elif sun_height >= 0.0:
		var t := sun_height / 0.25
		sky_top = DUSK_SKY_TOP.lerp(DAY_SKY_TOP, t)
		sky_horizon = SUNSET_SKY_HORIZON.lerp(DAY_SKY_HORIZON, t)
		ground_col = DUSK_GROUND.lerp(DAY_GROUND, t)
		ambient_col = DUSK_AMBIENT_COLOR.lerp(DAY_AMBIENT_COLOR, t)
		ambient_en = lerpf(dusk_ambient_energy, day_ambient_energy, t)
	elif sun_height >= -0.12:
		var t := (sun_height + 0.12) / 0.12
		sky_top = night_sky_top_color.lerp(DUSK_SKY_TOP, t)
		sky_horizon = night_sky_horizon_color.lerp(SUNSET_SKY_HORIZON, t)
		ground_col = NIGHT_GROUND.lerp(DUSK_GROUND, t)
		ambient_col = night_ambient_color.lerp(DUSK_AMBIENT_COLOR, t)
		ambient_en = lerpf(night_ambient_energy, dusk_ambient_energy, t)
	else:
		sky_top = night_sky_top_color
		sky_horizon = night_sky_horizon_color
		ground_col = NIGHT_GROUND
		ambient_col = night_ambient_color
		ambient_en = night_ambient_energy

	_env.ambient_light_color = ambient_col
	_env.ambient_light_energy = ambient_en

	if _sky_mat:
		_sky_mat.sky_top_color = sky_top
		_sky_mat.sky_horizon_color = sky_horizon
		_sky_mat.ground_bottom_color = ground_col * 0.7
		_sky_mat.ground_horizon_color = ground_col
