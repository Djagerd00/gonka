class_name NetWriter
extends RefCounted
## Little-endian binary writer for network messages (GDD §3 "Пакеты данных").

var _buf := StreamPeerBuffer.new()


func _init() -> void:
	_buf.big_endian = false


func u8(v: int) -> NetWriter:
	_buf.put_u8(v & 0xFF)
	return self


func i8(v: int) -> NetWriter:
	_buf.put_8(clampi(v, -128, 127))
	return self


func u16(v: int) -> NetWriter:
	_buf.put_u16(v & 0xFFFF)
	return self


func i16(v: int) -> NetWriter:
	_buf.put_16(clampi(v, -32768, 32767))
	return self


func u32(v: int) -> NetWriter:
	_buf.put_u32(v & 0xFFFFFFFF)
	return self


## Short string: u8 byte length + UTF-8 (max 255 bytes).
func str8(s: String) -> NetWriter:
	var b := s.to_utf8_buffer()
	if b.size() > 255:
		b = b.slice(0, 255)
	_buf.put_u8(b.size())
	_buf.put_data(b)
	return self


func bytes() -> PackedByteArray:
	return _buf.data_array
