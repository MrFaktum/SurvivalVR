@tool
class_name SurvivorBoard
extends XRToolsPickable

## Физическая дощечка выжившего с автоматической разбивкой на страницы и листанием через Trigger.

signal goal_completed(goal_id: StringName)
signal page_changed(page_index: int, page_count: int)

const LABEL_WIDTH_PX: float = 290.0
const LABEL_PIXEL_SIZE: float = 0.00095
const LABEL_FONT_SIZE: int = 20
const LABEL_LINE_SPACING_PX: float = 3.0
## Полезная высота области текста (0.32 м ≈ 336 px, чтобы текст не залезал на нижний колонтитул)
const PAGE_MAX_HEIGHT_PX: float = 330.0
const GOAL_GAP_PX: float = 10.0

@export_group("Текст дощечки")
@export var board_title: String = "ЗАПИСКИ ВЫЖИВШЕГО":
	set(value):
		board_title = value
		_repaginate_and_refresh()

@export_multiline var board_intro: String = "Выбросило на берег после крушения.\nЧтобы выжить и выбраться:":
	set(value):
		board_intro = value
		_repaginate_and_refresh()

var _goals: Array[Dictionary] = [
	{
		"id": &"find_food",
		"text": "Найти еду и воду (кокосы, грибы). Осторожно: яркие грибы и лягушки ядовиты!",
		"done": false,
	},
	{
		"id": &"loot_crates",
		"text": "Обыскать ящики на пляже (фляга и ткань)",
		"done": false,
	},
	{
		"id": &"build_campfire",
		"text": "Сложить костёр из палок и камней и разжечь искрами двух камней",
		"done": false,
	},
	{
		"id": &"craft_torch",
		"text": "Смастерить факел (соединить палку и тряпку)",
		"done": false,
	},
	{
		"id": &"signal_rescue",
		"text": "Зажечь сигнальный костёр на вершине острова и дождаться спасения",
		"done": false,
	},
]

var _pages: Array[String] = []
var _current_page: int = 0

var _note_label: Label3D
var _page_label: Label3D

var _vr_left_ctrl: XRController3D
var _vr_right_ctrl: XRController3D


func _init() -> void:
	collision_layer = 5
	collision_mask = 1
	mass = 0.8
	continuous_cd = true
	freeze = true
	release_mode = ReleaseMode.UNFROZEN
	second_hand_grab = SecondHandGrab.SWAP


func _ready() -> void:
	# Гарантируем физику и слои до кэширования в XRToolsPickable._ready()
	collision_layer = 5
	collision_mask = 1
	continuous_cd = true
	original_collision_layer = collision_layer
	original_collision_mask = collision_mask

	_build_board_visuals()
	super._ready()

	if not Engine.is_editor_hint():
		add_to_group(&"survival_board")
		grabbed.connect(_on_board_grabbed)
		released.connect(_on_board_released)

	_repaginate_and_refresh()


func _exit_tree() -> void:
	_disconnect_vr_controllers()
	super._exit_tree()


## Листает на следующую страницу
func next_page() -> void:
	if _pages.size() <= 1:
		return
	var next_idx := mini(_current_page + 1, _pages.size() - 1)
	if next_idx == _current_page:
		return
	_current_page = next_idx
	_apply_current_page()
	page_changed.emit(_current_page, _pages.size())


## Листает на предыдущую страницу
func prev_page() -> void:
	if _pages.size() <= 1:
		return
	var prev_idx := maxi(_current_page - 1, 0)
	if prev_idx == _current_page:
		return
	_current_page = prev_idx
	_apply_current_page()
	page_changed.emit(_current_page, _pages.size())


## Отмечает цель выполненной по ID (find_food, loot_crates, build_campfire, craft_torch, signal_rescue)
func complete_goal(goal_id: StringName) -> void:
	for goal: Dictionary in _goals:
		if goal["id"] == goal_id:
			if goal["done"]:
				return
			goal["done"] = true
			_repaginate_and_refresh()
			goal_completed.emit(goal_id)
			return


## Проверяет, выполнена ли указанная цель
func is_goal_completed(goal_id: StringName) -> bool:
	for goal: Dictionary in _goals:
		if goal["id"] == goal_id:
			return bool(goal["done"])
	return false


