class_name PlayerBelt
extends Node3D

## Пояс быстрого доступа (4 слота XRToolsSnapZone), отслеживающий высоту талии в VR и на ПК.

const SOUND_MANAGER := preload("res://scn/audio/sound_manager.gd")

const IDLE_RING_COLOR := Color(0.32, 0.24, 0.16)
const CLOSE_RING_COLOR := Color(0.92, 0.68, 0.24)

@export_group("Настройки пояса")
## Радиус захвата каждого слота на поясе
@export_range(0.06, 0.25, 0.01) var slot_grab_distance: float = 0.11
## Доля высоты от пола до камеры для уровня талии
@export_range(0.35, 0.75, 0.02) var waist_height_ratio: float = 0.56
## Локальные смещения 4 слотов (слева-сбоку до справа-сбоку)
@export var slot_offsets: Array[Vector3] = [
	Vector3(-0.25, 0.0, -0.07),
	Vector3(-0.11, 0.0, -0.21),
	Vector3(0.11, 0.0, -0.21),
	Vector3(0.25, 0.0, -0.07),
]

var _player_body: XRToolsPlayerBody
var _head: XRCamera3D
var _slots: Array[XRToolsSnapZone] = []
var _rings: Array[MeshInstance3D] = []
var _ring_mats: Array[StandardMaterial3D] = []


func _ready() -> void:
	_player_body = get_parent() as XRToolsPlayerBody
	if not _player_body:
		_player_body = XRToolsPlayerBody.find_instance(self)
	if _player_body:
		_head = _player_body.camera_node
	if not _head and get_parent() and get_parent().get_parent():
		_head = get_parent().get_parent().get_node_or_null(^"Head") as XRCamera3D

	_build_slots()
	_update_waist_height()


func _physics_process(_delta: float) -> void:
	_update_waist_height()


## Возвращает массив всех слотов пояса
func get_slots() -> Array[XRToolsSnapZone]:
	return _slots


func _update_waist_height() -> void:
	if not is_instance_valid(_player_body) or not is_instance_valid(_head):
		return
	var eye_h := _head.global_position.y - _player_body.global_position.y
	position.y = clampf(eye_h * waist_height_ratio, 0.28, 1.15)


func _build_slots() -> void:
	var torus := TorusMesh.new()
	torus.inner_radius = 0.040
	torus.outer_radius = 0.054
	torus.rings = 14
	torus.ring_segments = 6

	for i: int in slot_offsets.size():
		var snap := XRToolsSnapZone.new()
		snap.name = "BeltSlot%d" % (i + 1)
		snap.position = slot_offsets[i]
		snap.grab_distance = slot_grab_distance
		snap.snap_mode = XRToolsSnapZone.SnapMode.DROPPED
		# Слой 3 (4) для захвата рукой XRToolsFunctionPickup; маска 3 + 17 для лежащих и удерживаемых предметов
		snap.collision_layer = 4
		snap.collision_mask = 4 | 65536
		snap.monitoring = true
		snap.monitorable = true

		var col := CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var sphere := SphereShape3D.new()
		sphere.radius = slot_grab_distance
		col.shape = sphere
		snap.add_child(col)

		var mat := StandardMaterial3D.new()
		mat.albedo_color = IDLE_RING_COLOR
		mat.roughness = 0.85
		mat.emission_enabled = true
		mat.emission = CLOSE_RING_COLOR
		mat.emission_energy_multiplier = 0.0

		var ring := MeshInstance3D.new()
		ring.name = "SlotRing"
		ring.mesh = torus
		ring.material_override = mat
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		snap.add_child(ring)

		snap.add_to_group(&"belt_slot")
		add_child(snap)

		snap.has_picked_up.connect(_on_slot_picked_up.bind(i))
		snap.has_dropped.connect(_on_slot_dropped.bind(i))
		snap.close_highlight_updated.connect(_on_slot_close_highlight.bind(i))

		_slots.push_back(snap)
		_rings.push_back(ring)
		_ring_mats.push_back(mat)


func _on_slot_picked_up(_what: Node3D, idx: int) -> void:
	if idx < _rings.size() and is_instance_valid(_rings[idx]):
		_rings[idx].visible = false
	_set_ring_highlight(idx, false)

	var snap := _slots[idx]
	SOUND_MANAGER.play_action(&"pickup", snap.global_position, 1.05, 1.15)
	SOUND_MANAGER.rumble(&"belt_snap", 0.35, 50)


func _on_slot_dropped(idx: int) -> void:
	if idx < _rings.size() and is_instance_valid(_rings[idx]):
		_rings[idx].visible = true
	_set_ring_highlight(idx, false)

	var snap := _slots[idx]
	SOUND_MANAGER.play_action(&"drop", snap.global_position, 1.0, 1.12)
	SOUND_MANAGER.rumble(&"belt_take", 0.22, 35)


func _on_slot_close_highlight(_snap: Variant, is_close: bool, idx: int) -> void:
	_set_ring_highlight(idx, is_close)


func _set_ring_highlight(idx: int, active: bool) -> void:
	if idx >= _ring_mats.size():
		return
	var mat := _ring_mats[idx]
	if active:
		mat.albedo_color = CLOSE_RING_COLOR
		mat.emission_energy_multiplier = 0.75
	else:
		mat.albedo_color = IDLE_RING_COLOR
		mat.emission_energy_multiplier = 0.0
