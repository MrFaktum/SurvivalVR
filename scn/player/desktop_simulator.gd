class_name DesktopSimulator
extends Node

## ПК-симулятор VR-игрока поверх нод XROrigin3D, XRToolsPlayerBody и XRToolsFunctionPickup.

const DAY_NIGHT_SCRIPT := preload("res://scn/main/day_night_cycle.gd")

const STANDING_EYE_HEIGHT: float = 1.65
const CROUCH_EYE_HEIGHT: float = 0.55
const SWING_DURATION: float = 0.24
const PITCH_LIMIT_RAD: float = deg_to_rad(85.0)
const HAND_BLEND_SPEED: float = 18.0
const DROP_FORWARD_PUSH: float = 0.8

const DESKTOP_KEY_BINDINGS: Dictionary[StringName, Key] = {
	&"desktop_move_forward": KEY_W,
	&"desktop_move_back": KEY_S,
	&"desktop_move_left": KEY_A,
	&"desktop_move_right": KEY_D,
	&"desktop_jump": KEY_SPACE,
	&"desktop_crouch": KEY_CTRL,
	&"desktop_sprint": KEY_SHIFT,
	&"desktop_drop_left": KEY_Q,
	&"desktop_drop_right": KEY_G,
	&"desktop_use": KEY_E,
	&"desktop_watch": KEY_TAB,
	&"desktop_swap_hands": KEY_F,
	&"desktop_slot_1": KEY_1,
	&"desktop_slot_2": KEY_2,
	&"desktop_slot_3": KEY_3,
	&"desktop_slot_4": KEY_4,
	&"desktop_toggle_cursor": KEY_ESCAPE,
	&"desktop_time_pause": KEY_P,
	&"desktop_time_dawn": KEY_L,
	&"desktop_time_day": KEY_SEMICOLON,
	&"desktop_time_dusk": KEY_APOSTROPHE,
	&"desktop_time_night": KEY_BACKSLASH,
}

const DESKTOP_MOUSE_BINDINGS: Dictionary[StringName, MouseButton] = {
	&"desktop_left_action": MOUSE_BUTTON_LEFT,
	&"desktop_right_action": MOUSE_BUTTON_RIGHT,
}

@export var order: int = 15

@export_group("Движение и камера")
@export_range(0.0005, 0.01, 0.0001) var mouse_sensitivity: float = 0.0022
@export_range(1.6, 12.0, 0.1) var walk_speed: float = 5.0
@export_range(1.6, 6.0, 0.1) var crouch_speed: float = 2.2
@export_range(1.0, 6.0, 0.5) var sprint_multiplier: float = 3.0
@export_range(1.0, 10.0, 0.1) var crouch_transition_rate: float = 4.0

@export_group("Взаимодействие и пояс")
@export_range(0.5, 5.0, 0.1) var grab_range: float = 2.2
@export var belt_slots: Array[XRToolsSnapZone] = []

var enabled: bool = false
var is_active: bool = false

var _player_body: XRToolsPlayerBody
var _ceiling_cast: ShapeCast3D
var _head: XRCamera3D
var _left_hand: XRController3D
var _right_hand: XRController3D
var _left_pickup: XRToolsFunctionPickup
var _right_pickup: XRToolsFunctionPickup
var _left_hand_visual: XRToolsHand
var _right_hand_visual: XRToolsHand
var _grab_ray: RayCast3D
var _hud_layer: CanvasLayer
var _crosshair: ColorRect
var _hovered_pickable: XRToolsPickable

var _pitch: float = 0.0
var _current_eye_height: float = STANDING_EYE_HEIGHT
var _is_crouching: bool = false
var _menu_speed_multiplier: float = 1.0
var _left_swing_t: float = -1.0
var _right_swing_t: float = -1.0
var _two_hand_phase: float = 0.0
var _left_local_to_head: Transform3D
var _right_local_to_head: Transform3D
var _left_grip_forced: bool = false
var _right_grip_forced: bool = false


