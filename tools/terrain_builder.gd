class_name TerrainBuilder
extends RefCounted
## Height-field terrain in 128 x 128 m chunks (GDD §5.1): noise + coast + border
## hills, pressed down under roads, flat-shaded low-poly with vertex colours.
## Each chunk = MeshInstance3D + trimesh collider (surface "grass").
##
## JSON "terrain": {"origin": [x0, z0], "size": [sx, sz], "chunk": 128, "step": 4,
##   "amp": 7, "seed": 1337, "frequency": 0.006, "sea_level": -2, "coast_z": 30,
##   "coast_width": 70, "border_height": 35, "border_width": 90, "road_blend": 14, "surface": "grass",
##   "bumps": [[x, z, radius, height], ...]  (hills, or dips with negative height),
##   "flats": [[x, z, radius], ...]  (level pads under places), "base_height": 1,
##   M6 region: "coast_end_x" (no sea east of it), "east_rise": [x0, x1, metres],
##   "snow_line" (metres; snow colour and "snow" surface above), "zones": [{"id", "x"}]}
## Big maps (M4): compute() caches the height field in user:// and the world builds the
## chunks around the car first, the rest a few per frame (streaming, GDD §5.1).

const CACHE_VERSION := 1

const SAND_WET := Color(0.78, 0.69, 0.5)
const SAND := Color(0.93, 0.84, 0.62)
const GRASS := Color(0.55, 0.68, 0.36)
const GRASS_DARK := Color(0.4, 0.57, 0.3)
const ROCK := Color(0.56, 0.52, 0.47)
const ROADSIDE := Color(0.74, 0.65, 0.47)
## Zone B/C palettes (GDD §5.2): forest emerald/ochre, mountain steel/white.
const FOREST_GRASS := Color(0.33, 0.55, 0.3)
const FOREST_DARK := Color(0.22, 0.42, 0.24)
const FOREST_SIDE := Color(0.6, 0.5, 0.3)
const MOUNTAIN_GRASS := Color(0.42, 0.55, 0.4)
const MOUNTAIN_ROCK := Color(0.5, 0.5, 0.55)
const SNOW := Color(0.93, 0.95, 0.98)

static var _shared_mat: StandardMaterial3D
## Set by build_chunk for _tri (zones and snow line of the current map).
static var _zone_x := [INF, INF]
static var _snow_line := INF


## Height lookup for prop placement and spawn checks (bilinear on the grid).
class Heightfield:
	var origin := Vector2.ZERO # x0, z0
	var step := 4.0
	var nx := 0
	var nz := 0
	var heights := PackedFloat32Array()
	var road_dist := PackedFloat32Array() # horizontal distance to nearest road sample

	func idx(ix: int, iz: int) -> int:
		return iz * nx + ix

	func get_height(x: float, z: float) -> float:
		var fx := clampf((x - origin.x) / step, 0.0, float(nx - 1) - 0.001)
		var fz := clampf((z - origin.y) / step, 0.0, float(nz - 1) - 0.001)
		var ix := int(fx)
		var iz := int(fz)
		var tx := fx - float(ix)
		var tz := fz - float(iz)
		var h00 := heights[idx(ix, iz)]
		var h10 := heights[idx(ix + 1, iz)]
		var h01 := heights[idx(ix, iz + 1)]
		var h11 := heights[idx(ix + 1, iz + 1)]
		return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)

	func get_road_distance(x: float, z: float) -> float:
		var ix := clampi(roundi((x - origin.x) / step), 0, nx - 1)
		var iz := clampi(roundi((z - origin.y) / step), 0, nz - 1)
		return road_dist[idx(ix, iz)]


## roads: Array of RoadBuilder.Road. Returns {"node": Node3D, "heightfield": Heightfield, "chunks": Array[MeshInstance3D]}.
static func build(params: Dictionary, roads: Array) -> Dictionary:
	var hf := compute(params, roads)
	var root := Node3D.new()
	root.name = "Terrain"
	var chunks: Array[MeshInstance3D] = []
	for key: Vector2i in chunk_keys(params, hf):
		var body := build_chunk(params, hf, key, roads)
		root.add_child(body)
		chunks.append(body.get_node("Mesh"))
	return {"node": root, "heightfield": hf, "chunks": chunks}