## Сбрасывает все отметки целей
func reset_goals() -> void:
	for goal: Dictionary in _goals:
		goal["done"] = false
	_repaginate_and_refresh()


func _build_board_visuals() -> void:
	var col := get_node_or_null(^"BoardCollider") as CollisionShape3D
	if not col:
		col = CollisionShape3D.new()
		col.name = "BoardCollider"
		var box_shape := BoxShape3D.new()
		# Толщина 8 см + continuous_cd предотвращают проваливание сквозь тонкий меш острова
		box_shape.size = Vector3(0.36, 0.46, 0.08)
		col.shape = box_shape
		add_child(col)

	var root := get_node_or_null(^"BoardVisuals") as Node3D
	if not root:
		root = Node3D.new()
		root.name = "BoardVisuals"
		add_child(root)

		var wood_mat := StandardMaterial3D.new()
		wood_mat.albedo_color = Color(0.32, 0.22, 0.14)
		wood_mat.roughness = 0.92

		var plank := MeshInstance3D.new()
		plank.name = "PlankMesh"
		var plank_mesh := BoxMesh.new()
		plank_mesh.size = Vector3(0.36, 0.46, 0.024)
		plank_mesh.material = wood_mat
		plank.mesh = plank_mesh
		root.add_child(plank)

		var paper_mat := StandardMaterial3D.new()
		paper_mat.albedo_color = Color(0.78, 0.71, 0.57)
		paper_mat.roughness = 0.96

		var paper := MeshInstance3D.new()
		paper.name = "PaperMesh"
		paper.position = Vector3(0.0, -0.005, 0.013)
		var paper_mesh := BoxMesh.new()
		paper_mesh.size = Vector3(0.31, 0.40, 0.004)
		paper_mesh.material = paper_mat
		paper.mesh = paper_mesh
		root.add_child(paper)

		var clip_mat := StandardMaterial3D.new()
		clip_mat.albedo_color = Color(0.20, 0.14, 0.09)
		clip_mat.roughness = 0.85

		var clip := MeshInstance3D.new()
		clip.name = "ClipMesh"
		clip.position = Vector3(0.0, 0.202, 0.014)
		var clip_mesh := BoxMesh.new()
		clip_mesh.size = Vector3(0.11, 0.026, 0.010)
		clip_mesh.material = clip_mat
		clip.mesh = clip_mesh
		root.add_child(clip)

		_note_label = Label3D.new()
		_note_label.name = "GoalsLabel"
		_note_label.position = Vector3(-0.140, 0.175, 0.0165)
		_note_label.pixel_size = LABEL_PIXEL_SIZE
		_note_label.font_size = LABEL_FONT_SIZE
		_note_label.line_spacing = LABEL_LINE_SPACING_PX
		_note_label.outline_size = 0
		_note_label.modulate = Color(0.11, 0.08, 0.06)
		_note_label.shaded = true
		_note_label.double_sided = false
		_note_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_note_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_note_label.width = LABEL_WIDTH_PX
		root.add_child(_note_label)

		_page_label = Label3D.new()
		_page_label.name = "PageLabel"
		_page_label.position = Vector3(0.0, -0.178, 0.0165)
		_page_label.pixel_size = 0.00085
		_page_label.font_size = 16
		_page_label.outline_size = 0
		_page_label.modulate = Color(0.24, 0.18, 0.13)
		_page_label.shaded = true
		_page_label.double_sided = false
		_page_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_page_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		root.add_child(_page_label)
	else:
		_note_label = root.get_node_or_null(^"GoalsLabel") as Label3D
		_page_label = root.get_node_or_null(^"PageLabel") as Label3D


