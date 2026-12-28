class_name Prop
extends RigidBody3D
## Something you can carry. Simulated by the host, played back by clients.

const KINDS := {
	"ball": {"mass": 0.8, "radius": 0.2, "bounce": 0.65, "color": Color("f25f3a")},
	"crate": {"mass": 4.0, "radius": 0.28, "bounce": 0.05, "color": Color("b98a56")},
}

var id := 0
var kind := "ball"
var radius := 0.2
var holder := 0                      # peer id, 0 when loose
var released_at := -INF
var interp := Interp.new()

var _carrier: Player
var _col := CollisionShape3D.new()


func setup(prop_id: int, prop_kind: String, pos: Vector3) -> void:
	id = prop_id
	kind = prop_kind
	position = pos
	name = "Prop%d" % id


func _ready() -> void:
	var k: Dictionary = KINDS[kind]
	radius = k.radius
	mass = k.mass
	collision_layer = 4
	collision_mask = 1 | 2 | 4 | 8
	continuous_cd = true
	angular_damp = 1.5
	linear_damp = 0.25               # so balls come to rest
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.bounce = k.bounce
	var mesh: PrimitiveMesh
	if kind == "ball":
		_col.shape = SphereShape3D.new()
		_col.shape.radius = radius
		mesh = SphereMesh.new()
		mesh.radius = radius
		mesh.height = radius * 2.0
	else:
		_col.shape = BoxShape3D.new()
		_col.shape.size = Vector3.ONE * radius * 2.0
		mesh = BoxMesh.new()
		mesh.size = Vector3.ONE * radius * 2.0
	add_child(_col)
	add_child(Player._mesh(mesh, k.color))
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = not Net.is_host()
	if Net.is_host():
		contact_monitor = true
		max_contacts_reported = 2
		body_entered.connect(func(_b):
			var hit := linear_velocity.length() * sqrt(mass)
			if hit > 2.0:
				Events.noise.emit(global_position, clampf(hit / 30.0, 0.0, 1.0), 0))


func hold(p: Player) -> void:
	holder = p.id
	_carrier = p
	p.held = self
	freeze = true
	_col.set_deferred("disabled", true)


func release(t: float, pos: Vector3, velocity: Vector3) -> void:
	if is_instance_valid(_carrier):
		_carrier.held = null
	_carrier = null
	holder = 0
	released_at = t
	_col.set_deferred("disabled", false)
	interp.reset()
	if Net.is_host():
		put(pos, velocity)
	else:
		interp.push(t, pos, quaternion)


## Host: place it and let physics take over.
func put(pos: Vector3, velocity: Vector3) -> void:
	freeze = false
	global_position = pos
	linear_velocity = velocity
	angular_velocity = Vector3.ZERO
	sleeping = false


func _process(dt: float) -> void:
	if holder != 0:
		if is_instance_valid(_carrier):
			var goal := _carrier.hold_point()
			global_position = goal if global_position.distance_to(goal) < 0.05 \
					else global_position.lerp(goal, 1.0 - exp(-25.0 * dt))
	elif not Net.is_host():
		var s := interp.sample()
		if not s.is_empty():
			global_position = s[0]
			quaternion = s[1]
