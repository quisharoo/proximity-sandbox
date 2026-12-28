class_name Usable
extends AnimatableBody3D
## A door or button. Press E on it; the host flips `on` for everyone.

signal used(by_peer: int)            # host only

var prompt := "Use"
var on := false
var open_angle := 0.0                # doors swing this far when on
var _tween: Tween
var _shut := 0.0


func _ready() -> void:
	collision_layer = 8
	collision_mask = 0
	sync_to_physics = false
	_shut = rotation.y
	Game.usables[String(name)] = self


## Where the host measures reach from (a door's origin is its hinge).
func reach_point() -> Vector3:
	return to_global(get_meta("reach", Vector3.ZERO))


func apply(value: bool) -> void:
	on = value
	if open_angle != 0.0:
		if _tween:
			_tween.kill()
		_tween = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
		_tween.tween_property(self, "rotation:y", _shut + (open_angle if on else 0.0), 0.35)