func _repaginate_and_refresh() -> void:
	if not is_instance_valid(_note_label):
		return

	_pages.clear()
	var font := _note_label.font if _note_label.font else ThemeDB.fallback_font
	var first_header := "%s\n%s" % [board_title, board_intro]
	var next_header := "%s (продолжение)" % board_title

	var current_blocks: PackedStringArray = [first_header]
	var used_px: float = _measure_block_height_px(first_header, font) + GOAL_GAP_PX

	for goal: Dictionary in _goals:
		var mark := "[X]" if bool(goal["done"]) else "[ ]"
		var goal_block := "%s %s" % [mark, String(goal["text"])]
		var block_h := _measure_block_height_px(goal_block, font)

		# Если текущий пункт цели целиком не помещается в рамку страницы — переносим весь пункт на новую
		if current_blocks.size() > 1 and (used_px + block_h > PAGE_MAX_HEIGHT_PX):
			_pages.append("\n\n".join(current_blocks))
			current_blocks = [next_header, goal_block]
			used_px = _measure_block_height_px(next_header, font) + GOAL_GAP_PX + block_h + GOAL_GAP_PX
		else:
			current_blocks.append(goal_block)
			used_px += block_h + GOAL_GAP_PX

	if not current_blocks.is_empty():
		_pages.append("\n\n".join(current_blocks))

	_current_page = clampi(_current_page, 0, maxi(_pages.size() - 1, 0))
	_apply_current_page()


func _apply_current_page() -> void:
	if not is_instance_valid(_note_label) or _pages.is_empty():
		return

	_note_label.text = _pages[_current_page]
	if is_instance_valid(_page_label):
		if _pages.size() > 1:
			_page_label.text = "< Л.Trigger   Стр. %d / %d   П.Trigger >" % [_current_page + 1, _pages.size()]
		else:
			_page_label.text = "Стр. 1 / 1"


func _measure_block_height_px(text: String, font: Font) -> float:
	if not font:
		return float(LABEL_FONT_SIZE + 6)
	var para := TextParagraph.new()
	para.width = LABEL_WIDTH_PX
	para.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND
	para.add_string(text, font, LABEL_FONT_SIZE)
	var lines := maxi(para.get_line_count(), 1)
	return para.get_size().y + float(lines - 1) * LABEL_LINE_SPACING_PX


func _on_board_grabbed(_pickable: Variant, by: Node3D) -> void:
	if not (by is XRToolsFunctionPickup):
		return

	_disconnect_vr_controllers()
	var origin := XRHelpers.get_xr_origin(by)
	if not origin:
		return

	_vr_left_ctrl = XRHelpers.get_left_controller(origin)
	_vr_right_ctrl = XRHelpers.get_right_controller(origin)

	if is_instance_valid(_vr_left_ctrl) and not _vr_left_ctrl.button_pressed.is_connected(_on_left_ctrl_button):
		_vr_left_ctrl.button_pressed.connect(_on_left_ctrl_button)
	if is_instance_valid(_vr_right_ctrl) and not _vr_right_ctrl.button_pressed.is_connected(_on_right_ctrl_button):
		_vr_right_ctrl.button_pressed.connect(_on_right_ctrl_button)


func _on_board_released(_pickable: Variant, _by: Node3D) -> void:
	if not is_picked_up():
		_disconnect_vr_controllers()


func _disconnect_vr_controllers() -> void:
	if is_instance_valid(_vr_left_ctrl) and _vr_left_ctrl.button_pressed.is_connected(_on_left_ctrl_button):
		_vr_left_ctrl.button_pressed.disconnect(_on_left_ctrl_button)
	if is_instance_valid(_vr_right_ctrl) and _vr_right_ctrl.button_pressed.is_connected(_on_right_ctrl_button):
		_vr_right_ctrl.button_pressed.disconnect(_on_right_ctrl_button)
	_vr_left_ctrl = null
	_vr_right_ctrl = null


func _on_left_ctrl_button(button_name: String) -> void:
	if button_name == "trigger_click":
		prev_page()
		_rumble_page_turn(&"left_hand")


func _on_right_ctrl_button(button_name: String) -> void:
	if button_name == "trigger_click":
		next_page()
		_rumble_page_turn(&"right_hand")


func _rumble_page_turn(tracker_name: StringName) -> void:
	if XRServer.primary_interface:
		var rumble := XRToolsRumbleEvent.new()
		rumble.magnitude = 0.20
		rumble.duration_ms = 30
		XRToolsRumbleManager.add(&"board_page", rumble, [tracker_name])
