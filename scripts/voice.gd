extends Node
## Proximity voice. Mic -> 16 kHz mono ADPCM -> host -> players in range -> 3D
## speaker on the talker's head. In the lobby everyone hears everyone.

const RATE := 16000
const FRAME := 320                   # 20 ms
const PACKET := 3 + FRAME / 2
const RANGE := 25.0                  # metres; nothing is heard beyond this
const START_BUFFER := 0.06           # audio held back before playing, hides jitter
const MAX_BUFFER := 0.2              # drop old audio past this, so delay can't build up
const HANG := 0.3                    # keep sending briefly after speech stops

## Optional rule for design later (walls, radios, ghosts). Host only.
## func(speaker_id, listener_id) -> bool
var hear_rule := Callable()

var mic_level := 0.0                 # after gain, before the gate
var transmitting := false
var test_tone := false               # sends a tone instead of the mic
var packets_from := {}               # peer id -> count, for debugging

var _encoder := Adpcm.new()
var _pending := PackedFloat32Array()
var _sum := 0.0
var _count := 0
var _phase := 0.0
var _seq := 0
var _hang_until := 0.0
var _tone_phase := 0.0
var _tone_owed := 0.0
var _mic_on := false
var _sinks := {}                     # peer id -> Sink
var _budget := {}                    # host: peer id -> packets allowed right now
var _prefs := {}                     # peer id -> {muted, volume}


class Sink:
	var player: Node                 # AudioStreamPlayer or AudioStreamPlayer3D
	var playback: AudioStreamGeneratorPlayback
	var capacity := 0
	var queue := PackedVector2Array()
	var buffering := true
	var last_seq := -1
	var last_time := 0.0
	var level := 0.0


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	Net.roster_changed.connect(_sync_sinks)
	Net.state_changed.connect(func():
		_sync_mic()
		if Net.state == Net.State.LOBBY:
			_drop_sinks()
			_sync_sinks())


# --- per-player controls (local only) ----------------------------------------

func is_muted(id: int) -> bool:
	return _prefs.get(id, {}).get("muted", false)


func volume_of(id: int) -> float:
	return _prefs.get(id, {}).get("volume", 1.0)


func set_player(id: int, muted: bool, volume: float) -> void:
	_prefs[id] = {"muted": muted, "volume": volume}
	if _sinks.has(id):
		_apply_volume(id)


func level_of(id: int) -> float:
	if id == Net.my_id():
		return mic_level if transmitting else 0.0
	return _sinks[id].level if _sinks.has(id) else 0.0


func _apply_volume(id: int) -> void:
	_sinks[id].player.volume_db = -80.0 if is_muted(id) else linear_to_db(maxf(volume_of(id), 0.0001))


# --- speakers ----------------------------------------------------------------

## Called by a remote player's body so its voice comes from its head.
func attach(id: int, head: Node3D) -> void:
	var p := AudioStreamPlayer3D.new()
	p.max_distance = RANGE
	p.unit_size = 4.0
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	_add_sink(id, p, head)


func _add_sink(id: int, p: Node, parent: Node) -> void:
	if _sinks.has(id) and is_instance_valid(_sinks[id].player):
		_sinks[id].player.queue_free()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate_mode = AudioStreamGenerator.MIX_RATE_CUSTOM
	gen.mix_rate = RATE
	gen.buffer_length = 0.1
	p.stream = gen
	parent.add_child(p)
	p.play()
	var s := Sink.new()
	s.player = p
	s.playback = p.get_stream_playback()
	s.capacity = s.playback.get_frames_available()
	_sinks[id] = s
	_apply_volume(id)


func _drop_sinks() -> void:
	for id in _sinks:
		if is_instance_valid(_sinks[id].player):
			_sinks[id].player.queue_free()
	_sinks.clear()


func _sync_sinks() -> void:
	for id in _sinks.keys():
		if not Net.roster.has(id):
			if is_instance_valid(_sinks[id].player):
				_sinks[id].player.queue_free()
			_sinks.erase(id)
			_prefs.erase(id)
			_budget.erase(id)
	if Net.state == Net.State.LOBBY:
		for id in Net.others():
			if not _sinks.has(id):
				_add_sink(id, AudioStreamPlayer.new(), self)


# --- capture -----------------------------------------------------------------

func _sync_mic() -> void:
	var want: bool = Net.state != Net.State.OFFLINE and not test_tone
	if want == _mic_on:
		return
	_mic_on = want
	if want and Settings.mic_device in AudioServer.get_input_device_list():
		AudioServer.input_device = Settings.mic_device
	AudioServer.set_input_device_active(want)
	mic_level = 0.0
	_pending.clear()


func set_device(device: String) -> void:
	Settings.mic_device = device
	Settings.save()
	if _mic_on:
		_mic_on = false
		AudioServer.set_input_device_active(false)
	_sync_mic()


func set_test_tone(on: bool) -> void:
	test_tone = on
	_sync_mic()


func _process(dt: float) -> void:
	if Net.state < Net.State.LOBBY:
		return
	for id in _budget:
		_budget[id] = minf(_budget[id] + dt * 60.0, 60.0)
	if test_tone:
		_make_tone(dt)
	elif _mic_on:
		_read_mic()
	while _pending.size() >= FRAME:
		_send_frame(_pending.slice(0, FRAME))
		_pending = _pending.slice(FRAME)
	if Net.now() > _hang_until:
		transmitting = false
	for id in _sinks:
		_play(_sinks[id], dt)


