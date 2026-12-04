class_name PlayoutClock
extends RefCounted
## Maps local time to the server time we can render (jitter buffer, GDD §13.4).
## offset = max over the last 2 s of (server_time - local_arrival_time): the
## path of the fastest packets. Render time = local + offset - 100 ms, so packets
## delayed by jitter still arrive before they are needed. When the best path gets
## slower the offset drifts down by at most 2 ms per snapshot (no visible jumps).

const WINDOW_MS := 2000.0
const DECAY_PER_SAMPLE_MS := 2.0

var offset := 0.0
var has_offset := false
# Parallel arrays of 64-bit floats (Vector2 is 32-bit: server ms would lose precision).
var _local: Array[float] = []
var _offsets: Array[float] = []


func observe(server_ms: float, local_ms: float) -> void:
	var o := server_ms - local_ms
	_local.append(local_ms)
	_offsets.append(o)
	while not _local.is_empty() and local_ms - _local[0] > WINDOW_MS:
		_local.pop_front()
		_offsets.pop_front()
	var best := -INF
	for v in _offsets:
		best = maxf(best, v)
	if not has_offset or best > offset:
		offset = best
		has_offset = true
	else:
		offset = maxf(best, offset - DECAY_PER_SAMPLE_MS)


func reset() -> void:
	_local.clear()
	_offsets.clear()
	has_offset = false
	offset = 0.0


func server_now(local_ms: float) -> float:
	return local_ms + offset


func render_time(local_ms: float, delay_ms: float = NetProtocol.INTERP_DELAY_MS) -> float:
	return local_ms + offset - delay_ms