## Height field with roads pressed in; cached in user:// when `cache_key` is given.
static func compute(params: Dictionary, roads: Array, cache_key: String = "") -> Heightfield:
	var path := ""
	if cache_key != "":
		path = "user://terrain_%s.bin" % cache_key
		var cached := _load_cache(path)
		if cached != null:
			return cached
	var hf := _compute(params, roads)
	if path != "":
		_save_cache(path, hf)
	return hf


## Cache key from everything that shapes the terrain (params + road geometry).
static func cache_key_for(params: Dictionary, road_specs: Array) -> String:
	return ("%d|%s|%s" % [CACHE_VERSION, JSON.stringify(params), JSON.stringify(road_specs)]).md5_text()


## Chunk grid coordinates covering the height field.
static func chunk_keys(params: Dictionary, hf: Heightfield) -> Array[Vector2i]:
	var cells := maxi(1, int(float(params.get("chunk", 128)) / hf.step))
	var out: Array[Vector2i] = []
	for cz in ceili(float(hf.nz - 1) / float(cells)):
		for cx in ceili(float(hf.nx - 1) / float(cells)):
			out.append(Vector2i(cx, cz))
	return out


## World-space centre of a chunk (for streaming order).
static func chunk_center(params: Dictionary, hf: Heightfield, key: Vector2i) -> Vector3:
	var size := float(params.get("chunk", 128))
	return Vector3(hf.origin.x + (float(key.x) + 0.5) * size, 0.0, hf.origin.y + (float(key.y) + 0.5) * size)


static func build_chunk(params: Dictionary, hf: Heightfield, key: Vector2i, roads: Array) -> StaticBody3D:
	if _shared_mat == null:
		_shared_mat = MeshKit.material(Color.WHITE, true, 0.95)
	var cells := maxi(1, int(float(params.get("chunk", 128)) / hf.step))
	var road_hw := 4.5
	if not roads.is_empty():
		var r0: RoadBuilder.Road = roads[0]
		road_hw = r0.half_width
	var ix0 := key.x * cells
	var iz0 := key.y * cells
	var ix1 := mini(ix0 + cells, hf.nx - 1)
	var iz1 := mini(iz0 + cells, hf.nz - 1)
	_zone_x = [INF, INF]
	for zd: Dictionary in params.get("zones", []):
		_zone_x[0 if String(zd["id"]) == "forest" else 1] = float(zd["x"])
	_snow_line = float(params.get("snow_line", INF))
	var mesh := _chunk_mesh(hf, ix0, iz0, ix1, iz1, float(params.get("sea_level", -2.0)), road_hw, _shared_mat)
	var body := StaticBody3D.new()
	body.name = "Chunk_%d_%d" % [key.x, key.y]
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	var surface := String(params.get("surface", "grass"))
	var cx := hf.origin.x + (float(ix0 + ix1) * 0.5) * hf.step
	var cz := hf.origin.y + (float(iz0 + iz1) * 0.5) * hf.step
	if hf.get_height(cx, cz) > _snow_line:
		surface = "snow"
	body.set_meta("surface", surface)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	body.add_child(mi)
	var shape := mesh.create_trimesh_shape()
	shape.backface_collision = true
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	return body


static func _compute(params: Dictionary, roads: Array) -> Heightfield:
	var origin_arr: Array = params.get("origin", [-256, -256])
	var size_arr: Array = params.get("size", [512, 512])
	var step: float = float(params.get("step", 4))

	var hf := Heightfield.new()
	hf.origin = Vector2(float(origin_arr[0]), float(origin_arr[1]))
	hf.step = step
	hf.nx = int(float(size_arr[0]) / step) + 1
	hf.nz = int(float(size_arr[1]) / step) + 1
	hf.heights.resize(hf.nx * hf.nz)
	hf.road_dist.resize(hf.nx * hf.nz)
	hf.road_dist.fill(1.0e9)

	var noise := FastNoiseLite.new()
	noise.seed = int(params.get("seed", 1337))
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = float(params.get("frequency", 0.006))
	noise.fractal_octaves = 3

	var size := Vector2(float(size_arr[0]), float(size_arr[1]))
	for iz in hf.nz:
		for ix in hf.nx:
			var x := hf.origin.x + float(ix) * step
			var z := hf.origin.y + float(iz) * step
			hf.heights[hf.idx(ix, iz)] = _base_height(x, z, noise, params, hf.origin, size)

	_press_roads(hf, roads, float(params.get("road_blend", 14.0)))
	_flatten(hf, params.get("flats", []))
	return hf


