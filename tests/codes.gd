extends SceneTree
## godot --headless --path . -s tests/codes.gd   Invite codes.

func _init() -> void:
	var bad := 0
	var slipped := 0
	for i in 5000:
		var ip := "%d.%d.%d.%d" % [randi_range(1, 223), randi() % 256, randi() % 256, randi() % 256]
		var code := Invite.encode(ip)
		if Invite.decode(code) != ip or Invite.decode(" " + code.to_lower().replace("-", " ")) != ip:
			bad += 1
		var at: int = [0, 1, 2, 3, 5, 6, 7, 8].pick_random()   # one wrong character
		var typo := code
		typo[at] = Invite.ALPHABET[(Invite.ALPHABET.find(code[at]) + randi_range(1, 31)) % 32]
		if Invite.decode(typo) != "":
			slipped += 1
	var ok := bad == 0 and slipped < 100 and Invite.decode("hello") == "" and Invite.is_public("8.8.8.8")
	ok = ok and not Invite.is_public("100.64.0.1")  # public-ok: first address of the reserved carrier range, not a real machine
	print("CHECK %s codes: %d wrong, %d of 5000 typos not caught" % ["ok  " if ok else "FAIL", bad, slipped])
	quit(0 if ok else 1)