func _ready() -> void:
	set_process(false)
	set_physics_process(false)
	set_process_unhandled_input(false)


func activate() -> void:
	if enabled:
		return

	var origin := get_parent() as XROrigin3D
	assert(origin != null, "[DesktopSimulator] Узел должен быть дочерним для Player (XROrigin3D).")

	_player_body = origin.get_node_or_null(^"PlayerBody") as XRToolsPlayerBody
	if not _player_body:
		_player_body = XRToolsPlayerBody.find_instance(self)
	_head = origin.get_node_or_null(^"Head") as XRCamera3D
	_left_hand = origin.get_node_or_null(^"LeftHand") as XRController3D
	_right_hand = origin.get_node_or_null(^"RightHand") as XRController3D
	assert(_player_body and _head and _left_hand and _right_hand,
		"[DesktopSimulator] Не найдены PlayerBody / Head / LeftHand / RightHand.")

	_left_pickup = XRToolsFunctionPickup.find_instance(_left_hand)
	_right_pickup = XRToolsFunctionPickup.find_instance(_right_hand)
	_left_hand_visual = XRToolsHand.find_instance(_left_hand)
	_right_hand_visual = XRToolsHand.find_instance(_right_hand)
	assert(_left_pickup and _right_pickup, "[DesktopSimulator] Не найдены XRToolsFunctionPickup.")

	_current_eye_height = STANDING_EYE_HEIGHT
	_head.position = Vector3(0.0, _current_eye_height, 0.0)
	_head.rotation = Vector3.ZERO
	_player_body.player_calibrate_height = false
	_player_body.player_height_offset = 0.0
	_player_body.player_height_min = minf(_player_body.player_height_min, CROUCH_EYE_HEIGHT + _player_body.player_head_height)

	if not _player_body._movement_providers.has(self):
		_player_body._movement_providers.push_back(self)
		_player_body._movement_providers.sort_custom(_player_body.sort_by_order)

	_register_input_actions()
	_setup_ceiling_cast()
	_setup_grab_ray()
	_build_hud()

	_left_local_to_head = _get_rest_local_transform(true)
	_right_local_to_head = _get_rest_local_transform(false)
	_apply_hand_transforms_to_origin()

	process_physics_priority = -90
	enabled = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	set_process(true)
	set_physics_process(true)
	set_process_unhandled_input(true)


func set_speed_multiplier(multiplier: float) -> void:
	_menu_speed_multiplier = maxf(multiplier, 0.1)


func physics_pre_movement(_delta: float, _player_body_ref: XRToolsPlayerBody) -> void:
	pass


func physics_movement(_delta: float, player_body: XRToolsPlayerBody, _disabled: bool) -> bool:
	if not enabled or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return false

	var move_input := Input.get_vector(&"desktop_move_left", &"desktop_move_right", &"desktop_move_back", &"desktop_move_forward")
	if move_input.length_squared() > 0.001:
		var base_speed := crouch_speed if _is_crouching else walk_speed
		var sprint := sprint_multiplier if Input.is_action_pressed(&"desktop_sprint") else 1.0
		var speed := base_speed * _menu_speed_multiplier * sprint
		player_body.ground_control_velocity += move_input * speed
		var vel_len := player_body.ground_control_velocity.length()
		if vel_len > speed:
			player_body.ground_control_velocity *= speed / vel_len

	if Input.is_action_pressed(&"desktop_jump"):
		player_body.request_jump()
	return false