static func _flatten(hf: Heightfield, flats: Array) -> void:
	for f: Array in flats:
		var cx := float(f[0])
		var cz := float(f[1])
		var r := float(f[2])
		var target := hf.get_height(cx, cz)
		var cells := ceili((r + 8.0) / hf.step)
		var gx := roundi((cx - hf.origin.x) / hf.step)
		var gz := roundi((cz - hf.origin.y) / hf.step)
		for iz in range(maxi(0, gz - cells), mini(hf.nz, gz + cells + 1)):
			for ix in range(maxi(0, gx - cells), mini(hf.nx, gx + cells + 1)):
				var d := Vector2(hf.origin.x + float(ix) * hf.step - cx, hf.origin.y + float(iz) * hf.step - cz).length()
				var t := smoothstep(r, r + 8.0, d)
				var i := hf.idx(ix, iz)
				hf.heights[i] = lerpf(target, hf.heights[i], t)


static func _save_cache(path: String, hf: Heightfield) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_32(hf.nx)
	f.store_32(hf.nz)
	f.store_float(hf.origin.x)
	f.store_float(hf.origin.y)
	f.store_float(hf.step)
	f.store_buffer(hf.heights.to_byte_array())
	f.store_buffer(hf.road_dist.to_byte_array())
	f.close()


static func _load_cache(path: String) -> Heightfield:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var hf := Heightfield.new()
	hf.nx = f.get_32()
	hf.nz = f.get_32()
	hf.origin = Vector2(f.get_float(), f.get_float())
	hf.step = f.get_float()
	var n := hf.nx * hf.nz
	hf.heights = f.get_buffer(n * 4).to_float32_array()
	hf.road_dist = f.get_buffer(n * 4).to_float32_array()
	f.close()
	if hf.heights.size() != n or hf.road_dist.size() != n:
		return null
	return hf


static func _base_height(x: float, z: float, noise: FastNoiseLite, p: Dictionary, origin: Vector2, size: Vector2) -> float:
	var amp: float = float(p.get("amp", 7.0))
	var sea_level: float = float(p.get("sea_level", -2.0))
	var coast_z: float = float(p.get("coast_z", 30.0))
	var coast_w: float = float(p.get("coast_width", 70.0))
	var border_h: float = float(p.get("border_height", 35.0))
	var border_w: float = float(p.get("border_width", 90.0))
	var h := noise.get_noise_2d(x, z) * amp + float(p.get("base_height", 1.0))
	# Coast: the land slopes into the sea toward +Z (south).
	var beach := smoothstep(coast_z, coast_z + coast_w, z)
	if p.has("coast_end_x"):
		beach *= 1.0 - smoothstep(float(p["coast_end_x"]), float(p["coast_end_x"]) + 260.0, x)
	h = lerpf(h, sea_level - 6.0, beach)
	# Hills along the north, west and east borders hide the edge of the world.
	var edge := minf(z - origin.y, minf(x - origin.x, origin.x + size.x - x))
	var frame := 1.0 - smoothstep(0.0, border_w, edge)
	h += frame * border_h * (1.0 - beach)
	if p.has("east_rise"):
		var er: Array = p["east_rise"]
		h += float(er[2]) * smoothstep(float(er[0]), float(er[1]), x)
	var bumps: Array = p.get("bumps", [])
	for b: Array in bumps:
		var d := Vector2(x - float(b[0]), z - float(b[1])).length()
		var r := float(b[2])
		if d < r:
			var k := 0.5 + 0.5 * cos(PI * d / r)
			h += float(b[3]) * k
	return h


static func _press_roads(hf: Heightfield, roads: Array, blend: float) -> void:
	var road_h := PackedFloat32Array()
	road_h.resize(hf.nx * hf.nz)
	var max_hw := 0.0
	for road_v in roads:
		var road: RoadBuilder.Road = road_v
		max_hw = maxf(max_hw, road.half_width)
		var reach := road.half_width + blend
		var cells := ceili(reach / hf.step) + 1
		for s in road.samples:
			if s.structure == "bridge":
				continue # the valley stays under the bridge
			var cx := roundi((s.pos.x - hf.origin.x) / hf.step)
			var cz := roundi((s.pos.z - hf.origin.y) / hf.step)
			for iz in range(maxi(0, cz - cells), mini(hf.nz, cz + cells + 1)):
				for ix in range(maxi(0, cx - cells), mini(hf.nx, cx + cells + 1)):
					var x := hf.origin.x + float(ix) * hf.step
					var z := hf.origin.y + float(iz) * hf.step
					var d := Vector2(x - s.pos.x, z - s.pos.z).length()
					var i := hf.idx(ix, iz)
					if d < hf.road_dist[i]:
						hf.road_dist[i] = d
						road_h[i] = s.pos.y
	if roads.is_empty():
		return
	var inner := max_hw + 1.5
	var outer := max_hw + blend
	for i in hf.heights.size():
		var d := hf.road_dist[i]
		if d >= outer:
			continue
		var t := smoothstep(inner, outer, d)
		hf.heights[i] = lerpf(road_h[i] - 0.35, hf.heights[i], t)


