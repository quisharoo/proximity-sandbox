extends CanvasLayer
## Press 0 in a game to show. Number keys work while it is open.

const LAG := [["off", 0.0, 0.0, 0.0], ["40 ms", 0.04, 0.01, 0.0],
		["80 ms, 2% loss", 0.08, 0.02, 0.02], ["150 ms, 5% loss", 0.15, 0.04, 0.05]]

var _label := Label.new()
var _lag := 0
var _noise := "none"


func _ready() -> void:
	layer = 5
	visible = false
	_label.position = Vector2(12, 12)
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_constant_override("outline_size", 5)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	add_child(_label)
	Events.noise.connect(func(_pos, loudness, peer):
		_noise = "%.2f from %s" % [loudness, Net.name_of(peer) if peer else "a prop"])


func _unhandled_key_input(event: InputEvent) -> void:
	if not Net.in_game() or not event.is_pressed() or event.is_echo():
		return
	if event.is_action("debug"):
		visible = not visible
		return
	if not visible:
		return
	match (event as InputEventKey).physical_keycode:
		KEY_1:
			_lag = (_lag + 1) % LAG.size()
			Net.sim_latency = LAG[_lag][1]
			Net.sim_jitter = LAG[_lag][2]
			Net.sim_loss = LAG[_lag][3]
		KEY_2:
			Voice.set_test_tone(not Voice.test_tone)
		KEY_3:
			Game.spawn_prop("ball", _aim() + Vector3.UP * 0.5)
		KEY_4:
			Game.spawn_prop("crate", _aim() + Vector3.UP * 0.5)
		KEY_5:
			Events.trigger("test event", _aim() + Vector3.UP * 1.5)
		KEY_6:
			Game.teleport(1, _aim())
		KEY_7:
			for id in Net.others():
				Game.teleport(id, Game.world.spawn_point(Net.roster[id].slot))


func _aim() -> Vector3:
	var p := Game.local_player()
	var from := p.camera.global_position
	var to := from + p.look_dir() * 40.0
	var hit := p.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))
	return hit.position + hit.normal * 0.4 if hit else to


func _process(_dt: float) -> void:
	if not visible:
		return
	if not Net.in_game():
		visible = false
		return
	var lines := ["%d fps   ping %d ms" % [Engine.get_frames_per_second(), Net.ping_ms]]
	for id in Net.others():
		if Game.players.has(id):
			lines.append("%s   %.1f m   voice packets %d" % [Net.name_of(id),
					Game.players[id].net_pos.distance_to(Game.local_player().net_pos), Voice.packets_from.get(id, 0)])
	lines.append("")
	lines.append("1  simulated lag on what I send: %s" % LAG[_lag][0])
	lines.append("2  send a test tone instead of my mic: %s" % ("on" if Voice.test_tone else "off"))
	if Net.is_host():
		lines.append_array(["3  spawn ball", "4  spawn crate", "5  fire test event",
				"6  teleport me to crosshair", "7  send others to spawn",
				"last noise: %s   refused moves: %d" % [_noise, Game.corrections]])
	_label.text = "\n".join(lines)
