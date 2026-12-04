class_name NetCarState
extends RefCounted
## Car state on the wire (GDD §13.3), 19 bytes:
## chunk anchor 2×i8 (128 m) · pos 3×i16 (0.1 m, relative to the anchor) · yaw i16 ·
## pitch i8 · roll i8 · speed u8 (0..400 km/h) · steer i8 · flags u8 · seq u16 · ts u16.
## Yaw is i16 instead of the GDD's i8 (1.4° steps were visible on slow turns), see DECISIONS.md.

const SIZE := 19
const CHUNK := 128.0
const POS_STEP := 0.1
const MAX_SPEED_KMH := 400.0

var position := Vector3.ZERO
var yaw := 0.0 # radians, Godot convention: forward = (-sin yaw, 0, -cos yaw)
var pitch := 0.0
var roll := 0.0
var speed_kmh := 0.0 # magnitude; direction from the REVERSE flag
var steer := 0.0 # -1..1
var flags := 0 # NetProtocol.Flag bits
var seq := 0 # u16, sender's counter
var ts := 0 # u16, sender's clock in ms (mod 65536)


func write(w: NetWriter) -> void:
	var cx := clampi(floori(position.x / CHUNK), -128, 127)
	var cz := clampi(floori(position.z / CHUNK), -128, 127)
	w.i8(cx).i8(cz)
	w.i16(roundi((position.x - float(cx) * CHUNK) / POS_STEP))
	w.i16(roundi(position.y / POS_STEP))
	w.i16(roundi((position.z - float(cz) * CHUNK) / POS_STEP))
	w.i16(roundi(wrapf(yaw, -PI, PI) / PI * 32767.0))
	w.i8(roundi(clampf(pitch, -PI * 0.5, PI * 0.5) / (PI * 0.5) * 127.0))
	w.i8(roundi(wrapf(roll, -PI, PI) / PI * 127.0))
	w.u8(clampi(roundi(absf(speed_kmh) / MAX_SPEED_KMH * 255.0), 0, 255))
	w.i8(roundi(clampf(steer, -1.0, 1.0) * 127.0))
	w.u8(flags)
	w.u16(seq)
	w.u16(ts)


static func read(r: NetReader) -> NetCarState:
	var s := NetCarState.new()
	var cx := r.i8()
	var cz := r.i8()
	var lx := r.i16()
	var y := r.i16()
	var lz := r.i16()
	s.position = Vector3(float(cx) * CHUNK + float(lx) * POS_STEP, float(y) * POS_STEP, float(cz) * CHUNK + float(lz) * POS_STEP)
	s.yaw = float(r.i16()) / 32767.0 * PI
	s.pitch = float(r.i8()) / 127.0 * PI * 0.5
	s.roll = float(r.i8()) / 127.0 * PI
	s.speed_kmh = float(r.u8()) / 255.0 * MAX_SPEED_KMH
	s.steer = float(r.i8()) / 127.0
	s.flags = r.u8()
	s.seq = r.u16()
	s.ts = r.u16()
	return s


func has_flag(flag: int) -> bool:
	return (flags & flag) != 0


func forward() -> Vector3:
	return Vector3(-sin(yaw), 0.0, -cos(yaw))


func basis() -> Basis:
	return Basis.from_euler(Vector3(pitch, yaw, roll))


func set_from_transform(xf: Transform3D) -> void:
	position = xf.origin
	var e := xf.basis.orthonormalized().get_euler()
	pitch = e.x
	yaw = e.y
	roll = e.z


func copy() -> NetCarState:
	var s := NetCarState.new()
	s.position = position
	s.yaw = yaw
	s.pitch = pitch
	s.roll = roll
	s.speed_kmh = speed_kmh
	s.steer = steer
	s.flags = flags
	s.seq = seq
	s.ts = ts
	return s


## True if u16 sequence `a` is newer than `b` (wrap-around aware).
static func seq_newer(a: int, b: int) -> bool:
	var d := (a - b) & 0xFFFF
	return d != 0 and d < 0x8000
