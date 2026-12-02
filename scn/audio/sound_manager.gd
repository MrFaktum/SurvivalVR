class_name SoundManager
extends Node

## Центральный менеджер пространственного звука, эмбиента зон и вибрации (XRToolsRumbleManager).

const SAMPLE_RATE: int = 22050
const SFX_POOL_SIZE: int = 6

@export_group("Громкость и шаги")
@export_range(-40.0, 6.0, 0.5) var sfx_volume_db: float = -3.0
@export_range(-40.0, 6.0, 0.5) var ambient_volume_db: float = -15.0
@export_range(0.4, 2.5, 0.05) var step_distance: float = 1.15

@export_group("Звуки зон (перетащить .wav / .ogg или оставить пустым для заглушки)")
@export var ocean_ambient: AudioStream
@export var desert_ambient: AudioStream
@export var forest_ambient: AudioStream
@export var rain_ambient: AudioStream

@export_group("Звуки действий (перетащить .wav / .ogg или оставить пустым для заглушки)")
@export var pickup_sound: AudioStream
@export var drop_sound: AudioStream
@export var step_sound: AudioStream
@export var jump_sound: AudioStream
@export var land_sound: AudioStream
@export var eat_sound: AudioStream
@export var poison_sound: AudioStream
@export var page_turn_sound: AudioStream
@export var hit_wood_sound: AudioStream
@export var hit_stone_sound: AudioStream
@export var drink_sound: AudioStream

static var _instance: SoundManager

var _player_body: XRToolsPlayerBody
var _sfx_pool: Array[AudioStreamPlayer3D] = []
var _sfx_idx: int = 0
var _sfx_map: Dictionary[StringName, AudioStream] = {}
var _zone_map: Dictionary[StringName, AudioStream] = {}

var _base_ambient_player: AudioStreamPlayer
var _zone_ambient_player: AudioStreamPlayer
var _ambient_tween: Tween
var _active_zones: Array[StringName] = []

var _last_body_pos: Vector3
var _step_accum: float = 0.0
var _was_on_ground: bool = true
var _peak_fall_speed: float = 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_instance = self
	_rng.randomize()
	add_to_group(&"sound_manager")

	_ensure_fallback_streams()
	_rebuild_maps()
	_setup_audio_nodes()
	_connect_player_signals()


func _exit_tree() -> void:
	if _instance == self:
		_instance = null


func _physics_process(_delta: float) -> void:
	if not is_instance_valid(_player_body):
		set_physics_process(false)
		return

	var pos := _player_body.global_position
	var flat_dist := Vector2(pos.x - _last_body_pos.x, pos.z - _last_body_pos.z).length()
	_last_body_pos = pos

	var on_ground := _player_body.on_ground
	if not on_ground:
		_peak_fall_speed = maxf(_peak_fall_speed, -_player_body.velocity.y)
	elif not _was_on_ground:
		if _peak_fall_speed >= 2.6:
			_play_sfx(&"land", pos, 0.92, 1.08)
			_trigger_rumble(&"land", clampf(_peak_fall_speed / 10.0, 0.2, 0.65), 90, [&"all"])
		_peak_fall_speed = 0.0

	_was_on_ground = on_ground

	# Телепорты (расстояние > 3 м за кадр) не считаются шагом
	if on_ground and flat_dist < 3.0:
		_step_accum += flat_dist
		if _step_accum >= step_distance:
			_step_accum = 0.0
			_play_sfx(&"step", pos, 0.88, 1.14, -7.0)


## Воспроизводит звук действия по ключу в 3D-точке мира
static func play_action(action_id: StringName, world_pos: Vector3, pitch_min: float = 0.94, pitch_max: float = 1.06) -> void:
	if is_instance_valid(_instance):
		_instance._play_sfx(action_id, world_pos, pitch_min, pitch_max)


## Запускает вибрацию контроллеров (безопасно пропускается на ПК без OpenXR)
static func rumble(event_key: StringName, magnitude: float, duration_ms: int, trackers: Array = XRToolsRumbleManager.ALL_TRACKERS) -> void:
	if is_instance_valid(_instance):
		_instance._trigger_rumble(event_key, magnitude, duration_ms, trackers)


