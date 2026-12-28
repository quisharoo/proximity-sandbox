extends Node
## Screens (title, lobby, in-game, pause) and command-line options for testing:
##   godot --path . -- --host --name=A
##   godot --path . -- --join=127.0.0.1 --name=B

const World := preload("res://scripts/world.gd")
const DebugPanel := preload("res://scripts/debug.gd")

var _world: Node3D
var _ui := CanvasLayer.new()
var _title: Control
var _lobby: Control
var _hud: Control
var _pause: Control
var _message: Label
var _join_button: Button
var _roster_box: VBoxContainer
var _start: Button
var _lobby_hint: Label
var _code: Button
var _prompt: Label
var _talk: Label
var _voices: VBoxContainer
var _meter: ProgressBar
var _to_lobby: Button


func _ready() -> void:
	get_tree().auto_accept_quit = true
	add_child(_ui)
	_build_hud()
	_build_title()
	_build_lobby()
	_build_pause()
	add_child(DebugPanel.new())
	Net.state_changed.connect(_refresh)
	Net.roster_changed.connect(_refresh_roster)
	Net.invite_changed.connect(_refresh_roster)
	Net.ended.connect(func(reason): _message.text = reason)
	_refresh()
	_command_line()


func _command_line() -> void:
	var opts := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		opts[kv[0]] = kv[1] if kv.size() > 1 else ""
	if opts.is_empty():
		return
	Settings.persist = false
	Settings.player_name = opts.get("name", Settings.player_name)
	if opts.has("slot"):
		get_window().title = Settings.player_name
		var s: int = opts.slot.to_int()
		var area := DisplayServer.screen_get_usable_rect()
		get_window().size = area.size / 2 - Vector2i(0, 32)
		get_window().position = area.position + Vector2i(s % 2, s / 2) * area.size / 2 + Vector2i(0, 28)
	Net.use_internet = opts.has("internet")
	var port: int = opts.get("port", str(Net.PORT)).to_int()
	if opts.has("test"):
		add_child(load("res://tests/bot.gd").new().configure(opts))
	if opts.has("host"):
		_message.text = Net.host(port)
	elif opts.has("join"):
		_message.text = Net.join(opts.join, port)


# --- state -------------------------------------------------------------------

func _refresh() -> void:
	var s: Net.State = Net.state
	if s >= Net.State.LOADING and _world == null:
		_world = World.new()
		add_child(_world)
	elif s < Net.State.LOADING and _world != null:
		remove_child(_world)
		_world.queue_free()
		_world = null
	_title.visible = s <= Net.State.CONNECTING
	_join_button.disabled = s == Net.State.CONNECTING
	_join_button.text = "Joining..." if s == Net.State.CONNECTING else "Join"
	_lobby.visible = s == Net.State.LOBBY
	_hud.visible = s >= Net.State.LOADING
	_pause.visible = false
	if s == Net.State.LOBBY:
		_message.text = ""
	_capture(s == Net.State.PLAYING)
	_refresh_roster()


func _capture(on: bool) -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause") and (Net.in_game() or Net.state == Net.State.LOBBY):
		_show_pause(not _pause.visible)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and Net.in_game() and _pause != null:
		_capture(false)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN and Net.in_game() and _pause != null:
		_capture(not _pause.visible)


func _show_pause(on: bool) -> void:
	_pause.visible = on
	_to_lobby.visible = Net.is_host() and Net.in_game()
	_capture(Net.in_game() and not on)
	if on:
		_refresh_voices()
	else:
		Settings.save()


func _process(_dt: float) -> void:
	if _hud.visible:
		var p := Game.local_player()
		_prompt.text = "Waiting for everyone to load..."
		if p != null and Net.in_game():
			_prompt.text = ""
			if p.held:
				_prompt.text = "Click to throw   E to drop"
			elif p.target is Prop:
				_prompt.text = "E  Pick up"
			elif p.target is Usable:
				_prompt.text = "E  " + p.target.prompt
	_talk.visible = Net.state >= Net.State.LOBBY
	_talk.text = "Talking" if Voice.transmitting else ("Open mic" if Settings.open_mic else "Hold V to talk")
	_talk.modulate = Color("8df08d") if Voice.transmitting else Color(1, 1, 1, 0.6)
	if _pause.visible:
		_meter.value = Voice.mic_level


# --- building the screens ----------------------------------------------------

func _panel(title: String, width := 420) -> VBoxContainer:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(center)
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.11, 0.13, 0.95)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(24)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = width
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var l := _label(box, title)
	l.add_theme_font_size_override("font_size", 26)
	box.set_meta("screen", center)
	return box


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size.y = 36
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _field(parent: Node, label: String, text: String) -> LineEdit:
	_label(parent, label)
	var e := LineEdit.new()
	e.text = text
	parent.add_child(e)
	return e


func _slider(parent: Node, label: String, from: float, to: float, value: float, changed: Callable) -> HSlider:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var l := _label(row, label)
	l.custom_minimum_size.x = 170
	var s := HSlider.new()
	s.min_value = from
	s.max_value = to
	s.step = (to - from) / 200.0
	s.value = value
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.value_changed.connect(changed)
	row.add_child(s)
	return s


func _build_title() -> void:
	var box := _panel("Proximity Sandbox")
	_title = box.get_meta("screen")
	var who := _field(box, "Your name", Settings.player_name)
	who.max_length = 20
	var addr := _field(box, "Invite code from your friend", Settings.last_address)
	addr.placeholder_text = "ABCD-1234"
	var join := func():
		Settings.player_name = who.text
		Settings.last_address = addr.text
		Settings.save()
		_message.text = Net.join(addr.text)
	addr.text_submitted.connect(func(_text): join.call())
	_join_button = _button(box, "Join", join)
	addr.grab_focus.call_deferred()
	_label(box, "or").horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(box, "Host a game", func():
		Settings.player_name = who.text
		Settings.save()
		_message.text = Net.host())
	_message = _label(box, "")
	_message.add_theme_color_override("font_color", Color("ffb37a"))


