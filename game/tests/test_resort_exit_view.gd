# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Stepping out of a resort shows the player and the street. The camera backs
## up toward the building it just left, and is only stopped by collision; no
## drawn wall, window or canopy may end up between it and the player.
extends "res://tests/exploration/explore_session_case.gd"

const Access := preload("res://scripts/exploration/resorts/resort_entrance_access.gd")
const Layouts := preload("res://scripts/exploration/resorts/resort_interior_layouts.gd")
const ANCHOR := Vector2i(20,18)

func after_all() -> void:
	ExploreResortService.transition_seconds = .3

func test_nothing_drawn_stands_between_the_camera_and_the_player_outside() -> void:
	ExploreResortService.transition_seconds = 0.0
	var codes: Array = Layouts.BUILDINGS.keys()
	check_ge(codes.size(),15,"every venue is covered")
	for code: int in codes:
		await _leave_venue(code)

func _leave_venue(code: int) -> void:
	var label := str(Layouts.key_for_building(code))
	var value := flat_city()
	value.stamp_building(ANCHOR.x,ANCHOR.y,code)
	var size := Buildings.size(code)
	for x: int in range(16,30): value.building.put(x,ANCHOR.y+size.y,NetworkShapes.shape_id(NetworkShapes.Family.ROAD,10))
	if not _setup(value): return
	view.buildings.rebuild(city,view.catalog)
	if not await _enter(Vector3(ANCHOR.x+.5,GROUND,ANCHOR.y+size.y+.5)): return
	var walker: ExplorePedestrian = session.pedestrian
	walker.place(Transform3D(Basis.IDENTITY,Access.threshold(city,ANCHOR).origin+Vector3.UP*.002))
	await physics_frame
	check(session.request_interaction(),label+": the door opens")
	for i: int in 3: await physics_frame
	var service: ExploreResortService = session.resort_service
	check(service.is_inside(),label+": inside")
	if service.is_inside():
		walker.clear_support_frame()
		walker.place(service.world_for({"anchor":ANCHOR,"code":code,"key":Layouts.key_for_building(code)}).mat_transform())
		await physics_frame
		check(session.request_interaction(),label+": the door leads out")
	for i: int in 60: await physics_frame
	check(not service.is_inside(),label+": outside")
	check(session._valid_actor(walker,true),label+": on clear, supported ground")
	var eye: Vector3 = session.camera_rig.camera.global_position
	var hits: Array[String] = []
	for height: float in [.2,.5,.9]:
		hits.append_array(_drawn_between(eye,walker.global_position+Vector3.UP*ExploreActorProfile.WALK_HEIGHT*height))
	check(hits.is_empty(),label+": the player is in plain view, not behind "+str(hits))
	await after_each()

## Surfaces of the lot's drawn meshes that the segment crosses.
func _drawn_between(from: Vector3, to: Vector3) -> Array[String]:
	var found: Array[String] = []
	for lot: Node in view.buildings.get_children():
		for node: Node in lot.find_children("*","MeshInstance3D",true,false):
			var part := node as MeshInstance3D
			if part.mesh == null or part.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY: continue
			var inverse := part.global_transform.affine_inverse()
			var a := inverse*from
			var b := inverse*to
			for surface: int in part.mesh.get_surface_count():
				if part.mesh is ArrayMesh and (part.mesh as ArrayMesh).surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES: continue
				var arrays := part.mesh.surface_get_arrays(surface)
				var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(points.size()))
				for i: int in range(0,indices.size(),3):
					var hit: Variant = Geometry3D.segment_intersects_triangle(a,b,points[indices[i]],points[indices[i+1]],points[indices[i+2]])
					if hit == null: continue
					var material := part.mesh.surface_get_material(surface)
					found.append("%s at %.2f m" % [material.resource_name if material != null else "surface",(part.global_transform*(hit as Vector3)).distance_to(from)*16.0])
					break
	return found
