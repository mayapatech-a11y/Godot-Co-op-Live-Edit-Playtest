extends Node2D

@export var speed := 260.0
@export var jump_height := 120.0

var velocity_y := 0.0


func _process(delta: float) -> void:
	var direction := Input.get_axis("ui_left", "ui_right")
	position.x += direction * speed * delta
	if Input.is_action_just_pressed("ui_accept") and position.y >= 560.0:
		velocity_y = -sqrt(2.0 * 900.0 * jump_height)
	velocity_y += 900.0 * delta
	position.y = minf(position.y + velocity_y * delta, 560.0)
	if position.y >= 560.0:
		velocity_y = 0.0
