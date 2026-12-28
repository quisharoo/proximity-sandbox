extends Node
## Session: host, join, lobby, start, leave. One player is the host (peer 1).
## Clients only ever talk to the host. Swap _make_host/_make_client to change
## transport (e.g. Steam); nothing else knows it is ENet.

signal state_changed
signal roster_changed
signal ended(reason: String)
signal invite_changed

enum State { OFFLINE, CONNECTING, LOBBY, LOADING, PLAYING }

const PROTOCOL := 1
const PORT := 24565
const MAX_PLAYERS := 4
const LOAD_TIMEOUT := 20.0
const HELLO_TIMEOUT := 5.0

## peer id -> {name: String, slot: int}
var roster := {}
var state := State.OFFLINE
var ping_ms := 0
var invite_code := ""               # what friends type to join over the internet
var invite_pending := false
var use_internet := true             # off for test runs, so they leave the router alone

# Simulated bad network, applied to everything this machine sends.
var sim_latency := 0.0
var sim_jitter := 0.0
var sim_loss := 0.0

var _invite: Invite
var _queue: Array = []           # [due, target, callable], reliable and unreliable
var _reliable_due := 0.0
var _loaded := {}
var _load_deadline := 0.0
var _greeting := {}              # connected peers that have not said hello: id -> deadline
var _ping_at := 0.0


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	(multiplayer as SceneMultiplayer).server_relay = false
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func(): _finish("Could not reach the host."))
	multiplayer.server_disconnected.connect(func(): _finish("The host left or the connection dropped."))


func now() -> float:
	return Time.get_ticks_usec() / 1e6


func is_host() -> bool:
	return state != State.OFFLINE and state != State.CONNECTING and multiplayer.is_server()


func my_id() -> int:
	return multiplayer.get_unique_id() if state != State.OFFLINE else 0


func in_game() -> bool:
	return state == State.PLAYING


func name_of(id: int) -> String:
	return roster[id].name if roster.has(id) else "?"


func id_for_slot(slot: int) -> int:
	for id in roster:
		if roster[id].slot == slot:
			return id
	return 0


## Everyone in the session except this machine.
func others() -> Array:
	return roster.keys().filter(func(id): return id != my_id())


# --- transport ---------------------------------------------------------------

func _make_host(port: int) -> MultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	# Spare connections so a full lobby can say so instead of timing out.
	return peer if peer.create_server(port, MAX_PLAYERS + 4) == OK else null


func _make_client(address: String, port: int) -> MultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	return peer if peer.create_client(address, port) == OK else null


## Notice a dead connection in 5-10 s rather than ENet's default of up to 30.
func _tune(id: int) -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet != null:
		enet.get_peer(id).set_timeout(32, 5000, 10000)


# --- host / join / leave -----------------------------------------------------

func host(port := PORT) -> String:
	var peer := _make_host(port)
	if peer == null:
		return "Could not open UDP port %d. Is another game already hosting?" % port
	multiplayer.multiplayer_peer = peer
	roster = {1: {"name": _clean_name(Settings.player_name), "slot": 0}}
	_set_state(State.LOBBY)
	roster_changed.emit()
	if use_internet:
		_open_invite(port)
	return ""


func _open_invite(port: int) -> void:
	invite_pending = true
	_invite = Invite.new()
	var mine := _invite
	mine.ready.connect(func(code):
		if _invite == mine:
			invite_code = code
			invite_pending = false
			print("Invite code: %s" % (code if code else "none, the router said no"))
			invite_changed.emit())
	mine.open(port)
	invite_changed.emit()


func _close_invite() -> void:
	if _invite != null:
		_invite.close()
	_invite = null
	invite_code = ""
	invite_pending = false


func _exit_tree() -> void:
	_close_invite()


## Takes an invite code or an address.
func join(address: String, port := PORT) -> String:
	address = address.strip_edges()
	var from_code := Invite.decode(address)
	if from_code != "":
		address = from_code
	elif not address.contains("."):
		return "That code isn't right. Check it and try again."
	var parts := address.split(":")
	if parts.size() == 2 and parts[1].is_valid_int():
		port = parts[1].to_int()
	var peer := _make_client(parts[0], port)
	if peer == null:
		return "That address doesn't look right."
	multiplayer.multiplayer_peer = peer
	_set_state(State.CONNECTING)
	return ""


func leave() -> void:
	if state != State.OFFLINE:
		_finish("")


func _finish(reason: String) -> void:
	if state == State.OFFLINE:
		return
	var peer := multiplayer.multiplayer_peer
	if peer != null:
		peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_close_invite()
	roster = {}
	_queue.clear()
	_reliable_due = 0.0
	_loaded.clear()
	_greeting.clear()
	ping_ms = 0
	_set_state(State.OFFLINE)
	roster_changed.emit()
	ended.emit(reason)


func _set_state(s: State) -> void:
	state = s
	state_changed.emit()


func _on_connected() -> void:
	_tune(1)
	_hello.rpc_id(1, PROTOCOL, Settings.player_name)


func _on_peer_connected(id: int) -> void:
	if multiplayer.is_server():
		_tune(id)
		_greeting[id] = now() + HELLO_TIMEOUT


