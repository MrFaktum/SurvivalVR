extends Area3D

const SOUND_MANAGER := preload("res://scn/audio/sound_manager.gd")


func _ready() -> void:
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)


func _on_body_entered(body: Node3D) -> void:
	if body.name == &"PlayerBody":
		var screen := body.get_parent().get_node_or_null(^"Head/ScreenEffect/ScreenEffectMesh")
		if screen:
			screen.set_constant(Color(1.0, 0.4, 0.0))
		SOUND_MANAGER.enter_zone(&"desert")


func _on_body_exited(body: Node3D) -> void:
	if body.name == &"PlayerBody":
		var screen := body.get_parent().get_node_or_null(^"Head/ScreenEffect/ScreenEffectMesh")
		if screen:
			screen.clear()
		SOUND_MANAGER.exit_zone(&"desert")
