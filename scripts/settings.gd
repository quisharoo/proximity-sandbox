extends Node
## Input bindings and saved player preferences.

const PATH := "user://settings.cfg"

var player_name := OS.get_environment("USER").get_slice(".", 0).capitalize()
var last_address := ""
var open_mic := false            # false = push-to-talk
var mic_threshold := 0.015       # open mic gate, RMS 0..1
var mic_gain := 1.0
var mic_device := "Default"
var mouse_sensitivity := 0.0022
var persist := true              # off for command-line test instances

const SAVED := ["player_name", "last_address", "open_mic", "mic_threshold",
		"mic_gain", "mic_device", "mouse_sensitivity"]

const KEYS := {
	"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D,
	"jump": KEY_SPACE, "sprint": KEY_SHIFT, "crouch": KEY_C,
	"interact": KEY_E, "talk": KEY_V, "pause": KEY_ESCAPE, "debug": KEY_0,
}


func _enter_tree() -> void:
	for action in KEYS:
		InputMap.add_action(action)
		var ev := InputEventKey.new()
		ev.physical_keycode = KEYS[action]
		InputMap.action_add_event(action, ev)
	InputMap.add_action("throw")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	InputMap.action_add_event("throw", click)

	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		for key in SAVED:
			set(key, cfg.get_value("prefs", key, get(key)))


func save() -> void:
	if not persist:
		return
	var cfg := ConfigFile.new()
	for key in SAVED:
		cfg.set_value("prefs", key, get(key))
	cfg.save(PATH)
