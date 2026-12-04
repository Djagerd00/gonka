class_name CarFactory
extends RefCounted
## Assembles a drivable car from a VehicleDef: body collider, procedural (or CC0)
## mesh, 4 wheels in the order FL, FR, RL, RR, input node and optional engine audio.


## opts: {"paint": Color, "rims": int, "tuning": Dictionary, "audio": bool, "input_source": CarInput.Source}
static func create(def: VehicleDef, opts: Dictionary = {}) -> CarController:
	var problems := def.validate()
	if not problems.is_empty():
		Log.error("car", "VehicleDef %s invalid: %s" % [def.id, ", ".join(problems)])
	var car := CarController.new()
	car.name = "Car_%s" % def.id
	car.def = def
	var tuning: Dictionary = opts.get("tuning", {})
	car.tuning = tuning

	var cs := CollisionShape3D.new()
	cs.name = "Collider"
	var box := BoxShape3D.new()
	box.size = def.body_size
	cs.shape = box
	cs.position = def.body_center
	car.add_child(cs)

	var default_paint := def.color_slots[0] if def.color_slots.size() > 0 else Color.WHITE
	var paint: Color = opts.get("paint", default_paint)
	var trim := def.color_slots[1] if def.color_slots.size() > 1 else CarMeshGen.TRIM
	var body: Node3D
	if def.mesh_scene != null:
		body = def.mesh_scene.instantiate() as Node3D
	else:
		body = CarMeshGen.build_body(def, paint, trim)
	body.name = "Body"
	car.add_child(body)
	var fit: Dictionary = opts.get("fit", {})
	if not fit.is_empty() and def.mesh_scene == null:
		body.add_child(CarCosmetics.build(def, fit, paint))

	var wheel_mesh := CarMeshGen.wheel_mesh(def.wheel_radius, def.wheel_width, int(opts.get("rims", 0)))
	var hz := def.wheelbase * 0.5
	var hx := def.track_width * 0.5
	var wheel_names: Array[String] = ["WheelFL", "WheelFR", "WheelRL", "WheelRR"]
	for i in 4:
		var front := i < 2
		var side := -1 if i % 2 == 0 else 1
		var w := CarWheel.new()
		w.name = wheel_names[i]
		w.position = Vector3(float(side) * hx, def.mount_height, -hz if front else hz)
		var driven := def.drive == "AWD" or (def.drive == "FWD" and front) or (def.drive == "RWD" and not front)
		var visual: Node3D
		if def.wheel_scene != null:
			visual = def.wheel_scene.instantiate() as Node3D
		else:
			var mi := MeshInstance3D.new()
			mi.mesh = wheel_mesh
			visual = mi
		w.setup(front, side, driven, def.wheel_radius, def.ride_height, visual)
		car.add_child(w)

	var input := CarInput.new()
	input.name = "Input"
	input.source = int(opts.get("input_source", CarInput.Source.PLAYER))
	car.add_child(input)

	if bool(opts.get("audio", false)):
		var audio := EngineAudio.new()
		audio.name = "EngineAudio"
		car.add_child(audio)
	return car