func _read_mic() -> void:
	var frames := AudioServer.get_input_frames(AudioServer.get_input_frames_available())
	var step := RATE / maxf(AudioServer.get_input_mix_rate(), RATE)
	for f in frames:                 # average down to 16 kHz
		_sum += (f.x + f.y) * 0.5
		_count += 1
		_phase += step
		if _phase >= 1.0:
			_phase -= 1.0
			_pending.append(_sum / _count * Settings.mic_gain)
			_sum = 0.0
			_count = 0
	if _pending.size() > RATE / 4:   # after a hitch, skip the backlog
		_pending = _pending.slice(_pending.size() - FRAME)


func _make_tone(dt: float) -> void:
	_tone_owed = minf(_tone_owed + dt * RATE, RATE / 4.0)
	var hz: float = 220.0 + 110.0 * Net.roster.get(Net.my_id(), {}).get("slot", 0)
	while _tone_owed >= 1.0:
		_tone_owed -= 1.0
		_tone_phase = fmod(_tone_phase + hz / RATE, 1.0)
		_pending.append(sin(_tone_phase * TAU) * 0.2)


func _send_frame(samples: PackedFloat32Array) -> void:
	mic_level = _rms(samples)
	var t: float = Net.now()
	var focused := DisplayServer.window_is_focused()
	var talk: bool = test_tone
	if not talk:
		talk = mic_level > Settings.mic_threshold if Settings.open_mic \
				else Input.is_action_pressed("talk") and focused
	if talk:
		_hang_until = t + HANG
	transmitting = t < _hang_until
	if not transmitting:
		return
	_seq += 1
	var seq := _seq
	var data := _encoder.encode(samples)
	if Net.is_host():
		_relay(1, seq, data)
	else:
		Net.out(1, false, func(): _up.rpc_id(1, seq, data))


static func _rms(samples: PackedFloat32Array) -> float:
	var sum := 0.0
	for s in samples:
		sum += s * s
	return sqrt(sum / samples.size())


# --- network -----------------------------------------------------------------

@rpc("any_peer", "call_remote", "unreliable", 2)
func _up(seq: int, data: PackedByteArray) -> void:
	var id := multiplayer.get_remote_sender_id()
	if not Net.is_host() or not Net.roster.has(id) or data.size() != PACKET:
		return
	var budget: float = _budget.get(id, 60.0)
	if budget < 1.0:
		return
	_budget[id] = budget - 1.0
	_relay(id, seq, data)


## Host: decide who hears it, and tell the game a noise was made.
func _relay(speaker: int, seq: int, data: PackedByteArray) -> void:
	for listener in Net.roster:
		if listener == speaker or not can_hear(speaker, listener):
			continue
		if listener == 1:
			_receive(speaker, seq, data)
		else:
			Net.out(listener, false, func(): _down.rpc_id(listener, speaker, seq, data))
	if Net.in_game() and Game.players.has(speaker):
		Events.noise.emit(Game.players[speaker].net_pos, _rms(Adpcm.decode(data)), speaker)


func can_hear(speaker: int, listener: int) -> bool:
	if not Net.in_game():
		return true
	if not Game.players.has(speaker) or not Game.players.has(listener):
		return false
	if Game.players[speaker].net_pos.distance_to(Game.players[listener].net_pos) > RANGE:
		return false
	return hear_rule.call(speaker, listener) if hear_rule.is_valid() else true


@rpc("authority", "call_remote", "unreliable", 2)
func _down(speaker: int, seq: int, data: PackedByteArray) -> void:
	if data.size() == PACKET:
		_receive(speaker, seq, data)


# --- playback ----------------------------------------------------------------

func _receive(speaker: int, seq: int, data: PackedByteArray) -> void:
	if not _sinks.has(speaker):
		return
	var s: Sink = _sinks[speaker]
	var t: float = Net.now()
	var gap := seq - s.last_seq
	if gap <= 0:
		return                       # late or duplicate
	if s.last_seq >= 0 and gap <= 4 and t - s.last_time < 0.3:
		var hole := PackedVector2Array()
		hole.resize((gap - 1) * FRAME)
		s.queue.append_array(hole)   # keep timing across lost packets
	s.last_seq = seq
	s.last_time = t
	packets_from[speaker] = packets_from.get(speaker, 0) + 1
	var samples := Adpcm.decode(data)
	s.level = maxf(s.level, _rms(samples))
	var frames := PackedVector2Array()
	frames.resize(samples.size())
	for i in samples.size():
		frames[i] = Vector2(samples[i], samples[i])
	s.queue.append_array(frames)
	var waiting := s.queue.size() + s.capacity - s.playback.get_frames_available()
	if waiting > MAX_BUFFER * RATE:
		s.queue = s.queue.slice(s.queue.size() - FRAME)


func _play(s: Sink, dt: float) -> void:
	s.level = move_toward(s.level, 0.0, dt * 0.8)
	if not is_instance_valid(s.player) or not s.player.is_inside_tree():
		return
	if not s.player.playing:
		s.player.play()
		s.playback = s.player.get_stream_playback()
	var space := s.playback.get_frames_available()
	if s.queue.is_empty():
		if space >= s.capacity:
			s.buffering = true       # ran dry; build the cushion again
		return
	if s.buffering:
		if s.queue.size() < START_BUFFER * RATE and Net.now() - s.last_time < 0.1:
			return
		s.buffering = false
	var n := mini(space, s.queue.size())
	if n > 0:
		s.playback.push_buffer(s.queue.slice(0, n))
		s.queue = s.queue.slice(n)
