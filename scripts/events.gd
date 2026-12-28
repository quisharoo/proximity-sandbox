extends Node
## The hook future encounters plug into.
##
## Host: Events.trigger("name", position, {data}) or Events.schedule(5.0, ...).
## Everyone: connect to `fired` and show it.
## Host only: connect to `noise` to let things react to voices, impacts, etc.

signal fired(event: String, position: Vector3, data: Dictionary)
signal noise(position: Vector3, loudness: float, source_peer: int)


func trigger(event: String, position: Vector3, data := {}) -> void:
	if not Net.is_host() or not Net.in_game():
		return
	for id in Net.others():
		Net.out(id, true, func(): _fire.rpc_id(id, event, position, data))
	_fire(event, position, data)


func schedule(delay: float, event: String, position: Vector3, data := {}) -> void:
	var run: int = Game.run_id
	get_tree().create_timer(delay).timeout.connect(func():
		if Game.run_id == run:       # skip if that game has ended
			trigger(event, position, data))


@rpc("authority", "call_remote", "reliable")
func _fire(event: String, position: Vector3, data: Dictionary) -> void:
	if Net.in_game():
		fired.emit(event, position, data)