static func _chunk_mesh(hf: Heightfield, ix0: int, iz0: int, ix1: int, iz1: int, sea_level: float,
		road_hw: float, mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in range(iz0, iz1):
		for ix in range(ix0, ix1):
			var x0 := hf.origin.x + float(ix) * hf.step
			var z0 := hf.origin.y + float(iz) * hf.step
			var x1 := x0 + hf.step
			var z1 := z0 + hf.step
			var p00 := Vector3(x0, hf.heights[hf.idx(ix, iz)], z0)
			var p10 := Vector3(x1, hf.heights[hf.idx(ix + 1, iz)], z0)
			var p01 := Vector3(x0, hf.heights[hf.idx(ix, iz + 1)], z1)
			var p11 := Vector3(x1, hf.heights[hf.idx(ix + 1, iz + 1)], z1)
			var rd := minf(minf(hf.road_dist[hf.idx(ix, iz)], hf.road_dist[hf.idx(ix + 1, iz)]),
				minf(hf.road_dist[hf.idx(ix, iz + 1)], hf.road_dist[hf.idx(ix + 1, iz + 1)]))
			# Alternate the diagonal for a less regular low-poly look.
			if (ix + iz) % 2 == 0:
				_tri(st, p00, p10, p11, sea_level, rd, road_hw)
				_tri(st, p00, p11, p01, sea_level, rd, road_hw)
			else:
				_tri(st, p00, p10, p01, sea_level, rd, road_hw)
				_tri(st, p10, p11, p01, sea_level, rd, road_hw)
	var mesh := ArrayMesh.new()
	MeshKit.commit(st, mesh, mat)
	return mesh


## Triangle in clockwise order seen from above (normal points up).
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, sea_level: float, road_d: float, road_hw: float) -> void:
	var n := (c - a).cross(b - a).normalized()
	var h := (a.y + b.y + c.y) / 3.0
	var col := GRASS
	var cx := (a.x + b.x + c.x) / 3.0
	var zone := 2 if cx >= float(_zone_x[1]) else (1 if cx >= float(_zone_x[0]) else 0)
	if zone > 0:
		if h > _snow_line and n.y > 0.6:
			col = SNOW
		elif n.y < 0.72:
			col = MOUNTAIN_ROCK if zone == 2 else ROCK
		elif road_d < road_hw + 4.0:
			col = FOREST_SIDE
		else:
			var base := FOREST_GRASS if zone == 1 else MOUNTAIN_GRASS
			var dark := FOREST_DARK if zone == 1 else MOUNTAIN_GRASS.lerp(MOUNTAIN_ROCK, 0.45)
			var k0 := 15.0 if zone == 1 else 70.0
			col = base.lerp(dark, clampf((h - k0) / 60.0, 0.0, 1.0))
			var v2 := fposmod(a.x * 0.37 + a.z * 0.71, 1.0) * 0.06 - 0.03
			col = Color(col.r + v2, col.g + v2, col.b + v2 * 0.5)
		if h < sea_level + 0.6:
			col = SAND_WET
	elif h < sea_level + 0.6:
		col = SAND_WET
	elif h < sea_level + 2.6:
		col = SAND
	elif n.y < 0.78:
		col = ROCK
	elif road_d < road_hw + 4.0:
		col = ROADSIDE
	else:
		var k := clampf((h - 4.0) / 18.0, 0.0, 1.0)
		col = GRASS.lerp(GRASS_DARK, k)
		# cheap per-triangle variation
		var v := fposmod(a.x * 0.37 + a.z * 0.71, 1.0) * 0.06 - 0.03
		col = Color(col.r + v, col.g + v, col.b + v * 0.5)
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
