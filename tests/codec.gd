extends SceneTree
## godot --headless --path . -s tests/codec.gd   Voice codec quality and cost.

func _init() -> void:
	var samples := PackedFloat32Array()
	for i in 16000:                  # voice-like: harmonics with a moving pitch and loudness
		var t := i / 16000.0
		var f := 140.0 + 30.0 * sin(t * 5.0)
		var env := 0.5 + 0.5 * sin(t * 18.0)
		var v := 0.0
		for h in range(1, 12):
			v += sin(TAU * f * h * t) / h
		samples.append(v * 0.15 * env)
	var enc := Adpcm.new()
	var signal_power := 0.0
	var error_power := 0.0
	var start := Time.get_ticks_usec()
	for i in range(0, 16000, 320):
		var frame := samples.slice(i, i + 320)
		var data := enc.encode(frame)
		if i == 3200:
			continue                 # lose a packet; the next must still decode
		var back := Adpcm.decode(data)
		for j in 320:
			signal_power += frame[j] ** 2
			error_power += (frame[j] - back[j]) ** 2
	var ms := (Time.get_ticks_usec() - start) / 1000.0
	var snr := 10.0 * log(signal_power / error_power) / log(10.0)
	print("CHECK %s codec: %.1f dB signal to noise, %.1f ms CPU per second of speech" % ["ok  " if snr > 18.0 else "FAIL", snr, ms])
	quit(0 if snr > 18.0 else 1)
