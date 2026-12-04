class_name Synth
extends RefCounted
## Procedural sounds without samples (GDD §11): background music loop, zone ambience and
## short UI / mission cues, rendered once into 16-bit PCM (AudioStreamWAV) and cached
## (memory; music and ambience also in user://audio_cache/ — rendering them takes a few
## seconds on a phone, so it runs on a worker thread the first time).

const RATE := 16000
const CACHE_DIR := "user://audio_cache"
const CACHE_VERSION := 1
const TABLE := 2048
const BPM := 96.0
## I - V - vi - IV in C (MIDI root notes), two bars each.
const CHORDS: Array = [[48, 52, 55, 60], [43, 47, 50, 55], [45, 48, 52, 57], [41, 45, 48, 53]]

static var _mem := {}
static var _sine := PackedFloat32Array()
static var _lock := Mutex.new() # get_stream runs on worker threads too


static func _table() -> PackedFloat32Array:
	if _sine.is_empty():
		_sine.resize(TABLE)
		for i in TABLE:
			_sine[i] = sin(TAU * float(i) / float(TABLE))
	return _sine


static func midi_hz(note: float) -> float:
	return 440.0 * pow(2.0, (note - 69.0) / 12.0)


## PCM float -1..1 -> looping/one-shot AudioStreamWAV.
static func to_stream(buf: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(buf.size() * 2)
	for i in buf.size():
		bytes.encode_s16(i * 2, clampi(roundi(buf[i] * 32767.0), -32768, 32767))
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = RATE
	s.stereo = false
	s.data = bytes
	if loop:
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		s.loop_end = buf.size()
	return s


## Cached stream by name: "music", "amb_coastal", "amb_forest", "amb_mountain",
## "sfx_checkpoint", "sfx_finish", "sfx_fail", "sfx_beep", "sfx_go", "sfx_achievement", "sfx_click".
static func get_stream(id: String, seconds_scale: float = 1.0) -> AudioStreamWAV:
	var key := "%s@%.2f" % [id, seconds_scale]
	_lock.lock()
	_table()
	var hit: AudioStreamWAV = _mem.get(key)
	_lock.unlock()
	if hit != null:
		return hit
	var long := id == "music" or id.begins_with("amb_")
	var path := "%s/%s_v%d_%d.pcm" % [CACHE_DIR, id, CACHE_VERSION, roundi(seconds_scale * 100.0)]
	var s: AudioStreamWAV
	if long and FileAccess.file_exists(path):
		s = AudioStreamWAV.new()
		s.format = AudioStreamWAV.FORMAT_16_BITS
		s.mix_rate = RATE
		s.data = FileAccess.get_file_as_bytes(path)
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_end = s.data.size() / 2
	else:
		s = to_stream(render(id, seconds_scale), long)
		if long:
			DirAccess.make_dir_recursive_absolute(CACHE_DIR)
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f != null:
				f.store_buffer(s.data)
	_lock.lock()
	_mem[key] = s
	_lock.unlock()
	return s


static func render(id: String, seconds_scale: float = 1.0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	match id:
		"music":
			out = music(seconds_scale)
		"amb_coastal":
			out = ambience(6.0 * seconds_scale, 0.5, 0.18, 0.0, 11)
		"amb_forest":
			out = ambience(6.0 * seconds_scale, 0.15, 0.3, 1.0, 22)
		"amb_mountain":
			out = ambience(6.0 * seconds_scale, 0.0, 0.55, 0.0, 33)
		"sfx_checkpoint":
			out = tones([[76.0, 0.0, 0.12], [83.0, 0.09, 0.22]], 0.35)
		"sfx_finish":
			out = tones([[72.0, 0.0, 0.18], [76.0, 0.12, 0.18], [79.0, 0.24, 0.18], [84.0, 0.36, 0.5]], 0.9)
		"sfx_fail":
			out = tones([[64.0, 0.0, 0.25], [60.0, 0.2, 0.25], [55.0, 0.4, 0.45]], 0.9)
		"sfx_beep":
			out = tones([[72.0, 0.0, 0.15]], 0.2)
		"sfx_go":
			out = tones([[84.0, 0.0, 0.4]], 0.45)
		"sfx_achievement":
			out = tones([[79.0, 0.0, 0.1], [84.0, 0.07, 0.1], [88.0, 0.14, 0.1], [91.0, 0.21, 0.45]], 0.7)
		"sfx_click":
			out = tones([[88.0, 0.0, 0.03]], 0.05)
		"sfx_hit":
			out = thud(0.35)
	return out


## A hit: low noise burst with a fast decay plus a short knock.
static func thud(total: float) -> PackedFloat32Array:
	var tab := _table()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var n := int(total * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	var ph := 0.0
	for i in n:
		var t := float(i) / float(RATE)
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.08
		ph += 70.0 * float(TABLE) / float(RATE)
		buf[i] = exp(-t * 14.0) * (2.2 * lp + 0.5 * tab[int(ph) & (TABLE - 1)])
	return buf


## Short bell-like notes: [[midi, start_s, length_s], ...] over `total` seconds.
static func tones(notes: Array, total: float) -> PackedFloat32Array:
	var tab := _table()
	var n := int(total * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for note: Array in notes:
		var hz := midi_hz(float(note[0]))
		var start := int(float(note[1]) * RATE)
		var length := int(float(note[2]) * RATE)
		var ph := 0.0
		var step := hz * float(TABLE) / float(RATE)
		for i in mini(length, n - start):
			var t := float(i) / float(RATE)
			var env := minf(1.0, t * 200.0) * exp(-t * 7.0 / maxf(float(note[2]), 0.05))
			var p := int(ph)
			buf[start + i] += env * 0.35 * (tab[p & (TABLE - 1)] + 0.3 * tab[(p * 2) & (TABLE - 1)])
			ph += step
	return buf


## 8 bars of a calm road-trip loop: soft pad, bass on the beat, arpeggio, light hats.
## seconds_scale < 1 renders fewer bars (tests).
static func music(seconds_scale: float = 1.0) -> PackedFloat32Array:
	var tab := _table()
	var beat := 60.0 / BPM
	var bars := maxi(1, roundi(8.0 * seconds_scale))
	var n := int(bars * 4.0 * beat * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 96
	var pad_ph := [0.0, 0.0, 0.0, 0.0]
	var bass_ph := 0.0
	var arp_ph := 0.0
	var spb := beat * RATE
	for i in n:
		var t := float(i) / float(RATE)
		var b := t / beat # beats
		var bar := int(b / 4.0)
		var chord: Array = CHORDS[(bar / 2) % CHORDS.size()]
		var s := 0.0
		# Pad: four chord notes, slow swell per two bars.
		var swell := 0.55 + 0.45 * sin(TAU * fmod(b, 8.0) / 8.0 - PI * 0.5)
		for k in 4:
			pad_ph[k] += midi_hz(float(chord[k]) + 12.0) * float(TABLE) / float(RATE)
			s += 0.05 * swell * tab[int(pad_ph[k]) & (TABLE - 1)]
		# Bass: root on every beat, plucked.
		var in_beat := fmod(b, 1.0)
		bass_ph += midi_hz(float(chord[0]) - 12.0) * float(TABLE) / float(RATE)
		var bp := int(bass_ph)
		s += 0.22 * exp(-in_beat * 3.5) * (tab[bp & (TABLE - 1)] + 0.25 * tab[(bp * 2) & (TABLE - 1)])
		# Arpeggio in eighths through the chord.
		var eighth := int(b * 2.0)
		var in_eighth := fmod(b * 2.0, 1.0)
		var arp_note := float(chord[(eighth * 3) % 4]) + 24.0
		arp_ph += midi_hz(arp_note) * float(TABLE) / float(RATE)
		s += 0.07 * exp(-in_eighth * 4.0) * tab[int(arp_ph) & (TABLE - 1)]
		# Hats on the off-beats.
		if in_beat > 0.5 and in_beat < 0.5 + 0.03 / beat:
			s += 0.04 * rng.randf_range(-1.0, 1.0) * (1.0 - (in_beat - 0.5) * beat / 0.03)
		buf[i] = s
	# Seamless loop: short crossfade of the tail into the head.
	var fade := int(0.05 * spb)
	for i in fade:
		var a := float(i) / float(fade)
		buf[i] = buf[i] * a + buf[n - fade + i] * (1.0 - a)
	buf.resize(n - fade) # the tail now lives in the head: loop end = n - fade
	return buf


## Looping ambience: `sea` swell (low noise with a 6 s cycle), `wind` (band noise with
## gusts), `birds` (short chirps). Noise is filtered with one-pole filters.
static func ambience(seconds: float, sea: float, wind: float, birds: float, seed: int) -> PackedFloat32Array:
	var tab := _table()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var n := int(seconds * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp_sea := 0.0
	var lp_w1 := 0.0
	var lp_w2 := 0.0
	var chirp_at := rng.randf_range(0.5, 2.0)
	var chirp_ph := 0.0
	for i in n:
		var t := float(i) / float(RATE)
		var x := rng.randf_range(-1.0, 1.0)
		lp_sea += (x - lp_sea) * 0.02
		lp_w1 += (x - lp_w1) * 0.12
		lp_w2 += (lp_w1 - lp_w2) * 0.12
		var gust := 0.6 + 0.4 * sin(TAU * t / seconds * 2.0) * sin(TAU * t / seconds * 3.0)
		var swell := 0.5 + 0.5 * sin(TAU * t / seconds)
		var s := sea * 2.2 * lp_sea * swell + wind * 1.4 * (lp_w1 - lp_w2) * gust
		if birds > 0.0 and t >= chirp_at:
			var ct := t - chirp_at
			if ct < 0.12:
				chirp_ph += (2600.0 + 1400.0 * sin(TAU * ct * 25.0)) * float(TABLE) / float(RATE)
				s += birds * 0.08 * sin(PI * ct / 0.12) * tab[int(chirp_ph) & (TABLE - 1)]
			else:
				chirp_at = t + rng.randf_range(0.4, 2.5)
		buf[i] = s
	var fade := int(0.3 * RATE)
	for i in fade:
		var a := float(i) / float(fade)
		buf[i] = buf[i] * a + buf[n - fade + i] * (1.0 - a)
	buf.resize(n - fade)
	return buf
