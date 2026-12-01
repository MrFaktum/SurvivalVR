extends XROrigin3D

## Точка входа игрока: переключает VR-режим (OpenXR) и ПК-симулятор.

## Принудительно запустить ПК-тестировщик даже при подключенном шлеме (только на ПК)
@export var force_desktop_mode: bool = false

var xr_interface: XRInterface


func _ready() -> void:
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