## Активирует фоновый звук зоны (desert, forest, rain и т.д.)
static func enter_zone(zone_id: StringName) -> void:
	if is_instance_valid(_instance):
		_instance._enter_zone_internal(zone_id)


## Выключает фоновый звук зоны
static func exit_zone(zone_id: StringName) -> void:
	if is_instance_valid(_instance):
		_instance._exit_zone_internal(zone_id)


func _enter_zone_internal(zone_id: StringName) -> void:
	if not _active_zones.has(zone_id):
		_active_zones.push_back(zone_id)
	_update_zone_ambient()


func _exit_zone_internal(zone_id: StringName) -> void:
	_active_zones.erase(zone_id)
	_update_zone_ambient()


func _update_zone_ambient() -> void:
	if not is_instance_valid(_zone_ambient_player) or not is_instance_valid(_base_ambient_player):
		return

	if _ambient_tween:
		_ambient_tween.kill()
	_ambient_tween = create_tween().set_parallel(true)

	if _active_zones.is_empty():
		_ambient_tween.tween_property(_base_ambient_player, ^"volume_db", ambient_volume_db, 1.2)
		_ambient_tween.tween_property(_zone_ambient_player, ^"volume_db", -50.0, 1.2)
		_ambient_tween.chain().tween_callback(_stop_zone_player_if_silent)
		return

	var current_zone := _active_zones[_active_zones.size() - 1]
	var stream := _zone_map.get(current_zone, null) as AudioStream
	if not stream:
		return

	if _zone_ambient_player.stream != stream or not _zone_ambient_player.playing:
		_zone_ambient_player.stream = stream
		_zone_ambient_player.volume_db = -50.0
		_zone_ambient_player.play()

	_ambient_tween.tween_property(_base_ambient_player, ^"volume_db", ambient_volume_db - 9.0, 1.2)
	_ambient_tween.tween_property(_zone_ambient_player, ^"volume_db", ambient_volume_db + 2.0, 1.2)


func _stop_zone_player_if_silent() -> void:
	if _active_zones.is_empty() and is_instance_valid(_zone_ambient_player):
		_zone_ambient_player.stop()


func _play_sfx(action_id: StringName, world_pos: Vector3, pitch_min: float = 0.94, pitch_max: float = 1.06, db_offset: float = 0.0) -> void:
	var stream := _sfx_map.get(action_id, null) as AudioStream
	if not stream or _sfx_pool.is_empty():
		return

	var player := _sfx_pool[_sfx_idx]
	_sfx_idx = (_sfx_idx + 1) % _sfx_pool.size()
	player.global_position = world_pos
	player.stream = stream
	player.volume_db = sfx_volume_db + db_offset
	player.pitch_scale = _rng.randf_range(pitch_min, pitch_max)
	player.play()


func _trigger_rumble(event_key: StringName, magnitude: float, duration_ms: int, trackers: Array) -> void:
	if not XRServer.primary_interface or not is_inside_tree() or not get_viewport().use_xr:
		return

	var event := XRToolsRumbleEvent.new()
	event.magnitude = clampf(magnitude, 0.0, 1.0)
	event.duration_ms = maxi(duration_ms, 10)
	XRToolsRumbleManager.add(event_key, event, trackers)


func _setup_audio_nodes() -> void:
	for i: int in SFX_POOL_SIZE:
		var p := AudioStreamPlayer3D.new()
		p.name = "SfxPlayer_%d" % i
		p.max_distance = 35.0
		p.unit_size = 3.0
		p.volume_db = sfx_volume_db
		add_child(p)
		_sfx_pool.push_back(p)

	_base_ambient_player = AudioStreamPlayer.new()
	_base_ambient_player.name = "OceanAmbientPlayer"
	_base_ambient_player.stream = ocean_ambient
	_base_ambient_player.volume_db = ambient_volume_db
	add_child(_base_ambient_player)
	if ocean_ambient:
		_base_ambient_player.play()

	_zone_ambient_player = AudioStreamPlayer.new()
	_zone_ambient_player.name = "ZoneAmbientPlayer"
	_zone_ambient_player.volume_db = -50.0
	add_child(_zone_ambient_player)


