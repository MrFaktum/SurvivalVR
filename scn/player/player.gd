extends XROrigin3D

## Точка входа игрока: переключает VR-режим (OpenXR) и ПК-симулятор, а также обрабатывает респавн.

## Принудительно запустить ПК-тестировщик даже при подключенном шлеме (только на ПК)
@export var force_desktop_mode: bool = false

var xr_interface: XRInterface

var _spawn_transform: Transform3D
var _player_body: XRToolsPlayerBody
var _splash_player: AudioStreamPlayer
var _respawn_cooldown: bool = false


func _ready() -> void:
	_spawn_transform = global_transform
	_player_body = get_node_or_null(^"PlayerBody") as XRToolsPlayerBody

	_splash_player = AudioStreamPlayer.new()
	_splash_player.name = "SeaSplashPlayer"
	add_child(_splash_player)

	xr_interface = XRServer.find_interface("OpenXR")
	var desktop_sim := get_node_or_null(^"DesktopSimulator") as DesktopSimulator
	var is_android := OS.get_name() == "Android"
	var is_vr := not force_desktop_mode and xr_interface != null and xr_interface.is_initialized()

	if is_vr:
		print("[Player] OpenXR успешно запущен!")
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		if desktop_sim:
			desktop_sim.queue_free()
		return

	get_viewport().use_xr = false

	if is_android:
		push_error("[Player] OpenXR не инициализирован на Android! Включите 'Use Gradle Build' и установите Android Build Template.")
		if desktop_sim:
			desktop_sim.queue_free()
		return

	print("[Player] OpenXR не инициализирован. Запуск DesktopSimulator.")
	if not desktop_sim:
		desktop_sim = DesktopSimulator.new()
		desktop_sim.name = "DesktopSimulator"
		add_child(desktop_sim)

	desktop_sim.activate()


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

	if XRServer.primary_interface:
		var rumble := XRToolsRumbleEvent.new()
		rumble.magnitude = 0.65
		rumble.duration_ms = 220
		XRToolsRumbleManager.add(&"sea_splash", rumble)

	get_tree().create_timer(0.4).timeout.connect(func() -> void: _respawn_cooldown = false)
