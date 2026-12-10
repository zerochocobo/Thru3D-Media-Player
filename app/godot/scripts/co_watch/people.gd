extends RefCounted
## Who is in a co-watch room and how they move: names, colours, seats and the pose packets sent
## thirty times a second. No networking here, so all of it can be tested on its own.

const MAX_PEOPLE := 4
const NAME_LENGTH := 16
## One colour per person, in the order they came in; the host has the first.
const COLOURS: Array[Color] = [Color("4fa3ff"), Color("ff9d4f"), Color("6fd38a"), Color("d77bff")]
## Seats beside the host, alternating right and left: 1 right, 2 left, 3 second right.
const SEAT_ORDER: Array[int] = [0, 1, -1, 2]
## Cinema rows put people one seat apart; elsewhere a metre, so hands do not meet.
const CINEMA_PITCH := 0.6
const OPEN_PITCH := 1.0
## Another person's head closer than this to yours fades out.
const FADE_NEAR := 0.4

const POSE := 1
const POSE_BYTES := 4 + 3 * 7 * 4


## A name the viewer gave: control characters and outer spaces taken away, at most 16 characters.
## Empty when nothing usable is left.
static func clean_name(value: Variant) -> String:
	if not value is String:
		return ""
	var kept := ""
	for character in (value as String):
		var code := character.unicode_at(0)
		if code < 32 or (code >= 127 and code < 160) or code in [0x200B, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF]:
			continue
		kept += character
	return kept.strip_edges().left(NAME_LENGTH).strip_edges()


## The lowest seat nobody holds; -1 when the room is full. Seat 0 is the host's.
static func free_seat(taken: Array) -> int:
	for seat in MAX_PEOPLE:
		if not seat in taken:
			return seat
	return -1


## Where a seat is, in the host's frame: to the side, at the host's height, facing the same way.
static func seat_offset(seat: int, cinema: bool) -> Vector3:
	if seat < 0 or seat >= SEAT_ORDER.size():
		return Vector3.ZERO
	return Vector3(SEAT_ORDER[seat] * (CINEMA_PITCH if cinema else OPEN_PITCH), 0.0, 0.0)


## Where a guest stands: the host's place, moved sideways along the host's facing (yaw only).
static func seat_transform(host: Transform3D, seat: int, cinema: bool) -> Transform3D:
	var forward := -host.basis.z
	forward.y = 0.0
	var yaw := atan2(-forward.x, -forward.z) if forward.length_squared() > 0.0001 else 0.0
	var basis := Basis(Vector3.UP, yaw)
	return Transform3D(basis, host.origin + basis * seat_offset(seat, cinema))


## Head and both hands, in the scene's own frame. A hand that is not tracked is sent as missing.
static func pack_pose(sequence: int, head: Transform3D, left: Variant, right: Variant) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(POSE_BYTES)
	data.encode_u8(0, POSE)
	data.encode_u16(1, sequence & 0xFFFF)
	data.encode_u8(3, (1 if left is Transform3D else 0) | (2 if right is Transform3D else 0))
	var offset := 4
	for part: Variant in [head, left, right]:
		var transform: Transform3D = part if part is Transform3D else Transform3D()
		var rotation := transform.basis.orthonormalized().get_rotation_quaternion()
		for value in [transform.origin.x, transform.origin.y, transform.origin.z, rotation.x, rotation.y, rotation.z, rotation.w]:
			data.encode_float(offset, value)
			offset += 4
	return data


## {sequence, head, left, right} with a missing hand as null; empty for a damaged packet.
static func unpack_pose(data: PackedByteArray) -> Dictionary:
	if data.size() != POSE_BYTES or data.decode_u8(0) != POSE:
		return {}
	var parts: Array = []
	var offset := 4
	for index in 3:
		var values: Array[float] = []
		for value_index in 7:
			var value := data.decode_float(offset)
			offset += 4
			if is_nan(value) or is_inf(value) or absf(value) > 10000.0:
				return {}
			values.append(value)
		var rotation := Quaternion(values[3], values[4], values[5], values[6])
		if rotation.length_squared() < 0.5:
			return {}
		parts.append(Transform3D(Basis(rotation.normalized()), Vector3(values[0], values[1], values[2])))
	var hands := data.decode_u8(3)
	return {"sequence": data.decode_u16(1), "head": parts[0], "left": parts[1] if hands & 1 else null, "right": parts[2] if hands & 2 else null}


## True when a newer sequence number has come; it wraps after 65535.
static func newer(sequence: int, last: int) -> bool:
	return last < 0 or ((sequence - last) & 0xFFFF) in range(1, 0x8000)


## How visible another person's avatar is, by the distance from their head to yours.
static func fade(distance: float) -> float:
	return clampf((distance - FADE_NEAR * 0.5) / (FADE_NEAR * 0.5), 0.0, 1.0)
