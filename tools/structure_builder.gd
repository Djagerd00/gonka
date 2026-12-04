class_name StructureBuilder
extends RefCounted
## Bridges and tunnels on a road (GDD §5.1 "сборные сегменты"), built along the road
## samples flagged by RoadBuilder: a bridge gets railings and pillars (and the terrain is
## not pressed up under it); a tunnel is a gallery — walls, a roof and portals — through
## a cutting in the hill (a height-field terrain cannot have holes, DECISIONS №43).
## Railings and walls collide; the roof is visual only.

const CONCRETE := Color(0.62, 0.6, 0.57)
const CONCRETE_DARK := Color(0.45, 0.44, 0.42)
const RAIL := Color(0.8, 0.82, 0.84)
const TUNNEL_H := 6.2
const WALL_T := 0.6
const PILLAR_EVERY := 24.0
const PILLAR_DEPTH := 22.0


static func build(road: RoadBuilder.Road, body: StaticBody3D) -> void:
	var solid := SurfaceTool.new()
	solid.begin(Mesh.PRIMITIVE_TRIANGLES)
	var visual := SurfaceTool.new()
	visual.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := road.samples.size()
	var pairs := n if road.closed else n - 1
	var hw := road.half_width + RoadBuilder.SHOULDER
	var last_pillar := -INF
	var prev_kind := ""
	for i in pairs:
		var a := road.samples[i]
		var b := road.samples[(i + 1) % n]
		var kind := a.structure if a.structure == b.structure else ""
		if kind == "bridge":
			for side: float in [-1.0, 1.0]:
				var ao := a.pos + a.right * (hw + 0.1) * side
				var bo := b.pos + b.right * (hw + 0.1) * side
				_slab(solid, ao + Vector3.UP * 0.5, bo + Vector3.UP * 0.5, a.right * side, 0.25, 1.0, RAIL)
			if a.dist - last_pillar >= PILLAR_EVERY:
				last_pillar = a.dist
				MeshKit.box(visual, a.pos + Vector3(0.0, -PILLAR_DEPTH * 0.5 - 1.0, 0.0), Vector3(2.0, PILLAR_DEPTH, 2.0), CONCRETE_DARK)
			# deck underside
			MeshKit.quad(visual, b.pos - b.right * hw + Vector3.DOWN * 1.2, b.pos + b.right * hw + Vector3.DOWN * 1.2,
				a.pos + a.right * hw + Vector3.DOWN * 1.2, a.pos - a.right * hw + Vector3.DOWN * 1.2, CONCRETE_DARK, Vector3.DOWN)
		elif kind == "tunnel":
			for side: float in [-1.0, 1.0]:
				var ao := a.pos + a.right * (hw + 0.6) * side
				var bo := b.pos + b.right * (hw + 0.6) * side
				_slab(solid, ao + Vector3.UP * (TUNNEL_H * 0.5 - 0.5), bo + Vector3.UP * (TUNNEL_H * 0.5 - 0.5),
					a.right * side, WALL_T, TUNNEL_H + 1.0, CONCRETE)
			var ra := a.pos + Vector3.UP * TUNNEL_H
			var rb := b.pos + Vector3.UP * TUNNEL_H
			var w := hw + 0.6 + WALL_T
			MeshKit.quad(visual, ra - a.right * w, rb - b.right * w, rb + b.right * w, ra + a.right * w, CONCRETE_DARK, Vector3.DOWN)
			MeshKit.quad(visual, ra + a.right * w + Vector3.UP * 0.8, rb + b.right * w + Vector3.UP * 0.8,
				rb - b.right * w + Vector3.UP * 0.8, ra - a.right * w + Vector3.UP * 0.8, CONCRETE, Vector3.UP)
		if kind != prev_kind and (kind == "tunnel" or prev_kind == "tunnel"):
			_portal(solid, a, hw)
		prev_kind = kind
	for pair in [[solid, true], [visual, false]]:
		var st: SurfaceTool = pair[0]
		var mesh := ArrayMesh.new()
		MeshKit.commit(st, mesh, MeshKit.material(Color.WHITE, true, 0.9))
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Structures" + ("Solid" if bool(pair[1]) else "")
		mi.mesh = mesh
		body.add_child(mi)
		if bool(pair[1]):
			var shape := mesh.create_trimesh_shape()
			shape.backface_collision = true
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)


## A wall segment between centre points pa and pb (outward normal `out`), thickness t, height h.
static func _slab(st: SurfaceTool, pa: Vector3, pb: Vector3, out: Vector3, t: float, h: float, color: Color) -> void:
	var o := out.normalized() * (t * 0.5)
	var up := Vector3.UP * (h * 0.5)
	var ai := pa - o
	var bi := pb - o
	var ao := pa + o
	var bo := pb + o
	MeshKit.quad(st, ai - up, bi - up, bi + up, ai + up, color, -out)
	MeshKit.quad(st, ao + up, bo + up, bo - up, ao - up, color, out)
	MeshKit.quad(st, ai + up, bi + up, bo + up, ao + up, color, Vector3.UP)


## Portal frame across the road at a tunnel end (above the clearance, so cars pass).
static func _portal(st: SurfaceTool, s: RoadBuilder.RoadSample, hw: float) -> void:
	var w := (hw + 0.6 + WALL_T + 1.2) * 2.0
	var c := s.pos + Vector3.UP * (TUNNEL_H + 1.2)
	var basis := Basis.looking_at(Vector3(s.tangent.x, 0.0, s.tangent.z).normalized(), Vector3.UP)
	var half := Vector3(w * 0.5, 1.6, 0.6)
	var corners := []
	for k in 8:
		var v := Vector3(half.x * (1 if k & 1 else -1), half.y * (1 if k & 2 else -1), half.z * (1 if k & 4 else -1))
		corners.append(c + basis * v)
	MeshKit.quad(st, corners[0], corners[1], corners[3], corners[2], CONCRETE, -basis.z)
	MeshKit.quad(st, corners[4], corners[6], corners[7], corners[5], CONCRETE, basis.z)
	MeshKit.quad(st, corners[2], corners[3], corners[7], corners[6], CONCRETE, Vector3.UP)
	MeshKit.quad(st, corners[0], corners[4], corners[5], corners[1], CONCRETE_DARK, Vector3.DOWN)
