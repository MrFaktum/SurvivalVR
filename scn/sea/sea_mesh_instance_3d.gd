extends MeshInstance3D

## Анимация поверхности моря + триггер падения в воду (телепорт игрока и отключение предметов).

const WATER_TRIGGER_DEPTH: float = 40.0
const WATER_SIZE: float = 10000.0
const AUDIO_POOL_SIZE: int = 3
## Слои 1 (обычные RigidBody3D) + 3 (XRToolsPickable=4) + 4 (PlayerBody=8), без слоя 17 (в руках=65536)
const SEA_DETECT_MASK: int = 1 | 4 | 8

## Звук всплеска (если не задан в инспекторе — генерируется лёгкий процедурный всплеск)
@export var splash_sound: AudioStream
## Насколько глубоко ноги игрока должны уйти под воду до телепорта (0.0 = сразу на поверхности)
@export_range(0.0, 1.5, 0.05) var player_teleport_depth: float = 0.35
## Скорость прокрутки нормалей воды
@export var wave_scroll_speed := Vector2(0.5, 0.6)

var material: StandardMaterial3D

var _water_area: Area3D
var _audio_pool: Array[AudioStreamPlayer3D] = []
var _audio_index: int = 0
var _tracked_player_body: Node3D


func _ready() -> void:
	material = mesh.surface_get_material(0) as StandardMaterial3D
	if not splash_sound:
		splash_sound = _create_fallback_splash_wav()

	_setup_audio_pool()
	_setup_water_area()
	set_physics_process(false)


func _process(delta: float) -> void:
	if material:
		material.uv1_offset.x += wave_scroll_speed.x * delta
		material.uv1_offset.z += wave_scroll_speed.y * delta


func _physics_process(_delta: float) -> void:
	if not is_instance_valid(_tracked_player_body):
		_tracked_player_body = null
		set_physics_process(false)
		return

	var submerge := global_position.y - _tracked_player_body.global_position.y
	if submerge >= player_teleport_depth:
		var body := _tracked_player_body
		_tracked_player_body = null
		set_physics_process(false)
		_handle_player_submerged(body)


func _setup_audio_pool() -> void:
	for i: int in AUDIO_POOL_SIZE:
		var player := AudioStreamPlayer3D.new()
		player.name = "SplashAudio_%d" % i
		player.stream = splash_sound
		player.max_distance = 60.0
		player.unit_size = 4.0
		add_child(player)
		_audio_pool.push_back(player)


func _setup_water_area() -> void:
	_water_area = Area3D.new()
	_water_area.name = "SeaWaterArea"
	_water_area.collision_layer = 0
	_water_area.collision_mask = SEA_DETECT_MASK
	_water_area.monitoring = true
	_water_area.monitorable = false

	var col := CollisionShape3D.new()
	col.name = "WaterBox"
	var box := BoxShape3D.new()
	box.size = Vector3(WATER_SIZE, WATER_TRIGGER_DEPTH, WATER_SIZE)
	col.shape = box
	# Верхняя грань коробки на 5 см ниже видимой водной глади
	col.position = Vector3(0.0, -(WATER_TRIGGER_DEPTH * 0.5) - 0.05, 0.0)

	_water_area.add_child(col)
	add_child(_water_area)

	_water_area.body_entered.connect(_on_water_body_entered)
	_water_area.body_exited.connect(_on_water_body_exited)


func _on_water_body_entered(body: Node3D) -> void:
	if not is_instance_valid(body) or body is StaticBody3D:
		return

	if body is XRToolsPlayerBody or body.name == &"PlayerBody":
		if player_teleport_depth <= 0.05:
			_handle_player_submerged(body)
		else:
			_tracked_player_body = body
			set_physics_process(true)
		return

	# Пропускаем предметы, которые сейчас держит игрок
	if body.has_method(&"is_picked_up") and body.is_picked_up():
		return

	_play_splash_at(body.global_position)

	if body.has_method(&"on_fell_in_sea"):
		body.call_deferred(&"on_fell_in_sea")
	elif body is RigidBody3D:
		_disable_fallen_body.call_deferred(body as RigidBody3D)


func _on_water_body_exited(body: Node3D) -> void:
	if body == _tracked_player_body:
		_tracked_player_body = null
		set_physics_process(false)


func _handle_player_submerged(player_body: Node3D) -> void:
	var xr_origin := player_body.get_parent()
	if xr_origin and xr_origin.has_method(&"respawn_from_sea"):
		xr_origin.respawn_from_sea(splash_sound)


func _disable_fallen_body(rb: RigidBody3D) -> void:
	if not is_instance_valid(rb):
		return

	rb.visible = false
	rb.freeze = true
	rb.linear_velocity = Vector3.ZERO
	rb.angular_velocity = Vector3.ZERO
	rb.collision_layer = 0
	rb.collision_mask = 0

	if rb is XRToolsPickable:
		(rb as XRToolsPickable).enabled = false

	for child: Node in rb.get_children():
		var col := child as CollisionShape3D
		if col:
			col.disabled = true

	rb.process_mode = Node.PROCESS_MODE_DISABLED


func _play_splash_at(world_pos: Vector3) -> void:
	if _audio_pool.is_empty() or not splash_sound:
		return

	var player := _audio_pool[_audio_index]
	_audio_index = (_audio_index + 1) % _audio_pool.size()
	player.global_position = world_pos
	player.stream = splash_sound
	player.play()


func _create_fallback_splash_wav() -> AudioStreamWAV:
	const SAMPLE_RATE: int = 22050
	const DURATION: float = 0.42
	var sample_count: int = int(SAMPLE_RATE * DURATION)
	var data := PackedByteArray()
	data.resize(sample_count * 2)

	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var lp: float = 0.0

	for i: int in sample_count:
		var t := float(i) / float(sample_count)
		var env := minf(t / 0.04, 1.0) * pow(1.0 - t, 2.2)
		var noise := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.24)
		var sample_int := clampi(int(lp * env * 22000.0), -32767, 32767)
		data.encode_s16(i * 2, sample_int)

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	return wav
