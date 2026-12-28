extends Node3D
## Grey-box test yard: an open field with voice distance markers, a house with
## a door, a ramp up to a roof, a crawl gap, and a button that fires an event.

var prop_spawns := [
	["ball", Vector3(0, 1, -4)], ["ball", Vector3(2, 1, -4)],
	["crate", Vector3(-3, 1, -5)], ["crate", Vector3(-3.7, 1, -5)], ["crate", Vector3(-3.3, 2, -5)],
	["ball", Vector3(12, 1, -12)],
]
var _materials := {}


func _ready() -> void:
	name = "World"
	_sky()
	_box(Vector3(0, -0.5, 0), Vector3(90, 1, 90), Color("7d8a74"))
	for s in [-1, 1]:
		_box(Vector3(45 * s, 1.5, 0), Vector3(1, 4, 90), Color("5d6570"))
		_box(Vector3(0, 1.5, 45 * s), Vector3(90, 4, 1), Color("5d6570"))
	_markers()
	_house(Vector3(12, 0, -12))
	# Ramp to a platform, with a crouch-height gap underneath.
	_box(Vector3(-12, 1.35, -14), Vector3(6, 0.3, 6), Color("8b8fa0"))
	for x in [-14.8, -9.2]:
		for z in [-16.8, -11.2]:
			_box(Vector3(x, 0.6, z), Vector3(0.4, 1.2, 0.4), Color("5d6570"))
	var ramp := _box(Vector3(-12, 0.63, -8.05), Vector3(3, 0.3, 6.5), Color("8b8fa0"))
	ramp.rotation.x = atan2(1.5, 6.0)
	_button()
	Events.fired.connect(_show_event)
	Game.begin(self)


func _exit_tree() -> void:
	Game.end()


func spawn_point(slot: int) -> Vector3:
	return Vector3(-2.25 + slot * 1.5, 0.05, 2)


func _sky() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	var sky := ProceduralSkyMaterial.new()
	sky.sky_top_color = Color("5f7fa8")
	sky.sky_horizon_color = Color("c9cfd2")
	sky.ground_horizon_color = Color("c9cfd2")
	env.sky.sky_material = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, 35, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	add_child(sun)


func _material(color: Color) -> StandardMaterial3D:
	if not _materials.has(color):
		var img := Image.create(64, 64, true, Image.FORMAT_RGB8)
		for y in 64:
			for x in 64:
				img.set_pixel(x, y, Color.WHITE if (x / 32 + y / 32) % 2 == 0 else Color(0.88, 0.88, 0.88))
		img.generate_mipmaps()
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.albedo_texture = ImageTexture.create_from_image(img)
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3.ONE * 0.5   # 1 m squares
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		m.roughness = 0.95
		_materials[color] = m
	return _materials[color]


func _box(pos: Vector3, size: Vector3, color: Color, body: CollisionObject3D = null) -> CollisionObject3D:
	var root := body if body else StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = size
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.mesh.size = size
	mesh.material_override = _material(color)
	if body:
		col.position = pos
		mesh.position = pos
	else:
		root.position = pos
	root.add_child(col)
	root.add_child(mesh)
	if not body:
		add_child(root)
	return root


func _markers() -> void:
	for d in [5, 10, 15, 20, 25]:
		_box(Vector3(-5, 1, 2 + d), Vector3(0.4, 2, 0.4), Color("d8c05a"))
		var l := Label3D.new()
		l.text = "%d m" % d
		l.font_size = 96
		l.outline_size = 16
		l.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		l.position = Vector3(-5, 2.5, 2 + d)
		add_child(l)


func _house(o: Vector3) -> void:
	var c := Color("a39a90")
	_box(o + Vector3(0, 3.1, 0), Vector3(8.3, 0.2, 8.3), c)          # roof
	_box(o + Vector3(0, 1.5, -4), Vector3(8, 3, 0.3), c)             # back
	_box(o + Vector3(-4, 1.5, 0), Vector3(0.3, 3, 8.3), c)
	_box(o + Vector3(4, 1.5, 0), Vector3(0.3, 3, 8.3), c)
	_box(o + Vector3(-2.3, 1.5, 4), Vector3(3.4, 3, 0.3), c)         # front, with doorway
	_box(o + Vector3(2.3, 1.5, 4), Vector3(3.4, 3, 0.3), c)
	_box(o + Vector3(0, 2.6, 4), Vector3(1.2, 0.8, 0.3), c)
	var lamp := OmniLight3D.new()
	lamp.position = o + Vector3(0, 2.6, 0)
	lamp.omni_range = 7.0
	lamp.light_color = Color("ffdfae")
	add_child(lamp)
	var door := Usable.new()
	door.name = "Door"
	door.prompt = "Open / close"
	door.open_angle = -PI * 0.55
	door.position = o + Vector3(-0.6, 0, 4)
	door.set_meta("reach", Vector3(0.6, 1.1, 0))
	_box(Vector3(0.6, 1.1, 0), Vector3(1.18, 2.18, 0.1), Color("6e4b32"), door)
	add_child(door)


func _button() -> void:
	_box(Vector3(5, 0.5, -3), Vector3(0.5, 1, 0.5), Color("5d6570"))
	var b := Usable.new()
	b.name = "Button"
	b.prompt = "Press (fires an event in 2 seconds)"
	b.position = Vector3(5, 1.05, -3)
	_box(Vector3.ZERO, Vector3(0.3, 0.12, 0.3), Color("c9362b"), b)
	add_child(b)
	b.used.connect(func(_by): Events.schedule(2.0, "flare", Vector3(5, 3, -8), {"color": Color("ff5a3c")}))


## Placeholder: any event shows as a labelled flash. Real encounters replace this.
func _show_event(event: String, at: Vector3, data: Dictionary) -> void:
	var color: Color = data.get("color", Color("7fd4ff"))
	var root := Node3D.new()
	root.position = at
	var light := OmniLight3D.new()
	light.light_color = color
	light.omni_range = 14.0
	light.light_energy = 6.0
	root.add_child(light)
	var orb := Player._mesh(SphereMesh.new(), color)
	orb.material_override.emission_enabled = true
	orb.material_override.emission = color
	root.add_child(orb)
	var label := Label3D.new()
	label.text = event
	label.font_size = 64
	label.outline_size = 14
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position.y = 1.0
	root.add_child(label)
	add_child(root)
	var tw := root.create_tween().set_parallel()
	tw.tween_property(light, "light_energy", 0.0, 1.8)
	tw.tween_property(orb, "scale", Vector3.ONE * 0.01, 1.8)
	tw.chain().tween_callback(root.queue_free)
