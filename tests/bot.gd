extends Node
## Scripted player for tests/smoke.sh. Drives the real game code, no mocks.

var role := ""                       # host, talker, thrower, cheat, late, spare
var t := 0.0                         # seconds since the game started
var life := 0.0
var done := {}
var note := {}
var games := 0
var soak := 0.0


func configure(opts: Dictionary) -> Node:
	role = opts.test
	soak = opts.get("soak", "0").to_float()
	Net.sim_latency = opts.get("lag", "0").to_float()
	Net.sim_jitter = Net.sim_latency * 0.25
	Net.sim_loss = opts.get("loss", "0").to_float()
	Net.ended.connect(_ended)
	Net.state_changed.connect(func():
		if Net.in_game():
			games += 1
			t = 0.0)
	Events.fired.connect(func(event, _pos, _data): note[event] = note.get(event, 0) + 1)
	Events.noise.connect(func(_pos, loud, peer):
		if peer != 0 and loud > 0.05: note.heard_by_game = true)
	return self


func check(what: String, ok: bool, detail: Variant = "") -> void:
	print("CHECK %s %s: %s %s" % ["ok  " if ok else "FAIL", role, what, detail])


func once(at: float, key: String) -> bool:
	if t < at or done.has(key):
		return false
	done[key] = true
	return true


func slot(n: int) -> Player:
	return Game.players.get(Net.id_for_slot(n))


func _ended(reason: String) -> void:
	match role:
		"late":
			check("told why it can't join mid-game", reason.contains("already started"), reason)
		"fifth":
			check("told the lobby is full", reason.contains("full"), reason)
		_:
			if role != "host":
				check("told the host left", reason.contains("host left"), reason)
	get_tree().quit()


func _physics_process(dt: float) -> void:
	life += dt
	if life > 90.0 + soak:
		check("finished in time", false)
		get_tree().quit(1)
	if role == "host" and Net.state == Net.State.LOBBY:
		_host_lobby(dt)
	if not Net.in_game() or Game.local_player() == null:
		return
	t += dt
	Game.local_player().set_physics_process(false)   # the bot steps it instead of the keyboard
	if soak > 0.0:
		_soak(dt)
	elif games == 1:
		_first_game(dt)
	elif role == "host" and once(4.0, "again"):
		check("second game has 4 players", Game.players.size() == 4, Game.players.size())
		check("second game has fresh props", Game.props.size() == 6, Game.props.size())
		Net.leave()
		get_tree().quit()


var _wait := 0.0
func _host_lobby(dt: float) -> void:
	_wait = _wait + dt if Net.roster.size() == 4 else 0.0
	if _wait > 3.0 and games < 2:
		if games == 1:
			check("voice works in the lobby", Voice.packets_from.get(Net.id_for_slot(1), 0) > note.get("lobby_from", 0))
		_wait = -INF if games == 1 else 0.0
		Net.start_game()


func _first_game(dt: float) -> void:
	var me := Game.local_player()
	var stick := Vector2.ZERO
	if role == "talker":
		if once(0.5, "tone"):
			Voice.set_test_tone(true)
		me.look.x = PI                # face +z, away from everyone
		if t > 3.0 and me.global_position.z < 38.0:
			stick.y = -1.0
	if role == "thrower" and t > 0.5 and me.global_position.z > -2.0 and not done.has("grab"):
		me.look.x = 0.0
		stick.y = -1.0
	me.step(dt, stick, true, false, false)

	match role:
		"host": _host()
		"thrower": _thrower(me)
		"cheat": _cheat(me)
	if role != "host" and role != "thrower":
		if once(11.0, "flare"):
			check("saw the button's event once", note.get("flare", 0) == 1, note.get("flare", 0))
		if once(12.5, "door"):
			check("door is open", Game.usables["Door"].on and absf(Game.usables["Door"].rotation.y) > 1.5)
		if once(10.0, "ball"):
			print("BALL %s %s" % [role, Game.props[1].global_position])
	if role == "talker" and once(26.0, "dropped"):
		check("crate freed after its carrier vanished", Game.props[3].holder == 0)
		check("vanished player is gone", Game.players.size() == 3, Game.players.size())


