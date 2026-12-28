class_name Player
extends CharacterBody3D
## First-person body. The owner moves it locally; everyone else sees it through
## an interpolated copy the host has checked.

const WALK := 3.6
const SPRINT := 6.2
const CROUCH := 1.9
const JUMP := 4.6
const GRAVITY := 13.0
const ACCEL := 40.0
const AIR_ACCEL := 9.0
const EYE_STAND := 1.62
const EYE_CROUCH := 0.95
const TALL := 1.8
const SHORT := 1.15
const HOLD_DISTANCE := 1.5
const USE_RANGE := 2.5
const COLORS: PackedColorArray = [Color("e8a33d"), Color("4fa3e0"), Color("d9607f"), Color("6cc06a")]

var id := 0
var slot := 0
var is_local := false
var look := Vector3.ZERO             # yaw, pitch, crouch 0..1
var net_pos := Vector3.ZERO          # latest known position; use this for game rules
var epoch := 0                       # bumped on teleport
var held: Prop
var interp := Interp.new()
var camera: Camera3D
var target: Node                     # what the crosshair is on

var _shape := CollisionShape3D.new()
var _head := Node3D.new()
var _torso: MeshInstance3D
var _mouth: MeshInstance3D
var _budget := SPRINT                # host: metres this player may still move
var _checked_at := 0.0
var _prev := Vector3.ZERO


func setup(peer: int, pos: Vector3) -> void:
	id = peer
	slot = Net.roster[peer].slot
	is_local = peer == Net.my_id()
	position = pos
	net_pos = pos
	_prev = pos
	_checked_at = Net.now()
	name = "Player%d" % slot


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1 | 2 | 4 | 8
	floor_snap_length = 0.3
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.32
	_shape.shape = capsule
	add_child(_shape)
	_set_height(0.0)

	var color := COLORS[slot]
	_torso = _mesh(CapsuleMesh.new(), color)
	_torso.mesh.radius = 0.3
	_torso.mesh.height = 1.35
	add_child(_torso)
	add_child(_head)
	var skull := _mesh(SphereMesh.new(), color.lightened(0.25))
	skull.scale = Vector3.ONE * 0.42
	_head.add_child(skull)
	var visor := _mesh(BoxMesh.new(), Color("20242c"))
	visor.mesh.size = Vector3(0.3, 0.1, 0.12)
	visor.position = Vector3(0, 0.05, -0.16)
	_head.add_child(visor)
	_mouth = _mesh(SphereMesh.new(), Color.WHITE)
	_mouth.material_override.emission_enabled = true
	_mouth.position = Vector3(0, -0.09, -0.19)
	_head.add_child(_mouth)

	if is_local:
		for m in [_torso, skull, visor, _mouth]:
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		camera = Camera3D.new()
		camera.fov = 80.0
		camera.near = 0.05
		camera.top_level = true
		add_child(camera)
		camera.make_current()
	else:
		var tag := Label3D.new()
		tag.text = Net.name_of(id)
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font_size = 40
		tag.outline_size = 10
		tag.pixel_size = 0.004
		tag.position.y = 0.42
		_head.add_child(tag)
		Voice.attach(id, _head)
	_pose()


static func _mesh(mesh: PrimitiveMesh, color: Color) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	m.material_override = mat
	return m


func look_dir() -> Vector3:
	return Basis.from_euler(Vector3(look.y, look.x, 0)) * Vector3.FORWARD


func eye_height() -> float:
	return lerpf(EYE_STAND, EYE_CROUCH, look.z)


## Eye position from the latest known state; use for rules, not for drawing.
func eye() -> Vector3:
	return net_pos + Vector3.UP * eye_height()


## Where a carried object is drawn.
func hold_point() -> Vector3:
	var from := camera.global_position if is_local else _head.global_position
	var yaw_pitch := look if is_local else Vector3(rotation.y, _head.rotation.x, 0)
	var b := Basis.from_euler(Vector3(yaw_pitch.y, yaw_pitch.x, 0))
	return from + b * Vector3(0.25, -0.3, -HOLD_DISTANCE)


func _set_height(crouch: float) -> void:
	var h := lerpf(TALL, SHORT, crouch)
	_shape.shape.height = h
	_shape.position.y = h / 2.0


func _pose() -> void:
	var h := lerpf(EYE_STAND, EYE_CROUCH, look.z)
	_head.position.y = h
	_torso.scale.y = (h - 0.2) / 1.35
	_torso.position.y = (h - 0.2) / 2.0