func _unhandled_input(event: InputEvent) -> void:
	if not enabled:
		return

	if event.is_action_pressed(&"desktop_toggle_cursor") and not event.is_echo():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()
		return

	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		_player_body.rotate_player(motion.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - motion.relative.y * mouse_sensitivity, -PITCH_LIMIT_RAD, PITCH_LIMIT_RAD)
		_head.rotation = Vector3(_pitch, 0.0, 0.0)
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			_handle_page_scroll(mb.button_index == MOUSE_BUTTON_WHEEL_DOWN)
			return

	if event.is_echo():
		return

	if event.is_action_pressed(&"desktop_left_action"):
		_handle_hand_action(true)
	elif event.is_action_pressed(&"desktop_right_action"):
		_handle_hand_action(false)
	elif event.is_action_pressed(&"desktop_drop_left"):
		_drop_from_hand(true)
	elif event.is_action_pressed(&"desktop_drop_right"):
		_drop_from_hand(false)
	elif event.is_action_pressed(&"desktop_swap_hands"):
		_swap_hands()
	elif event.is_action_pressed(&"desktop_slot_1"):
		_handle_belt_slot(0)
	elif event.is_action_pressed(&"desktop_slot_2"):
		_handle_belt_slot(1)
	elif event.is_action_pressed(&"desktop_slot_3"):
		_handle_belt_slot(2)
	elif event.is_action_pressed(&"desktop_slot_4"):
		_handle_belt_slot(3)
	elif event.is_action_pressed(&"desktop_time_pause"):
		_handle_time_pause()
	elif event.is_action_pressed(&"desktop_time_dawn"):
		_handle_time_phase(DAY_NIGHT_SCRIPT.TimeOfDay.DAWN)
	elif event.is_action_pressed(&"desktop_time_day"):
		_handle_time_phase(DAY_NIGHT_SCRIPT.TimeOfDay.DAY)
	elif event.is_action_pressed(&"desktop_time_dusk"):
		_handle_time_phase(DAY_NIGHT_SCRIPT.TimeOfDay.DUSK)
	elif event.is_action_pressed(&"desktop_time_night"):
		_handle_time_phase(DAY_NIGHT_SCRIPT.TimeOfDay.NIGHT)


func _physics_process(delta: float) -> void:
	_update_crouch(delta)
	_update_hands_motion(delta)
	_apply_hand_transforms_to_origin()
	_feed_pickup_velocity_averagers(delta)
	_sync_hand_grips()


func _process(_delta: float) -> void:
	_apply_hand_transforms_to_origin()
	_sync_visual_hands_transform()
	_update_crosshair_target()


func _exit_tree() -> void:
	if enabled and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _register_input_actions() -> void:
	for action: StringName in DESKTOP_KEY_BINDINGS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			var key_ev := InputEventKey.new()
			key_ev.physical_keycode = DESKTOP_KEY_BINDINGS[action]
			InputMap.action_add_event(action, key_ev)

	for action: StringName in DESKTOP_MOUSE_BINDINGS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			var mb_ev := InputEventMouseButton.new()
			mb_ev.button_index = DESKTOP_MOUSE_BINDINGS[action]
			InputMap.action_add_event(action, mb_ev)


func _setup_ceiling_cast() -> void:
	_ceiling_cast = ShapeCast3D.new()
	_ceiling_cast.name = "DesktopCeilingCast"
	_ceiling_cast.enabled = false
	_ceiling_cast.exclude_parent = true
	_ceiling_cast.collision_mask = _player_body.collision_mask
	_ceiling_cast.max_results = 1
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(_player_body.player_radius - 0.02, 0.05)
	_ceiling_cast.shape = sphere
	_ceiling_cast.add_exception(_player_body)
	_player_body.add_child(_ceiling_cast)


