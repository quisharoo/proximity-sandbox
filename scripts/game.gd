extends Node
## Shared state while playing. The host owns props, usables and holding, and
## checks everyone's movement. Clients send where they moved and ask to interact.

const TICK := 1.0 / 30.0
const REACH := 3.5                   # a little over the client's 2.5 m, for lag
const MAX_PROPS := 30
const THROW_SPEED := 11.0

var world: Node3D
var players := {}                    # peer id -> Player
var props := {}                      # prop id -> Prop
var usables := {}                    # name -> Usable
var run_id := 0
var corrections := 0                 # moves the host refused, for debugging

var _next_prop := 1
var _accum := 0.0
var _full_at := 0.0


func _ready() -> void:
	process_physics_priority = 10    # after players and props have moved
	Net.roster_changed.connect(_drop_missing)
	Net.state_changed.connect(_on_state)


func local_player() -> Player:
	return players.get(Net.my_id())


## Called by the world once it has built itself.
func begin(w: Node3D) -> void:
	world = w
	run_id += 1
	players.clear()
	props.clear()
	_next_prop = 1
	corrections = 0
	for id in Net.roster:
		var p := Player.new()
		p.setup(id, w.spawn_point(Net.roster[id].slot))
		players[id] = p
		w.add_child(p)


func end() -> void:
	run_id += 1
	world = null
	players.clear()
	props.clear()
	usables.clear()


func _on_state() -> void:
	if Net.in_game() and Net.is_host():
		for s in world.prop_spawns:
			spawn_prop(s[0], s[1])


func _drop_missing() -> void:
	for id in players.keys():
		if Net.roster.has(id):
			continue
		var p: Player = players[id]
		if Net.is_host() and p.held:
			_release(id, p.look_dir(), false)
		players.erase(id)
		p.queue_free()


# --- movement ----------------------------------------------------------------

func _physics_process(dt: float) -> void:
	if not Net.in_game():
		return
	_accum += dt
	if _accum < TICK - 0.001:
		return
	_accum = fmod(_accum, TICK)
	if Net.is_host():
		_send_snapshot()
	else:
		var p := local_player()
		var t: float = Net.now()
		var epoch := p.epoch
		var pos := p.global_position
		var look := p.look
		Net.out(1, false, func(): _move.rpc_id(1, epoch, t, pos, look))


@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _move(epoch: int, t: float, pos: Vector3, look: Vector3) -> void:
	var p: Player = players.get(multiplayer.get_remote_sender_id())
	if p == null or not Net.is_host() or epoch != p.epoch:
		return                       # epoch differs: sent before a teleport
	if not (is_finite(t) and pos.is_finite() and look.is_finite()):
		return
	if p.accept_move(pos):
		look.y = clampf(look.y, -1.55, 1.55)
		look.z = clampf(look.z, 0.0, 1.0)
		p.look = look
		p.interp.push(t, pos, look)
	else:
		corrections += 1
		teleport(p.id, p.net_pos)


## Host: put a player somewhere.
func teleport(id: int, pos: Vector3) -> void:
	if not Net.is_host() or not players.has(id):
		return
	var epoch: int = players[id].epoch + 1
	for other in Net.others():
		Net.out(other, true, func(): _teleport.rpc_id(other, id, epoch, pos))
	_teleport(id, epoch, pos)


@rpc("authority", "call_remote", "reliable")
func _teleport(id: int, epoch: int, pos: Vector3) -> void:
	if players.has(id):
		players[id].teleported(epoch, pos)


func _send_snapshot() -> void:
	var t: float = Net.now()
	var full := t > _full_at         # resting props are only resent now and then
	if full:
		_full_at = t + 0.5
	var ps := PackedFloat32Array()
	for id in players:
		var p: Player = players[id]
		ps.append_array([p.slot, p.net_pos.x, p.net_pos.y, p.net_pos.z, p.look.x, p.look.y, p.look.z])
	var bs := PackedFloat32Array()
	for id in props:
		var b: Prop = props[id]
		if b.global_position.y < -20.0 and b.holder == 0:
			b.put(world.spawn_point(0) + Vector3.UP * 2.0, Vector3.ZERO)
		if b.holder == 0 and (full or not b.sleeping):
			var o := b.global_position
			var q := b.quaternion
			bs.append_array([id, o.x, o.y, o.z, q.x, q.y, q.z, q.w])
	for id in Net.others():
		Net.out(id, false, func(): _snapshot.rpc_id(id, t, ps, bs))


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _snapshot(t: float, ps: PackedFloat32Array, bs: PackedFloat32Array) -> void:
	if not Net.in_game():
		return
	for i in range(0, ps.size(), 7):
		var p: Player = players.get(Net.id_for_slot(int(ps[i])))
		if p != null and not p.is_local:
			p.net_pos = Vector3(ps[i + 1], ps[i + 2], ps[i + 3])
			p.look = Vector3(ps[i + 4], ps[i + 5], ps[i + 6])
			p.interp.push(t, p.net_pos, p.look)
	for i in range(0, bs.size(), 8):
		var b: Prop = props.get(int(bs[i]))
		if b != null and b.holder == 0 and t > b.released_at:
			b.interp.push(t, Vector3(bs[i + 1], bs[i + 2], bs[i + 3]),
					Quaternion(bs[i + 4], bs[i + 5], bs[i + 6], bs[i + 7]).normalized())


