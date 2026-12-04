class_name VehicleDef
extends Resource
## Vehicle data (GDD §6.2). One .tres per car in res://resources/vehicles/.
## A new car = a new file; no code changes (GDD §0.3).
##
## Physics constants (engine power, drag) are NOT stored here: VehicleModel derives
## them from top_speed_kph and accel_0_100_s so the table in GDD §6.3 always holds
## (see docs/DECISIONS.md, 2026-12-04). engine_power is the 0..1000 display stat.

@export var id: String = ""
@export var display_name_key: String = ""
@export_enum("street", "sport", "super", "rally", "offroad", "muscle") var category: String = "street"
@export var price: int = 0
@export var unlock_level: int = 1

@export_group("Performance")
@export var mass_kg: float = 1200.0
@export var top_speed_kph: float = 160.0
@export var accel_0_100_s: float = 9.0
## Display-only stat (0..1000) for the garage bars.
@export var engine_power: float = 300.0
## Full-brake deceleration in g.
@export var brake_force: float = 1.0
@export_enum("FWD", "RWD", "AWD") var drive: String = "FWD"
## Gear ratios, first to last. Used for RPM/sound and gear display (arcade: no torque curve per gear).
@export var gear_ratios: PackedFloat32Array = PackedFloat32Array([3.4, 2.05, 1.4, 1.05, 0.86])
@export var idle_rpm: float = 900.0
@export var redline_rpm: float = 6500.0
## Nitro duration / recharge multiplier (Brawler SS = 1.2).
@export var nitro_efficiency: float = 1.0

@export_group("Handling")
@export var steering_max_deg: float = 35.0
## Multiplier of the steering ramp speed (1.0 = 0.15 s to full lock).
@export var steering_speed: float = 1.0
@export var grip_front: float = 1.0
@export var grip_rear: float = 1.05
## 0..1: how close to the centre of mass tyre forces act (less body roll) and how strong anti-roll is.
@export_range(0.0, 1.0) var stability: float = 0.7
## 0..1: spin protection (body-slip limit, traction control). Lower = driftier.
@export_range(0.0, 1.0) var drift_assist: float = 0.6
## 0..1: reduces grip loss on loose surfaces (used from M6).
@export_range(0.0, 1.0) var offroad_ability: float = 0.3

@export_group("Suspension")
## Natural frequency of the spring, Hz (mass-independent stiffness).
@export var suspension_stiffness: float = 1.8
## Damping ratio (0.2 bouncy .. 0.6 stiff).
@export var suspension_damping: float = 0.35
## Spring rest length / max travel, m.
@export var ride_height: float = 0.30
@export var wheel_radius: float = 0.30
@export var wheel_width: float = 0.20

@export_group("Geometry")
@export var wheelbase: float = 2.4
@export var track_width: float = 1.44
## Y of the suspension mount points in body space.
@export var mount_height: float = 0.0
## Body collision box.
@export var body_size: Vector3 = Vector3(1.62, 1.2, 3.6)
@export var body_center: Vector3 = Vector3(0.0, 0.25, 0.0)
@export var center_of_mass: Vector3 = Vector3(0.0, -0.2, -0.1)

@export_group("Visual")
## Procedural body style for tools/car_mesh_gen.gd: hatch | sedan | coupe | wedge | rally | jeep | pickup | muscle.
@export var mesh_style: String = "hatch"
## Optional CC0 model; when set it replaces the procedural body.
@export var mesh_scene: PackedScene
@export var wheel_scene: PackedScene
## Style overrides for the generator (length, width, roof height ...).
@export var body_shape: Dictionary = {}
## Default paint (slot 0) and trim (slot 1).
@export var color_slots: PackedColorArray = PackedColorArray([Color(0.95, 0.45, 0.2), Color(0.12, 0.12, 0.14)])

@export_group("Audio")
## cylinders, harmonics[], lope, noise, volume — see scripts/vehicles/engine_audio.gd.
@export var engine_sound_profile: Dictionary = {
	"cylinders": 4, "harmonics": [1.0, 0.5, 0.3, 0.18], "lope": 0.1, "noise": 0.06, "volume": 1.0,
}


func validate() -> PackedStringArray:
	var problems := PackedStringArray()
	if id == "":
		problems.append("id is empty")
	if mass_kg <= 0.0:
		problems.append("mass_kg must be > 0")
	if top_speed_kph < 60.0:
		problems.append("top_speed_kph too low")
	if accel_0_100_s <= 0.5:
		problems.append("accel_0_100_s too low")
	if gear_ratios.size() < 2:
		problems.append("need at least 2 gears")
	if wheel_radius <= 0.05 or ride_height <= 0.05:
		problems.append("wheel_radius / ride_height too small")
	if not ["FWD", "RWD", "AWD"].has(drive):
		problems.append("drive must be FWD|RWD|AWD")
	return problems