func _setup_grab_ray() -> void:
	_grab_ray = RayCast3D.new()
	_grab_ray.name = "DesktopGrabRay"
	_grab_ray.target_position = Vector3(0.0, 0.0, -grab_range)
	_grab_ray.collision_mask = _right_pickup.grab_collision_mask | 1
	_grab_ray.collide_with_areas = false
	_grab_ray.collide_with_bodies = true
	_grab_ray.add_exception(_player_body)
	_head.add_child(_grab_ray)


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "DesktopHUD"
	_hud_layer.layer = 10
	add_child(_hud_layer)

	_crosshair = ColorRect.new()
	_crosshair.name = "Crosshair"
	_crosshair.custom_minimum_size = Vector2(6.0, 6.0)
	_crosshair.size = Vector2(6.0, 6.0)
	_crosshair.color = Color(1.0, 1.0, 1.0, 0.75)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.offset_left = -3.0
	_crosshair.offset_top = -3.0
	_crosshair.offset_right = 3.0
	_crosshair.offset_bottom = 3.0
	_hud_layer.add_child(_crosshair)

	var panel := PanelContainer.new()
	panel.name = "ControlsHint"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.position = Vector2(14.0, 14.0)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.07, 0.52)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(8)
	panel.add_theme_stylebox_override(&"panel", style)

	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override(&"font_size", 13)
	label.text = (
		"ПК-режим (Esc — курсор)\n"
		+ "WASD: шаг | Shift: бег x3 | Space: прыжок | Ctrl: присед\n"
		+ "ЛКМ / ПКМ: левая / правая рука | Колесо: страницы дощечки\n"
		+ "Q / G: бросить (Л / П) | F: поменять руки | E: ко рту / две руки\n"
		+ "Tab: часы | 1-4: пояс | P: пауза | L ; ' \\: рассвет/день/закат/ночь"
	)
	panel.add_child(label)
	_hud_layer.add_child(panel)


func _handle_page_scroll(forward: bool) -> void:
	var method := &"next_page" if forward else &"prev_page"
	var right_obj := _right_pickup.picked_up_object
	if is_instance_valid(right_obj) and right_obj.has_method(method):
		right_obj.call(method)
		return
	var left_obj := _left_pickup.picked_up_object
	if is_instance_valid(left_obj) and left_obj.has_method(method):
		left_obj.call(method)


func _handle_time_pause() -> void:
	var cycle := get_tree().get_first_node_in_group(&"day_night_cycle")
	if cycle and cycle.has_method(&"toggle_pause"):
		cycle.call(&"toggle_pause")


func _handle_time_phase(phase: int) -> void:
	var cycle := get_tree().get_first_node_in_group(&"day_night_cycle")
	if cycle and cycle.has_method(&"set_time_of_day"):
		cycle.call(&"set_time_of_day", phase)


func _update_crouch(delta: float) -> void:
	var want_crouch := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and Input.is_action_pressed(&"desktop_crouch")
	_is_crouching = want_crouch

	var target_eye := CROUCH_EYE_HEIGHT if want_crouch else _get_ceiling_safe_eye_height()
	var rate := minf(crouch_transition_rate, _player_body.player_height_rate)
	_current_eye_height = move_toward(_current_eye_height, target_eye, rate * delta)
	_head.position.y = _current_eye_height

	if _current_eye_height < STANDING_EYE_HEIGHT - 0.005:
		_player_body.override_player_height(&"desktop_crouch", _current_eye_height + _player_body.player_head_height)
	else:
		_current_eye_height = STANDING_EYE_HEIGHT
		_head.position.y = STANDING_EYE_HEIGHT
		_player_body.override_player_height(&"desktop_crouch", -1.0)


func _get_ceiling_safe_eye_height() -> float:
	if _current_eye_height >= STANDING_EYE_HEIGHT - 0.001 or not is_instance_valid(_ceiling_cast):
		return STANDING_EYE_HEIGHT

	var current_top := _current_eye_height + _player_body.player_head_height
	var needed_up := (STANDING_EYE_HEIGHT + _player_body.player_head_height) - current_top
	if needed_up <= 0.01:
		return STANDING_EYE_HEIGHT

	var sphere := _ceiling_cast.shape as SphereShape3D
	_ceiling_cast.position = Vector3(0.0, current_top - sphere.radius, 0.0)
	_ceiling_cast.target_position = Vector3.UP * needed_up
	_ceiling_cast.force_shapecast_update()
	if not _ceiling_cast.is_colliding():
		return STANDING_EYE_HEIGHT

	var safe_up := needed_up * _ceiling_cast.get_closest_collision_safe_fraction()
	return clampf(_current_eye_height + safe_up, CROUCH_EYE_HEIGHT, STANDING_EYE_HEIGHT)


