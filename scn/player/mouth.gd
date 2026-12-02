extends Area3D

const SOUND_MANAGER := preload("res://scn/audio/sound_manager.gd")

@onready var crumbs: CPUParticles3D = $Crumbs


func _ready() -> void:
	body_entered.connect(_on_body_entered)
	crumbs.emitting = true


func _on_body_entered(body: Node3D) -> void:
	if not body.is_in_group(&"Edible"):
		return

	var food_data := body.get_node_or_null(^"FoodData")
	if not food_data:
		return

	crumbs.color = food_data.crumb_color
	crumbs.emitting = true

	SOUND_MANAGER.play_action(&"eat", global_position)
	SOUND_MANAGER.rumble(&"eat", 0.35, 90)

	print("Съедено! Голод: +", food_data.food_value, " Вода: +", food_data.water_value)
	if food_data.poison_value > 0.0:
		print("ОТРАВЛЕНИЕ! Урон: ", food_data.poison_value)
		SOUND_MANAGER.play_action(&"poison", global_position)
		SOUND_MANAGER.rumble(&"poison", 0.75, 280)

		var screen := get_parent().get_node_or_null(^"ScreenEffect/ScreenEffectMesh") as ScreenEffectMesh
		if screen:
			screen.trigger_channel(
				ScreenEffectMesh.Channel.STATUS,
				Color(0.2, 0.85, 0.2),
				3.0,
				0.68,
				0.35,
				1.0,
				2.8
			)

	body.queue_free()
