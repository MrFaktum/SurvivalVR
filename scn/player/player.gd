extends XROrigin3D

## Точка входа игрока: переключает VR/ПК-режимы, обрабатывает респавн, VR-спринт, звук и пояс.

const DESKTOP_SIM_SCRIPT := preload("res://scn/player/desktop_simulator.gd")
const DAY_NIGHT_SCRIPT := preload("res://scn/main/day_night_cycle.gd")
const SOUND_MANAGER_SCRIPT := preload("res://scn/audio/sound_manager.gd")
const PLAYER_BELT_SCRIPT := preload("res://scn/player/player_belt.gd")

## Принудительно запустить ПК-тестировщик даже при подключенном шлеме (только на ПК)
@export var force_desktop_mode: bool = false
## Множитель скорости при зажатии левого стика в VR (или Shift на ПК)
@export_range(1.0, 6.0, 0.5) var sprint_multiplier: float = 3.0

var xr_interface: XRInterface

var _spawn_transform: Transform3D
var _player_body: XRToolsPlayerBody
var _splash_player: AudioStreamPlayer
var _respawn_cooldown: bool = false

var _desktop_sim: Node
var _left_controller: XRController3D
var _left_movement_direct: XRToolsMovementDirect
var _base_vr_move_speed: float = 9.0
var _menu_speed_multiplier: float = 1.0
var _is_vr_sprinting: bool = false


func _ready() -> void:
	add_to_group(&"player")
	_spawn_transform = global_transform
	_player_body = get_node_or_null(^"PlayerBody") as XRToolsPlayerBody

	_splash_player = AudioStreamPlayer.new()
	_splash_player.name = "SeaSplashPlayer"
	add_child(_splash_player)

	if _player_body and not _player_body.get_node_or_null(^"PlayerBelt"):
		var belt: Node3D = PLAYER_BELT_SCRIPT.new()
		belt.name = "PlayerBelt"
		_player_body.add_child(belt)

	if not get_node_or_null(^"SoundManager"):
		var sm: Node = SOUND_MANAGER_SCRIPT.new()
		sm.name = "SoundManager"
		add_child(sm)

	xr_interface = XRServer.find_interface("OpenXR")
	_desktop_sim = get_node_or_null(^"DesktopSimulator")
	var is_android := OS.get_name() == "Android"
	var is_vr := not force_desktop_mode and xr_interface != null and xr_interface.is_initialized()

	if is_vr:
		print("[Player] OpenXR успешно запущен!")
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		if _desktop_sim:
			_desktop_sim.queue_free()
			_desktop_sim = null
		_setup_vr_left_controller()
		return

	get_viewport().use_xr = false

	if is_android:
		push_error("[Player] OpenXR не инициализирован на Android! Включите 'Use Gradle Build' и установите Android Build Template.")
		if _desktop_sim:
			_desktop_sim.queue_free()
			_desktop_sim = null
		return

	print("[Player] OpenXR не инициализирован. Запуск DesktopSimulator.")
	if not _desktop_sim:
		_desktop_sim = DESKTOP_SIM_SCRIPT.new()
		_desktop_sim.name = "DesktopSimulator"
		add_child(_desktop_sim)

	_desktop_sim.set(&"sprint_multiplier", sprint_multiplier)
	_desktop_sim.call(&"activate")


## Публичный сеттер множителя скорости для будущего VR-меню (работает в VR и на ПК)
func set_speed_multiplier(multiplier: float) -> void:
	_menu_speed_multiplier = maxf(multiplier, 0.1)
	_apply_vr_speed()
	if is_instance_valid(_desktop_sim) and _desktop_sim.has_method(&"set_speed_multiplier"):
		_desktop_sim.call(&"set_speed_multiplier", _menu_speed_multiplier)


## Телепортирует игрока обратно на место спавна после падения в море и проигрывает всплеск
func respawn_from_sea(splash_stream: AudioStream = null) -> void:
	if _respawn_cooldown or not is_instance_valid(_player_body):
		return

	_respawn_cooldown = true
	_player_body.velocity = Vector3.ZERO
	_player_body.ground_velocity = Vector3.ZERO
	_player_body.teleport(_spawn_transform)

	if splash_stream and is_instance_valid(_splash_player):
		_splash_player.stream = splash_stream
		_splash_player.play()

	var screen := get_node_or_null(^"Head/ScreenEffect/ScreenEffectMesh")
	if screen and screen.has_method(&"trigger_effect"):
		screen.trigger_effect(Color(0.08, 0.35, 0.55), 0.35)

	SOUND_MANAGER_SCRIPT.rumble(&"sea_splash", 0.65, 220)
	get_tree().create_timer(0.4).timeout.connect(func() -> void: _respawn_cooldown = false)


func _setup_vr_left_controller() -> void:
	_left_controller = get_node_or_null(^"LeftHand") as XRController3D
	_left_movement_direct = XRToolsMovementDirect.find_left(self)
	if _left_movement_direct:
		_base_vr_move_speed = _left_movement_direct.max_speed

	if _left_controller:
		_left_controller.button_pressed.connect(_on_left_controller_button_pressed)
		_left_controller.button_released.connect(_on_left_controller_button_released)


func _on_left_controller_button_pressed(button_name: String) -> void:
	match button_name:
		"primary_click":
			_is_vr_sprinting = true
			_apply_vr_speed()
		"ax_button":
			_set_vr_time_of_day(DAY_NIGHT_SCRIPT.TimeOfDay.DAY)
		"by_button":
			_set_vr_time_of_day(DAY_NIGHT_SCRIPT.TimeOfDay.NIGHT)


func _on_left_controller_button_released(button_name: String) -> void:
	if button_name == "primary_click":
		_is_vr_sprinting = false
		_apply_vr_speed()


func _set_vr_time_of_day(phase: int) -> void:
	var cycle := get_tree().get_first_node_in_group(&"day_night_cycle")
	if not cycle or not cycle.has_method(&"set_time_of_day"):
		return

	cycle.call(&"set_time_of_day", phase)
	SOUND_MANAGER_SCRIPT.rumble(&"vr_time_switch", 0.25, 40, [&"left_hand"])


func _apply_vr_speed() -> void:
	if is_instance_valid(_left_movement_direct):
		var sprint := sprint_multiplier if _is_vr_sprinting else 1.0
		_left_movement_direct.max_speed = _base_vr_move_speed * _menu_speed_multiplier * sprint