func _update_hands_motion(delta: float) -> void:
	var has_left := is_instance_valid(_left_pickup.picked_up_object)
	var has_right := is_instance_valid(_right_pickup.picked_up_object)
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var use_held := captured and Input.is_action_pressed(&"desktop_use")
	var watch_held := captured and Input.is_action_pressed(&"desktop_watch")

	if _left_swing_t >= 0.0:
		_left_swing_t += delta
		if _left_swing_t >= SWING_DURATION:
			_left_swing_t = -1.0

	if _right_swing_t >= 0.0:
		_right_swing_t += delta
		if _right_swing_t >= SWING_DURATION:
			_right_swing_t = -1.0

	var left_target := _get_rest_local_transform(true)
	var right_target := _get_rest_local_transform(false)
	var left_fast := false
	var right_fast := false

	if use_held and has_left and has_right:
		_two_hand_phase += delta * 22.0
		var stroke := sin(_two_hand_phase)
		left_target = Transform3D(Basis.from_euler(Vector3(0.25, -0.45, -0.35)), Vector3(-0.055 + 0.025 * stroke, -0.18 + 0.055 * stroke, -0.44 + 0.045 * stroke))
		right_target = Transform3D(Basis.from_euler(Vector3(0.25, 0.45, 0.35)), Vector3(0.055 - 0.025 * stroke, -0.18 - 0.055 * stroke, -0.44 - 0.045 * stroke))
		left_fast = true
		right_fast = true
	else:
		_two_hand_phase = 0.0
		if use_held and has_right:
			right_target = _get_mouth_local_transform(false)
		elif _right_swing_t >= 0.0:
			right_target = _get_swing_local_transform(false, _right_swing_t)
			right_fast = true

		if use_held and not has_right and has_left:
			left_target = _get_mouth_local_transform(true)
		elif watch_held:
			left_target = _get_watch_local_transform()
		elif _left_swing_t >= 0.0:
			left_target = _get_swing_local_transform(true, _left_swing_t)
			left_fast = true

	_left_local_to_head = _left_local_to_head.interpolate_with(left_target, 1.0 - exp((-42.0 if left_fast else -HAND_BLEND_SPEED) * delta))
	_right_local_to_head = _right_local_to_head.interpolate_with(right_target, 1.0 - exp((-42.0 if right_fast else -HAND_BLEND_SPEED) * delta))


func _apply_hand_transforms_to_origin() -> void:
	_left_hand.transform = _head.transform * _left_local_to_head
	_right_hand.transform = _head.transform * _right_local_to_head


func _sync_visual_hands_transform() -> void:
	if is_instance_valid(_left_hand_visual):
		_left_hand_visual.global_transform = _left_hand.global_transform * _left_hand_visual._transform
	if is_instance_valid(_right_hand_visual):
		_right_hand_visual.global_transform = _right_hand.global_transform * _right_hand_visual._transform


func _feed_pickup_velocity_averagers(delta: float) -> void:
	if is_instance_valid(_left_pickup):
		var left_ref := _left_pickup.picked_up_object if is_instance_valid(_left_pickup.picked_up_object) else _left_pickup
		_left_pickup._velocity_averager.add_transform(delta, left_ref.global_transform)
	if is_instance_valid(_right_pickup):
		var right_ref := _right_pickup.picked_up_object if is_instance_valid(_right_pickup.picked_up_object) else _right_pickup
		_right_pickup._velocity_averager.add_transform(delta, right_ref.global_transform)


