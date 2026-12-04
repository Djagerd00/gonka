class_name NetReader
extends RefCounted
## Bounds-checked little-endian reader. Never errors on short or garbage input:
## reads past the end return 0 / "" and set ok = false (the server must survive bad packets).

var data := PackedByteArray()
var pos := 0
var ok := true


func _init(p_data: PackedByteArray, start: int = 0) -> void:
	data = p_data
	pos = start


func remaining() -> int:
	return data.size() - pos


func _need(n: int) -> bool:
	if not ok or n < 0 or pos + n > data.size():
		ok = false
		return false
	return true


func u8() -> int:
	if not _need(1):
		return 0
	var v := data.decode_u8(pos)
	pos += 1
	return v


func i8() -> int:
	if not _need(1):
		return 0
	var v := data.decode_s8(pos)
	pos += 1
	return v


func u16() -> int:
	if not _need(2):
		return 0
	var v := data.decode_u16(pos)
	pos += 2
	return v


func i16() -> int:
	if not _need(2):
		return 0
	var v := data.decode_s16(pos)
	pos += 2
	return v


func u32() -> int:
	if not _need(4):
		return 0
	var v := data.decode_u32(pos)
	pos += 4
	return v


func str8() -> String:
	var n := u8()
	if not _need(n):
		return ""
	var s := data.slice(pos, pos + n).get_string_from_utf8()
	pos += n
	return s
