class_name Interp
## Plays network updates back slightly in the past so motion stays smooth.

const DELAY := 0.1

var _samples: Array = []             # [time, position, rotation]
var _offset := INF                   # sender clock minus ours


func reset() -> void:
	_samples.clear()


func push(t: float, pos: Vector3, rot: Variant) -> void:
	var offset: float = t - Net.now()
	# Follow the fastest packets; drift down slowly if the route gets slower.
	_offset = offset if _offset == INF else maxf(offset, _offset - 0.0005)
	if absf(offset - _offset) > 1.0:
		_offset = offset
	if not _samples.is_empty():
		var last: Array = _samples[-1]
		if t <= last[0]:
			return
		if t - last[0] > 0.12:       # it was resting; don't smear the start
			_samples.append([t - 0.034, last[1], last[2]])
	_samples.append([t, pos, rot])
	if _samples.size() > 40:
		_samples.pop_front()


## Returns [position, rotation], or [] when there is nothing yet.
func sample() -> Array:
	if _samples.is_empty():
		return []
	var t: float = Net.now() + _offset - DELAY
	while _samples.size() > 2 and _samples[1][0] <= t:
		_samples.pop_front()
	var a: Array = _samples[0]
	if _samples.size() == 1 or t <= a[0]:
		return [a[1], a[2]]
	var b: Array = _samples[1]
	var w := clampf((t - a[0]) / (b[0] - a[0]), 0.0, 1.0)
	return [a[1].lerp(b[1], w), _mix(a[2], b[2], w)]


## Quaternion for props; Vector3(yaw, pitch, crouch) for players.
static func _mix(a: Variant, b: Variant, w: float) -> Variant:
	if a is Quaternion:
		return a.slerp(b, w)
	return Vector3(lerp_angle(a.x, b.x, w), lerpf(a.y, b.y, w), lerpf(a.z, b.z, w))