func _sync_hand_grips() -> void:
	var want_left := is_instance_valid(_left_pickup.picked_up_object) or _left_swing_t >= 0.0
	if want_left != _left_grip_forced:
		_left_grip_forced = want_left
		if is_instance_valid(_left_hand_visual):
			_left_hand_visual.force_grip_trigger(0.85 if want_left else -1.0, 0.85 if want_left else -1.0)

	var want_right := is_instance_valid(_right_pickup.picked_up_object) or _right_swing_t >= 0.0
	if want_right != _right_grip_forced:
		_right_grip_forced = want_right
		if is_instance_valid(_right_hand_visual):
			_right_hand_visual.force_grip_trigger(0.85 if want_right else -1.0, 0.85 if want_right else -1.0)


func _update_crosshair_target() -> void:
	var target := _get_aimed_pickable()
	if target != _hovered_pickable:
		if is_instance_valid(_hovered_pickable):
			_hovered_pickable.request_highlight(self, false)
		_hovered_pickable = target
		if is_instance_valid(_hovered_pickable):
			_hovered_pickable.request_highlight(self, true)

	if is_instance_valid(_crosshair):
		var can_grab_any := not is_instance_valid(_left_pickup.picked_up_object) or not is_instance_valid(_right_pickup.picked_up_object)
		_crosshair.color = Color(0.45, 1.0, 0.55, 0.95) if (target and can_grab_any) else Color(1.0, 1.0, 1.0, 0.75)


func _get_aimed_pickable() -> XRToolsPickable:
	if not is_instance_valid(_grab_ray):
		return null
	_grab_ray.force_raycast_update()
	if not _grab_ray.is_colliding():
		return null
	var pickable := _grab_ray.get_collider() as XRToolsPickable
	if not pickable or not pickable.enabled:
		return null
	if pickable == _left_pickup.picked_up_object or pickable == _right_pickup.picked_up_object:
		return null
	return pickable


func _handle_hand_action(is_left: bool) -> void:
	var pickup := _left_pickup if is_left else _right_pickup
	if is_instance_valid(pickup.picked_up_object):
		_start_swing(is_left)
		return

	var target := _get_aimed_pickable()
	if target and target.can_pick_up(pickup):
		if target == _hovered_pickable:
			target.request_highlight(self, false)
			_hovered_pickable = null
		pickup._pick_up_object(target)
		_sync_hand_grips()
		return

	_start_swing(is_left)


func _start_swing(is_left: bool) -> void:
	if is_left:
		_left_swing_t = 0.0
	else:
		_right_swing_t = 0.0


func _drop_from_hand(is_left: bool) -> void:
	var pickup := _left_pickup if is_left else _right_pickup
	var item := pickup.picked_up_object
	if not is_instance_valid(item):
		return

	pickup.drop_object()
	var rb := item as RigidBody3D
	if rb and not rb.freeze and rb.linear_velocity.length_squared() < 0.25:
		rb.linear_velocity += (-_head.global_basis.z * DROP_FORWARD_PUSH) + Vector3.UP * 0.25
	_sync_hand_grips()


func _swap_hands() -> void:
	var left_item := _left_pickup.picked_up_object if is_instance_valid(_left_pickup.picked_up_object) else null
	var right_item := _right_pickup.picked_up_object if is_instance_valid(_right_pickup.picked_up_object) else null
	if not left_item and not right_item:
		return

	if left_item:
		_left_pickup.drop_object()
	if right_item:
		_right_pickup.drop_object()

	if right_item and right_item.can_pick_up(_left_pickup):
		_left_pickup._pick_up_object(right_item)
	if left_item and left_item.can_pick_up(_right_pickup):
		_right_pickup._pick_up_object(left_item)
	_sync_hand_grips()


