extends Node
## Started instead of your scene in a "one shared game" playtest: adds the sharing helper next to
## your autoloads, then opens the real scene. Your project isn't changed.

const Agent := preload("res://addons/godot_coop/runtime/screen_agent.gd")
const CoopPlaytest := preload("res://addons/godot_coop/runtime/coop_playtest.gd")


func _ready() -> void:
	_open.call_deferred()


func _open() -> void:
	get_tree().root.add_child(Agent.new())
	var scene := CoopPlaytest._arg("coop-scene")
	if get_tree().change_scene_to_file(scene) != OK:
		push_error("Co-op playtest: couldn't open %s" % scene)
