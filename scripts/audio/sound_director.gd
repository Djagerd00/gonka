class_name SoundDirector
extends Node
## World sound (GDD §11): background music (bus Music), zone ambience that cross-fades
## when the car crosses into another zone (bus Ambient), and mission / achievement cues
## (bus SFX). Music and ambience are rendered by Synth on a worker thread on first use,
## so loading the world never waits for them.

const FADE_S := 2.5
const SFX_POOL := 4

var car: Node3D
var net: NetClient
var zones: Array = [] # [{"id", "x"}] sorted by x; west of the first is "coastal"
var _music: AudioStreamPlayer
var _amb: Array[AudioStreamPlayer] = []
var _amb_zone := ["", ""]
var _active := 0
var _sfx: Array[AudioStreamPlayer] = []
var _next_sfx := 0
var _pending := {} # stream id -> task id
var _ready_streams := {} # stream id -> AudioStreamWAV
var _last_countdown := -1


func setup(p_car: Node3D, p_net: NetClient, terrain: Dictionary) -> void:
	car = p_car
	net = p_net
	zones = terrain.get("zones", [])
	if net != null:
		net.mission_event.connect(_on_mission_event)
		net.results_received.connect(_on_results)
	Events.achievement_unlocked.connect(func(_id: String) -> void: play("sfx_achievement"))


func _ready() -> void:
	_music = AudioStreamPlayer.new()
	_music.bus = &"Music"
	_music.volume_db = -6.0
	add_child(_music)
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.bus = &"Ambient"
		p.volume_db = -80.0
		add_child(p)
		_amb.append(p)
	for i in SFX_POOL:
		var p := AudioStreamPlayer.new()
		p.bus = &"SFX"
		add_child(p)
		_sfx.append(p)
	_request("music")


## Zone id at world x (GDD §5: zones follow each other west to east).
func zone_at(x: float) -> String:
	var id := "coastal"
	for z: Dictionary in zones:
		if x >= float(z["x"]):
			id = String(z["id"])
	return id


func play(id: String) -> void:
	var p := _sfx[_next_sfx]
	_next_sfx = (_next_sfx + 1) % _sfx.size()
	p.stream = Synth.get_stream(id)
	p.play()


func _process(delta: float) -> void:
	_poll_tasks()
	if _music.stream == null and _ready_streams.has("music"):
		_music.stream = _ready_streams["music"]
		_music.play()
	if car == null or not is_instance_valid(car):
		return
	var want := "amb_" + zone_at(car.global_position.x)
	if _amb_zone[_active] != want:
		if _ready_streams.has(want):
			_active = 1 - _active
			_amb_zone[_active] = want
			_amb[_active].stream = _ready_streams[want]
			_amb[_active].volume_db = -40.0
			_amb[_active].play()
		else:
			_request(want)
	for i in 2:
		var target := -8.0 if i == _active and _amb_zone[i] != "" else -60.0
		var p := _amb[i]
		p.volume_db = move_toward(p.volume_db, target, delta * 40.0 / FADE_S)
		if i != _active and p.playing and p.volume_db <= -59.0:
			p.stop()
	_countdown_beeps()


func _countdown_beeps() -> void:
	if net == null or net.mission_phase() != Mission.Phase.COUNTDOWN or not net.in_mission_team():
		_last_countdown = -1
		return
	var sec := ceili(float(net.mission_countdown_ms()) / 1000.0)
	if sec != _last_countdown and sec > 0 and sec <= 3:
		play("sfx_beep")
	_last_countdown = sec


func _on_mission_event(kind: int, slot: int, _cp: int, _ms: int) -> void:
	var mine := slot == net.slot or slot == 255
	match kind:
		Mission.Ev.GO:
			play("sfx_go")
		Mission.Ev.CHECKPOINT, Mission.Ev.PAIRED, Mission.Ev.LAP:
			if mine:
				play("sfx_checkpoint")
		Mission.Ev.FINISHED, Mission.Ev.RECORD:
			if mine:
				play("sfx_finish")
		Mission.Ev.CHASE:
			play("sfx_beep")
		Mission.Ev.REJECTED, Mission.Ev.CARGO_BROKEN, Mission.Ev.TOW_BROKEN, Mission.Ev.ABORTED, Mission.Ev.CAUGHT:
			if mine:
				play("sfx_fail")


func _on_results(r: Dictionary) -> void:
	play("sfx_finish" if int(r.get("outcome", 0)) == Mission.Outcome.SUCCESS else "sfx_fail")


## Long streams are rendered on a worker thread (first launch only, then cached on disk).
func _request(id: String) -> void:
	if _pending.has(id) or _ready_streams.has(id):
		return
	_pending[id] = WorkerThreadPool.add_task(func() -> void: Synth.get_stream(id))


func _poll_tasks() -> void:
	for id: String in _pending.keys():
		var task: int = _pending[id]
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			_pending.erase(id)
			_ready_streams[id] = Synth.get_stream(id)


func _exit_tree() -> void:
	for id: String in _pending:
		WorkerThreadPool.wait_for_task_completion(_pending[id])
	_pending.clear()