func _handle_belt_slot(slot_index: int) -> void:
	var slot := _resolve_belt_slot(slot_index)
	if not is_instance_valid(slot):
		print("[DesktopSimulator] Слот пояса %d пока пуст (нет XRToolsSnapZone)." % (slot_index + 1))
		return
	if not slot.enabled:
		return

	var hand_item := _right_pickup.picked_up_object if is_instance_valid(_right_pickup.picked_up_object) else null
	var slot_item := slot.picked_up_object if is_instance_valid(slot.picked_up_object) else null

	if hand_item and not slot_item:
		if not _can_snap_to_zone(hand_item, slot):
			return
		_right_pickup.drop_object()
		if hand_item.can_pick_up(slot):
			slot.pick_up_object(hand_item)
	elif not hand_item and slot_item:
		if slot.can_pick_up(_right_pickup):
			slot.drop_object()
			_right_pickup._pick_up_object(slot_item)
	elif hand_item and slot_item:
		if not _can_snap_to_zone(hand_item, slot) or not slot.can_pick_up(_right_pickup):
			return
		_right_pickup.drop_object()
		slot.drop_object()
		if hand_item.can_pick_up(slot):
			slot.pick_up_object(hand_item)
		if slot_item.can_pick_up(_right_pickup):
			_right_pickup._pick_up_object(slot_item)

	_sync_hand_grips()


func _resolve_belt_slot(slot_index: int) -> XRToolsSnapZone:
	if not belt_slots.is_empty():
		return belt_slots[slot_index] if slot_index < belt_slots.size() else null

	var found_idx: int = 0
	for node: Node in get_tree().get_nodes_in_group(&"belt_slot"):
		var snap := node as XRToolsSnapZone
		if not snap:
			continue
		if found_idx == slot_index:
			return snap
		found_idx += 1
	return null


func _can_snap_to_zone(item: Node3D, slot: XRToolsSnapZone) -> bool:
	if not item.has_method(&"pick_up"):
		return false
	if item.has_method(&"is_xr_class") and item.call(&"is_xr_class", "XRToolsClimbable"):
		return false
	if not slot.snap_require.is_empty() and not item.is_in_group(slot.snap_require):
		return false
	if not slot.snap_exclude.is_empty() and item.is_in_group(slot.snap_exclude):
		return false
	return true


func _get_rest_local_transform(is_left: bool) -> Transform3D:
	var side := -1.0 if is_left else 1.0
	return Transform3D(
		Basis.from_euler(Vector3(deg_to_rad(8.0), deg_to_rad(-10.0 * side), deg_to_rad(15.0 * side))),
		Vector3(0.24 * side, -0.22, -0.45)
	)


func _get_swing_local_transform(is_left: bool, elapsed: float) -> Transform3D:
	var u := clampf(elapsed / SWING_DURATION, 0.0, 1.0)
	var lunge_k := (1.0 - pow(1.0 - u / 0.38, 2.0)) if u < 0.38 else (1.0 - (u - 0.38) / 0.62)
	var side := -1.0 if is_left else 1.0
	var base := _get_rest_local_transform(is_left)
	base.origin += Vector3(-0.10 * side * lunge_k, 0.04 * lunge_k, -0.42 * lunge_k)
	base.basis = base.basis * Basis(Vector3.RIGHT, deg_to_rad(-48.0 * lunge_k))
	return base


func _get_mouth_local_transform(is_left: bool) -> Transform3D:
	var side := -1.0 if is_left else 1.0
	return Transform3D(
		Basis.from_euler(Vector3(deg_to_rad(28.0), 0.0, deg_to_rad(-22.0 * side))),
		Vector3(0.0, -0.13, -0.09)
	)


func _get_watch_local_transform() -> Transform3D:
	var rot := Basis(Vector3.RIGHT, deg_to_rad(10.0)) * Basis(Vector3.UP, deg_to_rad(-75.0))
	return Transform3D(rot, Vector3(-0.07, -0.11, -0.32))