# --- owner -------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not is_local or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	if event is InputEventMouseMotion:
		look.x = wrapf(look.x - event.relative.x * Settings.mouse_sensitivity, -PI, PI)
		look.y = clampf(look.y - event.relative.y * Settings.mouse_sensitivity, -1.5, 1.5)
	elif event.is_action_pressed("interact"):
		interact()
	elif event.is_action_pressed("throw") and held != null:
		Game.ask_release(look_dir(), true)


func interact() -> void:
	if held != null:
		Game.ask_release(look_dir(), false)
	elif target is Prop:
		Game.ask_pick_up(target.id)
	elif target is Usable:
		Game.ask_use(target.name)


func _physics_process(dt: float) -> void:
	if not is_local or not Net.in_game():
		return
	var free := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var stick := Input.get_vector("left", "right", "forward", "back") if free else Vector2.ZERO
	step(dt, stick, free and Input.is_action_pressed("sprint"),
			free and Input.is_action_pressed("crouch"), free and Input.is_action_just_pressed("jump"))


## One tick of movement. Separate from input so tests can drive it.
func step(dt: float, stick: Vector2, sprint: bool, crouch: bool, jump: bool) -> void:
	var want := 1.0 if crouch else 0.0
	if want < look.z and _blocked_above():
		want = look.z
	look.z = move_toward(look.z, want, dt * 7.0)
	_set_height(look.z)
	var speed := lerpf(SPRINT if sprint and stick.y < 0.0 else WALK, CROUCH, look.z)
	var wish := Basis(Vector3.UP, look.x) * Vector3(stick.x, 0, stick.y) * speed
	var flat := Vector3(velocity.x, 0, velocity.z)
	flat = flat.move_toward(wish, (ACCEL if is_on_floor() else AIR_ACCEL) * dt)
	velocity.x = flat.x
	velocity.z = flat.z
	if is_on_floor():
		if jump and look.z < 0.5:
			velocity.y = JUMP
	else:
		velocity.y -= GRAVITY * dt
	_prev = global_position
	move_and_slide()
	net_pos = global_position
	if global_position.y < -20.0 and Net.is_host():
		Game.teleport(id, Game.world.spawn_point(slot))


func _blocked_above() -> bool:
	var h: float = _shape.shape.height
	return test_move(global_transform, Vector3.UP * minf(TALL - h, 0.15))


func _find_target() -> void:
	target = null
	if held != null:
		return
	var from := camera.global_position
	var query := PhysicsRayQueryParameters3D.create(from, from + look_dir() * USE_RANGE, 1 | 4 | 8)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit and (hit.collider is Prop or hit.collider is Usable):
		target = hit.collider


# --- drawing -----------------------------------------------------------------

func _process(_dt: float) -> void:
	if is_local:
		rotation.y = look.x
		var smooth := _prev.lerp(global_position, Engine.get_physics_interpolation_fraction())
		camera.global_position = smooth + Vector3.UP * eye_height()
		camera.global_rotation = Vector3(look.y, look.x, 0)
		_find_target()
	else:
		var s := interp.sample()
		if not s.is_empty():
			global_position = s[0]
			rotation.y = s[1].x
			_head.rotation.x = s[1].y
			_set_height(s[1].z)
	_pose()
	var level := clampf(Voice.level_of(id) * 6.0, 0.0, 1.0)
	_mouth.scale = Vector3(0.1, 0.03 + level * 0.12, 0.06)
	_mouth.material_override.emission = Color.WHITE * level


# --- host checks -------------------------------------------------------------

## Host: is this move possible? Allows bursts after lag, but not extra speed.
func accept_move(pos: Vector3) -> bool:
	var t: float = Net.now()
	_budget = minf(_budget + (t - _checked_at) * SPRINT * 1.25, SPRINT * 1.5)
	_checked_at = t
	var d := pos - net_pos
	var cost := Vector2(d.x, d.z).length()
	if cost > _budget or d.y > 2.5:
		return false
	_budget -= cost
	net_pos = pos
	if pos.y < -20.0:
		Game.teleport.call_deferred(id, Game.world.spawn_point(slot))
	return true


func teleported(new_epoch: int, pos: Vector3) -> void:
	epoch = new_epoch
	net_pos = pos
	global_position = pos
	_prev = pos
	velocity = Vector3.ZERO
	interp.reset()