func _on_peer_disconnected(id: int) -> void:
	if not multiplayer.is_server():
		return
	_greeting.erase(id)
	if roster.has(id):
		roster.erase(id)
		_share_roster()
		_check_loaded()


@rpc("any_peer", "call_remote", "reliable")
func _hello(protocol: int, player_name: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if roster.has(id) or not _greeting.has(id):
		return
	_greeting.erase(id)
	if protocol != PROTOCOL:
		_reject(id, "You and the host have different versions of the game.")
	elif state != State.LOBBY:
		_reject(id, "That game has already started. Wait for the lobby.")
	elif roster.size() >= MAX_PLAYERS:
		_reject(id, "That lobby is full.")
	else:
		var slot := 0
		while id_for_slot(slot) != 0:
			slot += 1
		roster[id] = {"name": _clean_name(player_name), "slot": slot}
		_share_roster()


func _reject(id: int, reason: String) -> void:
	_rejected.rpc_id(id, reason)
	# The client hangs up when it reads this; force it if it does not.
	get_tree().create_timer(1.0).timeout.connect(func():
		if state != State.OFFLINE and id in multiplayer.get_peers():
			multiplayer.multiplayer_peer.disconnect_peer(id))


@rpc("authority", "call_remote", "reliable")
func _rejected(reason: String) -> void:
	_finish.call_deferred(reason)


func _clean_name(raw: String) -> String:
	var n := raw.strip_edges().strip_escapes().left(20)
	return n if n != "" else "Player"


func _share_roster() -> void:
	for id in others():
		out(id, true, func(): _roster.rpc_id(id, roster))
	roster_changed.emit()


@rpc("authority", "call_remote", "reliable")
func _roster(r: Dictionary) -> void:
	roster = r
	if state == State.CONNECTING:
		_set_state(State.LOBBY)
	roster_changed.emit()


# --- lobby <-> game ----------------------------------------------------------

func start_game() -> void:
	if not is_host() or state != State.LOBBY:
		return
	_loaded.clear()
	_load_deadline = now() + LOAD_TIMEOUT
	for id in others():
		out(id, true, func(): _load.rpc_id(id))
	_load()


@rpc("authority", "call_remote", "reliable")
func _load() -> void:
	_set_state(State.LOADING)        # main.gd builds the world synchronously
	if is_host():
		_loaded[1] = true
		_check_loaded()
	else:
		out(1, true, func(): _load_done.rpc_id(1))


@rpc("any_peer", "call_remote", "reliable")
func _load_done() -> void:
	if is_host():
		_loaded[multiplayer.get_remote_sender_id()] = true
		_check_loaded()


func _check_loaded() -> void:
	if state != State.LOADING:
		return
	for id in roster:
		if not _loaded.has(id):
			return
	for id in others():
		out(id, true, func(): _go.rpc_id(id))
	_go()


@rpc("authority", "call_remote", "reliable")
func _go() -> void:
	_set_state(State.PLAYING)


func return_to_lobby() -> void:
	if not is_host() or state != State.PLAYING:
		return
	for id in others():
		out(id, true, func(): _lobby.rpc_id(id))
	_lobby()


@rpc("authority", "call_remote", "reliable")
func _lobby() -> void:
	_set_state(State.LOBBY)


# --- sending, with optional simulated lag ------------------------------------

## All gameplay traffic goes through here so the debug lag settings affect it.
func out(target: int, reliable: bool, send: Callable) -> void:
	if sim_latency <= 0.0 and sim_loss <= 0.0 and _queue.is_empty():
		_deliver(target, send)
		return
	if not reliable and randf() < sim_loss:
		return
	var due := now() + sim_latency + randf() * sim_jitter
	if reliable:                     # reliable messages must stay in order
		if randf() < sim_loss:
			due += 0.1 + sim_latency * 2.0   # a resend
		due = maxf(due, _reliable_due)
		_reliable_due = due
	_queue.append([due, target, send])


func _deliver(target: int, send: Callable) -> void:
	if state != State.OFFLINE and target in multiplayer.get_peers():
		send.call()


func _process(_dt: float) -> void:
	if state == State.OFFLINE:
		return
	var t := now()
	if not _queue.is_empty():
		var ready := _queue.filter(func(m): return m[0] <= t)
		_queue = _queue.filter(func(m): return m[0] > t)
		for m in ready:
			_deliver(m[1], m[2])
	if multiplayer.is_server():
		for id in _greeting.keys():
			if t > _greeting[id]:
				_greeting.erase(id)
				multiplayer.multiplayer_peer.disconnect_peer(id)
		if state == State.LOADING and t > _load_deadline:
			for id in others():
				if not _loaded.has(id):
					multiplayer.multiplayer_peer.disconnect_peer(id)
			_load_deadline = t + LOAD_TIMEOUT
	elif state >= State.LOBBY and t > _ping_at:
		_ping_at = t + 1.0
		out(1, false, func(): _ping.rpc_id(1, t))


@rpc("any_peer", "call_remote", "unreliable")
func _ping(t: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if roster.has(id):
		out(id, false, func(): _pong.rpc_id(id, t))


@rpc("authority", "call_remote", "unreliable")
func _pong(t: float) -> void:
	ping_ms = int((now() - t) * 1000.0)