func _host() -> void:
	var talker := Net.id_for_slot(1)
	if once(2.9, "near"):
		note.near = Voice.packets_from.get(talker, 0)
		check("hears talker nearby", note.near > 60, note.near)
		check("voice reaches game logic as noise", note.has("heard_by_game"))
	if once(9.0, "far"):
		note.far = Voice.packets_from.get(talker, 0)
		check("talker walked out of range", slot(1).net_pos.z > 30.0, slot(1).net_pos)
	if once(10.0, "silent"):
		var extra: int = Voice.packets_from.get(talker, 0) - note.far
		check("does not hear talker beyond 25 m", extra == 0, extra)
		print("BALL host %s" % Game.props[1].global_position)
		check("ball was thrown", Game.props[1].global_position.distance_to(Vector3(0, 0.2, -4)) > 4.0)
		check("refused the teleport cheat", Game.corrections >= 1, Game.corrections)
		check("cheat is near spawn", slot(3).net_pos.distance_to(Vector3(5, 0, -2)) < 3.0, slot(3).net_pos)
	if once(6.5, "to_button"):
		check("ignored button press from too far away", not Game.usables["Button"].on)
		Game.teleport(slot(3).id, Vector3(5, 0.05, -2))
	if once(10.2, "to_door"):
		Game.teleport(slot(3).id, Vector3(12, 0.05, -6.6))
	if once(12.0, "to_crate"):
		Game.teleport(slot(2).id, Vector3(-3, 0.05, -3.4))
	if once(14.6, "carry"):
		check("thrower carries a crate", slot(2).held != null)
	if once(28.0, "lobby"):
		note.lobby_from = Voice.packets_from.get(talker, 0)
		check("dropped crate landed", Game.props[3].holder == 0 and Game.props[3].global_position.y < 1.5,
				Game.props[3].global_position)
		Net.return_to_lobby()


func _thrower(me: Player) -> void:
	if once(3.0, "grab"):
		Game.ask_pick_up(1)
	if once(4.5, "throw"):
		check("holding the ball", me.held != null and me.held.id == 1)
		Game.ask_release(Vector3(0, 0.3, -1).normalized(), true)
	if once(10.0, "ball"):
		check("hands are empty after the throw", me.held == null)
		print("BALL thrower %s" % Game.props[1].global_position)
	if once(13.5, "crate"):
		Game.ask_pick_up(3)
	if once(15.0, "crash"):
		OS.kill(OS.get_process_id())  # no goodbye, like a crash


func _cheat(me: Player) -> void:
	if once(1.5, "warp"):
		me.global_position += Vector3(30, 0, 0)
	if once(4.0, "warped"):
		check("was put back after cheating", me.global_position.x < 10.0, me.global_position)
	if once(4.5, "far_press"):
		me.global_position = me.net_pos
		Game.ask_use("Button")
	if once(8.0, "press"):
		Game.ask_use("Button")
	if once(11.5, "open"):
		Game.ask_use("Door")


## Everyone wanders, talks, and throws things until time runs out.
var _turn := 0.0
var _act := 0.0
var _worst := 0.0
func _soak(dt: float) -> void:
	var me := Game.local_player()
	_worst = maxf(_worst, dt)
	if once(0.5, "tone"):
		Voice.set_test_tone(true)
	_turn -= dt
	if _turn < 0.0:
		_turn = randf_range(0.5, 2.5)
		me.look.x = randf_range(-PI, PI) if randf() < 0.6 else Vector2(me.position.z, me.position.x).angle()
	me.step(dt, Vector2(0, -1), true, false, randf() < 0.01)
	_act -= dt
	if _act < 0.0:
		_act = randf_range(0.4, 1.2)
		if me.held:
			Game.ask_release(me.look_dir() + Vector3.UP * 0.3, true)
		else:
			for id in Game.props:
				if Game.props[id].global_position.distance_to(me.eye()) < 3.0:
					Game.ask_pick_up(id)
					note.grabs = note.get("grabs", 0) + 1
					break
	if once(soak, "end"):
		check("everyone still here", Game.players.size() == 4, Game.players.size())
		print("SOAK %s grabs=%d refused=%d voice=%s mem=%.0fMB fps=%d" % [role, note.get("grabs", 0),
				Game.corrections, Voice.packets_from.values(), OS.get_static_memory_usage() / 1e6,
				Engine.get_frames_per_second()])
		if role == "host":
			for id in Game.players:
				print("POS host slot%d %s" % [Game.players[id].slot, Game.players[id].net_pos])
			get_tree().create_timer(2.0).timeout.connect(func(): Net.leave(); get_tree().quit())