# --- props -------------------------------------------------------------------

## Host: add a carryable object for everyone.
func spawn_prop(kind: String, pos: Vector3) -> int:
	if not Net.is_host() or not Net.in_game() or props.size() >= MAX_PROPS:
		return 0
	var id := _next_prop
	_next_prop += 1
	for other in Net.others():
		Net.out(other, true, func(): _spawn_prop.rpc_id(other, id, kind, pos))
	_spawn_prop(id, kind, pos)
	return id


@rpc("authority", "call_remote", "reliable")
func _spawn_prop(id: int, kind: String, pos: Vector3) -> void:
	if world == null:
		return
	var b := Prop.new()
	b.setup(id, kind, pos)
	props[id] = b
	world.add_child(b)


func ask_pick_up(id: int) -> void:
	_ask(_pick_up, func(): _pick_up.rpc_id(1, id), [id])


func ask_release(dir: Vector3, throw: bool) -> void:
	_ask(_let_go, func(): _let_go.rpc_id(1, dir, throw), [dir, throw])


func ask_use(usable: String) -> void:
	_ask(_use, func(): _use.rpc_id(1, usable), [usable])


func _ask(local: Callable, remote: Callable, args: Array) -> void:
	if Net.is_host():
		local.callv(args)
	else:
		Net.out(1, true, remote)


## The player making the current request.
func _asker() -> Player:
	if not Net.is_host() or not Net.in_game():
		return null
	var id := multiplayer.get_remote_sender_id()
	return players.get(id if id != 0 else 1)


@rpc("any_peer", "call_remote", "reliable")
func _pick_up(prop_id: int) -> void:
	var p := _asker()
	var b: Prop = props.get(prop_id)
	if p == null or b == null or b.holder != 0 or p.held != null:
		return
	if p.eye().distance_to(b.global_position) > REACH + b.radius:
		return
	for id in Net.others():
		Net.out(id, true, func(): _held.rpc_id(id, prop_id, p.id))
	_held(prop_id, p.id)


@rpc("any_peer", "call_remote", "reliable")
func _let_go(dir: Vector3, throw: bool) -> void:
	var p := _asker()
	if p != null and p.held != null and dir.is_finite() and dir.length() > 0.1:
		_release(p.id, dir.normalized(), throw)


func _release(id: int, dir: Vector3, throw: bool) -> void:
	var p: Player = players[id]
	var b: Prop = p.held
	var from := p.eye()
	var to := from + dir * Player.HOLD_DISTANCE
	# Don't let anyone push things through a wall.
	var query := PhysicsRayQueryParameters3D.create(from, to + dir * b.radius, 1)
	var hit := world.get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		to = hit.position - dir * b.radius
	var velocity := dir * THROW_SPEED / sqrt(b.mass) + Vector3.UP * 1.5 if throw else Vector3.ZERO
	var t: float = Net.now()
	var prop_id := b.id
	for other in Net.others():
		Net.out(other, true, func(): _released.rpc_id(other, prop_id, t, to, velocity))
	_released(prop_id, t, to, velocity)


@rpc("authority", "call_remote", "reliable")
func _held(prop_id: int, holder: int) -> void:
	if props.has(prop_id) and players.has(holder):
		props[prop_id].hold(players[holder])


@rpc("authority", "call_remote", "reliable")
func _released(prop_id: int, t: float, pos: Vector3, velocity: Vector3) -> void:
	if props.has(prop_id):
		props[prop_id].release(t, pos, velocity)


# --- usables (doors, buttons) ------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func _use(usable: String) -> void:
	var p := _asker()
	var u: Usable = usables.get(usable)
	if p == null or u == null or p.eye().distance_to(u.reach_point()) > REACH:
		return
	set_usable(usable, not u.on)
	u.used.emit(p.id)


## Host: change a door/switch for everyone.
func set_usable(usable: String, on: bool) -> void:
	for id in Net.others():
		Net.out(id, true, func(): _usable.rpc_id(id, usable, on))
	_usable(usable, on)


@rpc("authority", "call_remote", "reliable")
func _usable(usable: String, on: bool) -> void:
	if usables.has(usable):
		usables[usable].apply(on)