func _build_lobby() -> void:
	var box := _panel("Lobby")
	_lobby = box.get_meta("screen")
	_roster_box = VBoxContainer.new()
	box.add_child(_roster_box)
	_code = _button(box, "", func():
		DisplayServer.clipboard_set(Net.invite_code)
		_code.text = "Copied. Send it to your friend.")
	_code.add_theme_font_size_override("font_size", 22)
	_lobby_hint = _label(box, "")
	_lobby_hint.modulate.a = 0.7
	_start = _button(box, "Start", func(): Net.start_game())
	_button(box, "Mic and settings", func(): _show_pause(true))
	_button(box, "Leave", func(): Net.leave())


func _refresh_roster() -> void:
	for c in _roster_box.get_children():
		c.queue_free()
	for id in Net.roster:
		var l := _label(_roster_box, "%s%s" % [Net.name_of(id), "  (host)" if id == 1 else ""])
		l.modulate = Player.COLORS[Net.roster[id].slot].lightened(0.3)
	_start.visible = Net.is_host()
	_code.visible = Net.is_host() and Net.invite_code != ""
	_code.text = "%s   (click to copy)" % Net.invite_code
	if Net.is_host():
		_lobby_hint.text = "%d of %d players." % [Net.roster.size(), Net.MAX_PLAYERS]
		if Net.invite_pending:
			_lobby_hint.text += " Getting an invite code..."
		elif Net.invite_code == "":
			_lobby_hint.text += " Your router wouldn't open a port, so there's no invite code. Forward UDP port %d to this computer, or use Tailscale." % Net.PORT
		_lobby_hint.text += "\nIn the same house, join with:\n" + "\n".join(_addresses())
	else:
		_lobby_hint.text = "Waiting for the host to start."
	if _pause.visible:
		_refresh_voices()


func _addresses() -> PackedStringArray:
	var out := PackedStringArray()
	for a in IP.get_local_addresses():
		if a.contains(":") or a.begins_with("127.") or a.begins_with("169.254."):
			continue
		var second := a.get_slice(".", 1).to_int()
		if a.begins_with("100.") and second >= 64 and second < 128:
			out.append(a + "  (Tailscale)")
		else:
			out.append(a + "  (same network)")
	return out


func _build_hud() -> void:
	_hud = Control.new()
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_hud)
	var dot := ColorRect.new()
	dot.color = Color(1, 1, 1, 0.8)
	dot.size = Vector2(4, 4)
	dot.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_KEEP_SIZE)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(dot)
	_prompt = _screen_label(_hud, 0.5, 0.58)
	_talk = _screen_label(_ui, 0.5, 0.94)


func _screen_label(parent: Node, x: float, y: float) -> Label:
	var l := Label.new()
	l.anchor_left = x
	l.anchor_right = x
	l.anchor_top = y
	l.anchor_bottom = y
	l.grow_horizontal = Control.GROW_DIRECTION_BOTH
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_constant_override("outline_size", 6)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	parent.add_child(l)
	return l


func _build_pause() -> void:
	var box := _panel("Settings", 520)
	_pause = box.get_meta("screen")
	var mic := OptionButton.new()
	for d in AudioServer.get_input_device_list():
		mic.add_item(d)
		if d == Settings.mic_device:
			mic.select(mic.item_count - 1)
	mic.item_selected.connect(func(i): Voice.set_device(mic.get_item_text(i)))
	_label(box, "Microphone")
	box.add_child(mic)
	_meter = ProgressBar.new()
	_meter.max_value = 0.3
	_meter.show_percentage = false
	_meter.custom_minimum_size.y = 10
	box.add_child(_meter)
	_slider(box, "Mic volume", 0.0, 4.0, Settings.mic_gain, func(v): Settings.mic_gain = v)
	var open := CheckBox.new()
	open.text = "Open mic (off = hold V to talk)"
	open.button_pressed = Settings.open_mic
	open.toggled.connect(func(on): Settings.open_mic = on)
	box.add_child(open)
	_slider(box, "Open mic threshold", 0.0, 0.15, Settings.mic_threshold, func(v): Settings.mic_threshold = v)
	_slider(box, "Mouse sensitivity", 0.0005, 0.006, Settings.mouse_sensitivity,
			func(v): Settings.mouse_sensitivity = v)
	_label(box, "Other players")
	_voices = VBoxContainer.new()
	box.add_child(_voices)
	_button(box, "Back", func(): _show_pause(false))
	_to_lobby = _button(box, "Return everyone to lobby", func(): Net.return_to_lobby())
	_button(box, "Leave game", func(): Net.leave())


func _refresh_voices() -> void:
	for c in _voices.get_children():
		c.queue_free()
	for id in Net.others():
		var row := HBoxContainer.new()
		_voices.add_child(row)
		var mute := CheckBox.new()
		mute.text = "Mute"
		mute.button_pressed = Voice.is_muted(id)
		var s := _slider(row, Net.name_of(id), 0.0, 2.0, Voice.volume_of(id),
				func(v): Voice.set_player(id, Voice.is_muted(id), v))
		s.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mute.toggled.connect(func(on): Voice.set_player(id, on, Voice.volume_of(id)))
		row.add_child(mute)
