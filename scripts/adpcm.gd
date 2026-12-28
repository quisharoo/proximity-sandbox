class_name Adpcm
## IMA ADPCM: 4 bits per sample. Each packet starts with the decoder state, so
## a lost packet never corrupts the next one.

const STEPS: PackedInt32Array = [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31,
	34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209,
	230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060,
	1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026,
	4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899,
	15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767]
const SHIFT: PackedInt32Array = [-1, -1, -1, -1, 2, 4, 6, 8]

var _pred := 0
var _index := 0


func encode(samples: PackedFloat32Array) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(3 + samples.size() / 2)
	data.encode_s16(0, _pred)
	data[2] = _index
	for i in samples.size():
		var step := STEPS[_index]
		var diff := int(clampf(samples[i], -1.0, 1.0) * 32767.0) - _pred
		var code := 0
		if diff < 0:
			code = 8
			diff = -diff
		var delta := step >> 3
		if diff >= step:
			code |= 4
			diff -= step
			delta += step
		if diff >= step >> 1:
			code |= 2
			diff -= step >> 1
			delta += step >> 1
		if diff >= step >> 2:
			code |= 1
			delta += step >> 2
		_pred = clampi(_pred - delta if code & 8 else _pred + delta, -32768, 32767)
		_index = clampi(_index + SHIFT[code & 7], 0, 88)
		data[3 + (i >> 1)] |= code << (4 * (i & 1))
	return data


static func decode(data: PackedByteArray) -> PackedFloat32Array:
	var n := (data.size() - 3) * 2
	var samples := PackedFloat32Array()
	samples.resize(n)
	var pred := data.decode_s16(0)
	var index := clampi(data[2], 0, 88)
	for i in n:
		var code := (data[3 + (i >> 1)] >> (4 * (i & 1))) & 15
		var step := STEPS[index]
		var delta := step >> 3
		if code & 4: delta += step
		if code & 2: delta += step >> 1
		if code & 1: delta += step >> 2
		pred = clampi(pred - delta if code & 8 else pred + delta, -32768, 32767)
		index = clampi(index + SHIFT[code & 7], 0, 88)
		samples[i] = pred / 32768.0
	return samples