func _connect_player_signals() -> void:
	var origin := get_parent() as XROrigin3D
	if not origin:
		set_physics_process(false)
		return

	_player_body = origin.get_node_or_null(^"PlayerBody") as XRToolsPlayerBody
	if _player_body:
		_last_body_pos = _player_body.global_position
		_was_on_ground = _player_body.on_ground
		_player_body.player_jumped.connect(_on_player_jumped)
	else:
		set_physics_process(false)

	var left_hand := origin.get_node_or_null(^"LeftHand") as XRController3D
	if left_hand:
		var left_pickup := XRToolsFunctionPickup.find_instance(left_hand)
		if left_pickup:
			left_pickup.has_picked_up.connect(_on_hand_picked_up.bind(left_pickup, &"left_hand"))
			left_pickup.has_dropped.connect(_on_hand_dropped.bind(left_pickup, &"left_hand"))

	var right_hand := origin.get_node_or_null(^"RightHand") as XRController3D
	if right_hand:
		var right_pickup := XRToolsFunctionPickup.find_instance(right_hand)
		if right_pickup:
			right_pickup.has_picked_up.connect(_on_hand_picked_up.bind(right_pickup, &"right_hand"))
			right_pickup.has_dropped.connect(_on_hand_dropped.bind(right_pickup, &"right_hand"))


func _on_player_jumped() -> void:
	if is_instance_valid(_player_body):
		_play_sfx(&"jump", _player_body.global_position, 0.95, 1.05, -4.0)
	_trigger_rumble(&"jump", 0.25, 65, [&"all"])


func _on_hand_picked_up(_what: Node3D, pickup: Node3D, tracker: StringName) -> void:
	_play_sfx(&"pickup", pickup.global_position, 0.95, 1.08, -2.0)
	_trigger_rumble(&"pickup_" + String(tracker), 0.32, 45, [tracker])


func _on_hand_dropped(pickup: Node3D, tracker: StringName) -> void:
	_play_sfx(&"drop", pickup.global_position, 0.92, 1.06, -4.0)
	_trigger_rumble(&"drop_" + String(tracker), 0.18, 30, [tracker])


func _rebuild_maps() -> void:
	_sfx_map = {
		&"pickup": pickup_sound,
		&"drop": drop_sound,
		&"step": step_sound,
		&"jump": jump_sound,
		&"land": land_sound,
		&"eat": eat_sound,
		&"poison": poison_sound,
		&"page_turn": page_turn_sound,
		&"hit_wood": hit_wood_sound,
		&"hit_stone": hit_stone_sound,
		&"drink": drink_sound,
	}
	_zone_map = {
		&"ocean": ocean_ambient,
		&"desert": desert_ambient,
		&"forest": forest_ambient,
		&"rain": rain_ambient,
	}


func _ensure_fallback_streams() -> void:
	if not ocean_ambient:
		ocean_ambient = _synth_loop_noise(3.0, 0.08, 0.55, 11)
	if not desert_ambient:
		desert_ambient = _synth_loop_noise(3.0, 0.22, 0.25, 22)
	if not pickup_sound:
		pickup_sound = _synth_tone_noise(0.08, 150.0, 95.0, 0.35, 0.30, 33)
	if not drop_sound:
		drop_sound = _synth_tone_noise(0.09, 105.0, 62.0, 0.40, 0.25, 44)
	if not step_sound:
		step_sound = _synth_tone_noise(0.11, 90.0, 50.0, 0.20, 0.42, 55)
	if not jump_sound:
		jump_sound = _synth_tone_noise(0.14, 120.0, 210.0, 0.18, 0.30, 66)
	if not land_sound:
		land_sound = _synth_tone_noise(0.16, 100.0, 42.0, 0.55, 0.38, 77)
	if not eat_sound:
		eat_sound = _synth_crunch(0.26, 88)
	if not poison_sound:
		poison_sound = _synth_poison(0.48, 99)
	if not page_turn_sound:
		page_turn_sound = _synth_page_turn(0.15, 110)
	if not hit_wood_sound:
		hit_wood_sound = _synth_tone_noise(0.14, 310.0, 180.0, 0.65, 0.18, 121)
	if not hit_stone_sound:
		hit_stone_sound = _synth_tone_noise(0.12, 1350.0, 820.0, 0.55, 0.25, 132)
	if not drink_sound:
		drink_sound = _synth_tone_noise(0.28, 210.0, 390.0, 0.42, 0.15, 143)


