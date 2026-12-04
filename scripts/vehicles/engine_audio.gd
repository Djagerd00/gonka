class_name EngineAudio
extends AudioStreamPlayer
## Procedural engine + tyre + nitro sound (GDD §11), no samples needed.
## A wavetable for one 4-stroke cycle is built from engine_sound_profile
## (cylinders, harmonics, lope) and played back at the cycle frequency rpm/120.
## Tyre squeal and nitro hiss are filtered noise mixed into the same stream.
## Cost: ~10 operations per sample at 11 kHz, so it is fine on mobile.

const MIX_RATE := 11025.0
const TABLE_SIZE := 1024
const NOISE_SIZE := 4096

var car: CarController

var _playback: AudioStreamGeneratorPlayback
var _table := PackedFloat32Array()
var _noise := PackedFloat32Array()
var _phase := 0.0
var _noise_idx := 0
var _rpm_s := 900.0
var _vol_s := 0.0
var _squeal_s := 0.0
var _nitro_s := 0.0
var _lp := 0.0
var _hp_prev := 0.0
var _volume := 1.0
var _cylinders := 4


func _ready() -> void:
	bus = &"Engine"
	if car == null:
		car = get_parent() as CarController
	var profile: Dictionary = {}
	if car != null and car.def != null:
		profile = car.def.engine_sound_profile
	_build_tables(profile)
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.12
	stream = gen
	volume_db = -6.0
	play()
	_playback = get_stream_playback() as AudioStreamGeneratorPlayback


func _build_tables(profile: Dictionary) -> void:
	_cylinders = maxi(1, int(profile.get("cylinders", 4)))
	_volume = float(profile.get("volume", 1.0))
	var harmonics: Array = profile.get("harmonics", [1.0, 0.5, 0.3])
	var lope: float = float(profile.get("lope", 0.1))
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	_table.resize(TABLE_SIZE)
	var peak := 0.0
	for i in TABLE_SIZE:
		var x := float(i) / float(TABLE_SIZE) # one 4-stroke cycle
		var s := 0.0
		for k in harmonics.size():
			var a: float = float(harmonics[k])
			s += a * sin(TAU * float(_cylinders * (k + 1)) * x)
		# Uneven firing: low orders give the "lope" / burble (strong for V8 profiles).
		s += lope * (sin(TAU * x) + 0.6 * sin(TAU * 2.0 * x + 1.3) + 0.4 * sin(TAU * 0.5 * float(_cylinders) * x))
		_table[i] = s
		peak = maxf(peak, absf(s))
	if peak > 0.0:
		for i in TABLE_SIZE:
			_table[i] = _table[i] / peak
	_noise.resize(NOISE_SIZE)
	for i in NOISE_SIZE:
		_noise[i] = rng.randf_range(-1.0, 1.0)


func _process(delta: float) -> void:
	if _playback == null or car == null:
		return
	var k := clampf(delta * 12.0, 0.0, 1.0)
	_rpm_s = lerpf(_rpm_s, car.rpm, k)
	var throttle := car.input.throttle if car.input != null else 0.0
	var target_vol := (0.28 + 0.4 * throttle + 0.25 * car.rpm_norm) * _volume
	_vol_s = lerpf(_vol_s, target_vol, k)
	_squeal_s = lerpf(_squeal_s, car.slip_amount if car.grounded_wheels > 0 else 0.0, k)
	_nitro_s = lerpf(_nitro_s, 1.0 if car.nitro_active else 0.0, k)
	_fill()


func _fill() -> void:
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return
	var buf := PackedVector2Array()
	buf.resize(frames)
	var cycle_hz := _rpm_s / 120.0
	var step := cycle_hz / MIX_RATE * float(TABLE_SIZE)
	var vol := _vol_s * 0.5
	var squeal := _squeal_s * 0.22
	var hiss := _nitro_s * 0.12
	var noise_amt := 0.05 + 0.05 * car.rpm_norm
	var phase := _phase
	var n_idx := _noise_idx
	var lp := _lp
	var hp_prev := _hp_prev
	for i in frames:
		phase += step
		if phase >= TABLE_SIZE:
			phase -= TABLE_SIZE
		var e := _table[int(phase)]
		var nz := _noise[n_idx]
		n_idx = (n_idx + 1) & (NOISE_SIZE - 1)
		lp += 0.25 * (nz - lp) # low-passed noise: combustion rumble + tyre roar
		var hp := nz - hp_prev # crude high-pass: hiss
		hp_prev = nz
		var s := e * vol * (1.0 + noise_amt * lp) + lp * squeal + hp * hiss
		buf[i] = Vector2(s, s)
	_phase = phase
	_noise_idx = n_idx
	_lp = lp
	_hp_prev = hp_prev
	_playback.push_buffer(buf)
