extends Area3D

const SOUND_MANAGER := preload("res://scn/audio/sound_manager.gd")


func _ready() -> void:
	body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node3D) -> void:
	if body.name == &"PlayerBody":
		var origin := body.get_parent()
		_trigger_poison(origin.get_node_or_null(^"Head/ScreenEffect/ScreenEffectMesh"))
	elif body.has_method(&"get_tracker_name"):
		var origin := body.get_parent()
		_trigger_poison(origin.get_node_or_null(^"Head/ScreenEffect/ScreenEffectMesh"))


func _trigger_poison(screen: Node) -> void:
	SOUND_MANAGER.play_action(&"poison", global_position)
	SOUND_MANAGER.rumble(&"poison_frog", 0.8, 300)

	if screen and screen.has_method(&"trigger_effect"):
		screen.trigger_effect(Color(0.5, 0.0, 0.5), 4.0)