func _synth_tone_noise(dur: float, f0: float, f1: float, tone_mix: float, lp_alpha: float, seed_val: int) -> AudioStreamWAV:
	var count := int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var phase: float = 0.0
	var lp: float = 0.0

	for i: int in count:
		var t := float(i) / float(count)
		var env := minf(t / 0.08, 1.0) * pow(1.0 - t, 2.0)
		var freq := lerpf(f0, f1, t)
		phase += TAU * freq / float(SAMPLE_RATE)
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), lp_alpha)
		var sample := lerpf(lp, sin(phase), tone_mix) * env
		data.encode_s16(i * 2, clampi(int(sample * 22000.0), -32767, 32767))

	return _make_wav(data, false, count)


func _synth_crunch(dur: float, seed_val: int) -> AudioStreamWAV:
	var count := int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var prev: float = 0.0

	for i: int in count:
		var t := float(i) / float(count)
		var b1 := exp(-absf(t - 0.15) * 28.0)
		var b2 := exp(-absf(t - 0.60) * 24.0)
		var raw := rng.randf_range(-1.0, 1.0)
		var hp := raw - prev * 0.55
		prev = raw
		var sample := hp * (b1 + b2 * 0.85) * 0.7
		data.encode_s16(i * 2, clampi(int(sample * 21000.0), -32767, 32767))

	return _make_wav(data, false, count)


func _synth_poison(dur: float, seed_val: int) -> AudioStreamWAV:
	var count := int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var phase: float = 0.0
	var lp: float = 0.0

	for i: int in count:
		var t := float(i) / float(count)
		var throb := 0.55 + 0.45 * sin(TAU * t * 3.0)
		var env := minf(t / 0.08, 1.0) * (1.0 - t) * throb
		phase += TAU * lerpf(72.0, 44.0, t) / float(SAMPLE_RATE)
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), 0.06)
		var sample := (sin(phase) * 0.65 + lp * 0.35) * env
		data.encode_s16(i * 2, clampi(int(sample * 24000.0), -32767, 32767))

	return _make_wav(data, false, count)


func _synth_page_turn(dur: float, seed_val: int) -> AudioStreamWAV:
	var count := int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var prev: float = 0.0

	for i: int in count:
		var t := float(i) / float(count)
		var env := sin(PI * t) * (0.6 + 0.4 * sin(TAU * t * 2.0))
		var raw := rng.randf_range(-1.0, 1.0)
		var hp := raw - prev * 0.72
		prev = raw
		data.encode_s16(i * 2, clampi(int(hp * env * 16000.0), -32767, 32767))

	return _make_wav(data, false, count)


func _synth_loop_noise(dur: float, lp_alpha: float, wave_swell: float, seed_val: int) -> AudioStreamWAV:
	var count := int(SAMPLE_RATE * dur)
	var raw_buf := PackedFloat32Array()
	raw_buf.resize(count)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var lp: float = 0.0

	for i: int in count:
		var t := float(i) / float(count)
		var swell := 1.0 - wave_swell * 0.5 + wave_swell * 0.5 * sin(TAU * t)
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), lp_alpha)
		raw_buf[i] = lp * swell

	# Бесшовная склейка конца и начала петли (10% кроссфейд)
	var xfade := maxi(1, int(float(count) * 0.1))
	var data := PackedByteArray()
	data.resize(count * 2)

	for i: int in count:
		var v := raw_buf[i]
		if i < xfade:
			var k := float(i) / float(xfade)
			v = lerpf(raw_buf[count - xfade + i], v, k)
		data.encode_s16(i * 2, clampi(int(v * 20000.0), -32767, 32767))

	return _make_wav(data, true, count)


func _make_wav(data: PackedByteArray, looped: bool, sample_count: int) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	if looped:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = sample_count
	return wav
