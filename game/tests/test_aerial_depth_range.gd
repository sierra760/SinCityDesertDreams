# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## In a close aerial view the camera's depth range ends a little past the
## deepest visible ground. The last shadow cascade reaches the far plane on an
## orthographic camera, and with a distant plane it drew every shadow caster
## under a long box behind the view (five times the visible objects). A wide
## view keeps the distant plane, whose last cascade costs no fill.
extends "res://tests/exploration/async_test_case.gd"

func _sun(view: CityView3D) -> DirectionalLight3D:
	for child: Node in view.world.get_children():
		if child is DirectionalLight3D: return child
	return null


func test_depth_range_follows_the_visible_ground_in_close_views() -> void:
	var view := CityView3D.new()
	root.add_child(view)
	var sun := _sun(view)
	var close := 0
	var wide := 0
	for resolution: Vector2i in [Vector2i(1280, 720), Vector2i(2560, 1600), Vector2i(1200, 2000)]:
		view.viewport.size = resolution
		for rotation: int in 4:
			for target: Vector3 in [Vector3(64, 0, 64), Vector3(8, 6, 120), Vector3(128, 3, 0)]:
				for size: float in [400.0, 6.0, 20.0, 70.0, 180.0]:
					view.set_camera_state(target, rotation, size)
					var far := view.camera.far
					var third := view.camera.near + (far - view.camera.near) * sun.directional_shadow_split_3
					if view.close_view:
						close += 1
						check(far < 1024.0, "a close view's depth range ends near the visible ground")
						check(far - third <= 32.0, "its final cascade is a thin slab past the visible ground")
						check(far - third >= 8.0, "ground a little below sea level stays inside the depth range")
					else:
						wide += 1
						check_eq(far, 2048.0, "a wide view keeps the distant plane")
					# Every point of the map's ground that lands on screen, from sea level
					# down to eight levels below it and up to the highest ground, is drawn
					# and lies in the three cascades that follow the view.
					for corner: Vector2 in [Vector2(0, 0), Vector2(.5, 0), Vector2(1, 0), Vector2(0, .5), Vector2(1, 1), Vector2(.5, .5)]:
						var pixel := corner * Vector2(resolution)
						for level: float in [-8.0, 0.0, 12.0]:
							var hit: Variant = Plane(Vector3.UP, level).intersects_ray(view.camera.project_ray_origin(pixel), view.camera.project_ray_normal(pixel))
							if hit == null or hit.x < 0 or hit.x > City.WIDTH or hit.z < 0 or hit.z > City.HEIGHT: continue
							var depth: float = -view.camera.to_local(hit).z
							check(depth < far, "visible ground lies inside the depth range")
							check(depth > view.camera.near, "visible ground lies beyond the near plane")
							if level >= 0.0: check(depth < third, "and inside the cascades that follow the view")
	check(close > 20 and wide > 20, "both kinds of view were checked")
	view.free()


func test_the_shadow_cascades_stay_where_they_were() -> void:
	# The first three cascades are placed in the same world depths whichever
	# far plane is in use, so the picture does not depend on it.
	var view := CityView3D.new()
	root.add_child(view)
	var sun := _sun(view)
	view.viewport.size = Vector2i(1600, 1000)
	view.set_camera_state(Vector3(64, 0, 64), 0, 30.0)
	var wide_far := view.camera.far
	var wide := Vector3(sun.directional_shadow_split_1, sun.directional_shadow_split_2, sun.directional_shadow_split_3) * wide_far
	view.set_camera_state(Vector3(64, 0, 64), 0, 12.0)
	check(view.close_view)
	view.set_camera_state(Vector3(64, 0, 64), 0, 30.0)
	check(view.close_view, "between the thresholds the close view stays")
	var close_far := view.camera.far
	var close := Vector3(sun.directional_shadow_split_1, sun.directional_shadow_split_2, sun.directional_shadow_split_3) * close_far
	check(close_far < wide_far)
	check(close.is_equal_approx(wide), "the same view has the same cascade depths with either plane")
	view.free()


func test_aerial_shadows_do_not_fade_inside_the_view() -> void:
	var view := CityView3D.new()
	root.add_child(view)
	var sun := _sun(view)
	view.set_camera_state(Vector3(64, 0, 64), 0, 20.0)
	check_eq(sun.directional_shadow_fade_start, 1.0, "a near far plane must not fade shadows toward the top of the view")
	var actor_camera := Camera3D.new()
	view.world.add_child(actor_camera)
	view.set_exploration_camera(actor_camera)
	check(sun.directional_shadow_fade_start < 1.0, "Explore shadows fade out toward the end of their range")
	view.clear_exploration_camera()
	check_eq(sun.directional_shadow_fade_start, 1.0)
	view.free()


func test_picking_reaches_the_ground_at_every_zoom() -> void:
	root.size = Vector2i(1400, 1000)
	var city := flat_city()
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(city)
	view.set_active(true)
	for rotation: int in 4:
		for level: int in CityView3D.ZOOM_COUNT:
			view.set_camera_state(Vector3(64.5, CityGeometry3D.surface_height(city, Vector2i(64, 64)), 64.5), rotation, 20.0)
			view.set_zoom_level(level)
			await physics_frame
			for cell: Vector2i in [Vector2i(64, 64), Vector2i(66, 63)]:
				check_eq(view.pick_cell(view.project_cell(cell)), cell, "the pick ray reaches the ground")
	view.free()
