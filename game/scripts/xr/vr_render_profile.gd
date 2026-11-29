# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The headset render tier for Explore. A standalone headset draws two eyes on a
## phone-class GPU in about 14 ms, so the city is drawn by distance before
## detail: desert haze ends the view at about 1 km, batches are cut into
## small chunks that culling can skip, distant models use coarser LODs, one
## short shadow cascade, MSAA instead of screen-space effects and fewer
## ambient vehicles and pedestrians. Models near the player are unchanged.
##
## apply() remembers every value it replaces and restore() puts them back, so
## the view returns exactly to its previous state. While the tier is on, other
## code may still rewrite those values (quality changes, night mode, a new
## Explore camera); reimpose() records the rewritten value as the one to
## restore and applies the headset value again.
class_name VrRenderProfile
extends RefCounted

const META := &"vr_render_profile"
## Set by prepare_view(): the view keeps the headset's batch layout,
## occluders and ground flags for good, in and out of Explore.
const PREPARED := &"vr_render_prepared"
## View distance in world units (1 unit = 1 tile = 16 m): about 1 km. Measured
## against 1.5 km it costs the same in a typical view and a fifth less in the
## busiest ones.
const VIEW_DISTANCE := 64.0
## Haze starts here (about 380 m) and is complete at VIEW_DISTANCE.
const FOG_BEGIN := 24.0
## The camera sees a little past full haze so the far plane never shows.
const FAR_PLANE := VIEW_DISTANCE + 4.0
## Batch chunk size in tiles (64 m): small enough that frustum, distance and
## occlusion culling skip whole batches, large enough to keep draw calls down.
## In Valle del Mar with occlusion on, 4 drew 12% fewer triangles than 8 for
## about 0.3 ms of GPU; 2 made too many batches to rebuild on the headset.
const BATCH_CHUNK := 4
## A batch's range is measured to its centre, so it reaches half a chunk
## diagonal past the haze before it is dropped.
const BATCH_RANGE := VIEW_DISTANCE + BATCH_CHUNK * 0.75
## Models end where they would span less than about 5.7 degrees: their
## largest dimension times this factor (a one-tile house at about 190 m, a
## 2x2 block at about 380 m where the haze begins; lamps, props and palms
## sooner). Tall buildings reach the haze. Building triangles were the
## largest GPU cost on a standalone headset: at 40 (1.4 degrees) a downtown
## view drew about 840 thousand triangles and held 39 fps, at 10 about 450
## thousand.
const SMALL_MODEL_FACTOR := 10.0
## Street signs cannot be read beyond about 400 m; name blades much sooner.
const SIGN_RANGE := 24.0
const SIGN_FACTOR := 40.0
## Signs are only built this close to the explorer and rebuilt every quarter
## of it (8 tiles), so everything within SIGN_RANGE always exists.
const SIGN_RADIUS := 32.0
## Street lamps are drawn per chunk and end at about 500 m.
const LAMP_RANGE := 32.0
## Mesh detail error in pixels. Nearby models keep their full detail; models
## a few hundred metres away fall to their coarser LODs. In a dense coastal
## view 32 halves the drawn triangles against 8 for about 4 fps.
const MESH_LOD_THRESHOLD := 32.0
## Sun shadows are off: their caster pass draws whole batch chunks and cost
## about 1.3 ms of a 13.9 ms frame on a standalone headset (61 fps with them,
## 69 without, in the same downtown view). With shadows on through tuning,
## one orthogonal cascade around the player (about 100 m).
const SHADOWS := false
const SHADOW_DISTANCE := 6.0
## Share of the ordinary ambient vehicles and pedestrians and of their caps:
## ambient traffic was the largest per-frame CPU cost on a standalone headset.
const ACTOR_SHARE := 0.1
## Occlusion culling: lots carry boxes that sit inside their buildings
## (CityModelCatalog.add_occluders) and whatever is wholly behind them is not
## drawn. In Valle del Mar it removed about a third of the drawn triangles.
## It is off while the explorer is indoors (set_indoors).
const OCCLUSION := true
## Ambient traffic lives only within this many tiles of the player (380 m,
## where the haze begins).
const ACTOR_RADIUS := 24.0
## Ambient traffic logic runs at 20 steps a second instead of 30; motion is
## interpolated between steps either way.
const ACTOR_STEP := 1.0 / 20.0
## At most this many physics steps per frame: a slow frame must not make the
## next one slower by catching up on physics.
const MAX_PHYSICS_STEPS := 3
## Nearby traffic shown as detailed models is chosen again ten times a
## second rather than every frame; chosen models still move every frame.
const DETAIL_INTERVAL := 0.1
## 2x MSAA: 4x cost about 4 ms more on a standalone headset and about 180 MB
## of render target memory.
const MSAA := Viewport.MSAA_2X
## Render scale of the headset's recommended per-eye resolution. On a live
## headset it is applied by the runtime (fewer pixels in the same swapchain);
## the frame cost there is geometry, so it stays 1.
const RENDER_SCALE := 1.0
const HAZE_DAY := Color(0.82, 0.80, 0.72)
const HAZE_NIGHT := Color(0.10, 0.09, 0.13)
## Environment values the tier replaces: no glow or screen-space effects, and
## a depth haze that ends the view.
const ENVIRONMENT := {
	&"glow_enabled": false, &"ssao_enabled": false, &"ssil_enabled": false,
	&"ssr_enabled": false, &"sdfgi_enabled": false, &"volumetric_fog_enabled": false,
	&"fog_enabled": true, &"fog_mode": Environment.FOG_MODE_DEPTH,
	&"fog_light_energy": 1.0, &"fog_sun_scatter": 0.0, &"fog_density": 1.0,
	&"fog_aerial_perspective": 0.0, &"fog_sky_affect": 0.0,
	&"fog_depth_begin": FOG_BEGIN, &"fog_depth_end": VIEW_DISTANCE, &"fog_depth_curve": 1.0,
}


## Measurement overrides by name (view_distance, fog_begin, batch_chunk,
## small_model_factor, mesh_lod_threshold, occlusion, shadows, shadow_distance, actor_share,
## actor_radius, actor_step, max_physics_steps, msaa, render_scale,
## foveation_level);
## empty uses the tier.
static var tuning: Dictionary = {}


static func view_distance() -> float: return float(tuning.get("view_distance", VIEW_DISTANCE))
static func far_plane() -> float: return view_distance() + 4.0
static func batch_chunk() -> int: return int(tuning.get("batch_chunk", BATCH_CHUNK))
static func batch_range() -> float: return view_distance() + batch_chunk() * 0.75


## Put a headset's view into the tier's layout before its city is first built:
## batches cut into the tier's chunks, occluders on every lot and the ground
## flags. Built this way the city is batched once, instead of once as on a
## screen and again when Explore starts. A headset never shows the view
## outside Explore, so restore() leaves this layout in place.
static func prepare_view(view: CityView3D) -> void:
	if view == null: return
	view.set_meta(PREPARED, true)
	_set_layout(view, true)


static func _set_layout(view: CityView3D, on: bool) -> void:
	if view.mesh_batches != null: view.mesh_batches.set_spatial_mode(batch_chunk() if on else 0, batch_range(), float(tuning.get("small_model_factor", SMALL_MODEL_FACTOR)))
	var signs := _sign_batches(view)
	if signs != null: signs.set_spatial_mode(batch_chunk() if on else 0, minf(SIGN_RANGE, batch_range()), SIGN_FACTOR)
	if view.street_lamps != null: view.street_lamps.set_spatial_mode(batch_chunk() if on else 0, minf(LAMP_RANGE, batch_range()))
	if view.buildings != null: view.buildings.set_occluders(on and occlusion(), view.catalog)
	view.ground_ignores_occlusion = on and occlusion()


## True while the tier is applied to `view`.
static func is_active(view: Object) -> bool:
	return view != null and view.has_meta(META)


## Switch `view` to the headset tier, drawn through `viewport` (the headset's
## viewport; it may be the view's own). Applying again for another viewport
## (one per eye on a desktop test) adds only that viewport's settings.
static func apply(viewport: Viewport, view: CityView3D) -> void:
	if view == null: return
	var state: Dictionary = view.get_meta(META, {})
	if state.is_empty():
		state = {"view": [], "viewports": {}}
		view.set_meta(META, state)
		_apply_view(view, state.view)
	if viewport != null and not state.viewports.has(viewport.get_instance_id()):
		var entries: Array = []
		_apply_viewport(viewport, entries)
		state.viewports[viewport.get_instance_id()] = entries
	reimpose(view)


## Return `viewport` and, once no headset viewport is left, the whole view to
## exactly what they were before apply().
static func restore(viewport: Viewport, view: CityView3D) -> void:
	if not is_active(view): return
	var state: Dictionary = view.get_meta(META)
	if viewport != null and state.viewports.has(viewport.get_instance_id()):
		_restore_entries(state.viewports[viewport.get_instance_id()])
		state.viewports.erase(viewport.get_instance_id())
	if not state.viewports.is_empty(): return
	_restore_entries(state.view)
	view.remove_meta(META)
	if view.has_meta(PREPARED): _set_layout(view, true)
	else:
		_set_layout(view, false)
		# The screen's own Explore tier stood aside while this one was on.
		CityView3D.RenderQuality.apply_explore_tier(view)


## Occlusion culling only helps outdoors; a building's own interior pocket or a
## station is drawn without it. Call whenever the explorer may have moved.
static func set_indoors(view: Object, indoors: bool) -> void:
	if not is_active(view): return
	var state: Dictionary = view.get_meta(META)
	var wanted := occlusion() and not indoors
	for entries: Array in state.viewports.values():
		for entry: Array in entries:
			if entry[1] != &"use_occlusion_culling": continue
			entry[3] = wanted
			var target: Variant = entry[0].get_ref()
			if target != null and target.get(&"use_occlusion_culling") != wanted: target.set(&"use_occlusion_culling", wanted)


static func occlusion() -> bool: return bool(tuning.get("occlusion", OCCLUSION))


## Called before code that rewrites many render settings at once (a quality
## change): the values restore() would return to are put back, so every write
## that follows is seen, even one equal to the headset value. reimpose(view,
## true) records them and applies the headset values again.
static func lift(view: Object) -> void:
	if not is_active(view): return
	var state: Dictionary = view.get_meta(META)
	var lists: Array = [state.view]
	lists.append_array(state.viewports.values())
	for entries: Array in lists:
		for entry: Array in entries:
			var target: Variant = entry[0].get_ref()
			if target != null and target.get(entry[1]) != entry[2]: target.set(entry[1], entry[2])
	state["lifted"] = true


## Called after other code rewrites render settings while the tier may be on.
## Values that were rewritten become the ones restore() returns to, and the
## headset values apply again. A new Explore camera or its environment joins.
## While lifted, only the settling call (settle true) applies.
static func reimpose(view: Object, settle: bool = false) -> void:
	if not is_active(view): return
	var state: Dictionary = view.get_meta(META)
	var lifted := bool(state.get("lifted", false))
	if lifted and not settle: return
	state.erase("lifted")
	if lifted:
		# After lift() every current value is the one to return to.
		var lists: Array = [state.view]
		lists.append_array(state.viewports.values())
		for list: Array in lists:
			for entry: Array in list:
				var written: Variant = entry[0].get_ref()
				if written != null: entry[2] = written.get(entry[1])
	var entries: Array = state.view
	var night: Node = view.get("night")
	var amount: float = float(night.get("amount")) if night != null else 0.0
	var haze: Color = HAZE_DAY.lerp(HAZE_NIGHT, clampf(amount, 0.0, 1.0))
	var cameras: Array[Camera3D] = []
	var explore_camera: Camera3D = view.exploration_camera()
	if is_instance_valid(explore_camera): cameras.append(explore_camera)
	for id: int in state.viewports:
		var viewport: Variant = instance_from_id(id)
		if viewport is Viewport and is_instance_valid((viewport as Viewport).get_camera_3d()):
			cameras.append((viewport as Viewport).get_camera_3d())
	for camera: Camera3D in cameras:
		if not _tracks(entries, camera, &"far"): _track(entries, camera, &"far", far_plane())
		if camera.environment != null and not _tracks(entries, camera.environment, &"fog_enabled"):
			# An Explore camera's environment made while the tier was on is a
			# copy of the tier's environment; it returns to the values the
			# copied environment returns to.
			var copied := camera.environment.fog_enabled and camera.environment.fog_mode == Environment.FOG_MODE_DEPTH \
				and camera.environment.fog_depth_end == view_distance()
			_track_environment(entries, camera.environment, view.get("_environment") if copied else null)
	_reimpose_entries(entries, haze)
	for id: int in state.viewports:
		_reimpose_entries(state.viewports[id], haze)


static func _reimpose_entries(entries: Array, haze: Color) -> void:
	for entry: Array in entries:
		var target: Variant = entry[0].get_ref()
		if target == null: continue
		var current: Variant = target.get(entry[1])
		# Something else wrote this value: it is the one to return to.
		if current != entry[3]: entry[2] = current
		if entry[1] == &"fog_light_color": entry[3] = haze
		if current != entry[3]: target.set(entry[1], entry[3])


static func _apply_view(view: CityView3D, entries: Array) -> void:
	if view.world != null:
		for child: Node in view.world.get_children():
			if child is DirectionalLight3D and (child as DirectionalLight3D).sky_mode != DirectionalLight3D.SKY_MODE_SKY_ONLY:
				_track(entries, child, &"shadow_enabled", bool(tuning.get("shadows", SHADOWS)) and (child as DirectionalLight3D).shadow_enabled)
				_track(entries, child, &"directional_shadow_mode", DirectionalLight3D.SHADOW_ORTHOGONAL)
				_track(entries, child, &"directional_shadow_max_distance", float(tuning.get("shadow_distance", SHADOW_DISTANCE)))
	var environment: Environment = view.get("_environment")
	if environment != null: _track_environment(entries, environment, null)
	if view.traffic != null:
		_track(entries, view.traffic, &"actor_share", float(tuning.get("actor_share", ACTOR_SHARE)))
		_track(entries, view.traffic, &"focus_radius", float(tuning.get("actor_radius", ACTOR_RADIUS)))
		_track(entries, view.traffic, &"explore_step", float(tuning.get("actor_step", ACTOR_STEP)))
		_track(entries, view.traffic, &"detail_interval", float(tuning.get("detail_interval", DETAIL_INTERVAL)))
	if view.street_signage != null: _track(entries, view.street_signage, &"focus_radius", float(tuning.get("sign_radius", SIGN_RADIUS)))
	_track(entries, Engine, &"max_physics_steps_per_frame", int(tuning.get("max_physics_steps", MAX_PHYSICS_STEPS)))
	_set_layout(view, true)


static func _apply_viewport(viewport: Viewport, entries: Array) -> void:
	_track(entries, viewport, &"msaa_3d", int(tuning.get("msaa", MSAA)))
	_track(entries, viewport, &"screen_space_aa", Viewport.SCREEN_SPACE_AA_DISABLED)
	_track(entries, viewport, &"use_taa", false)
	_track(entries, viewport, &"use_debanding", false)
	_track(entries, viewport, &"mesh_lod_threshold", float(tuning.get("mesh_lod_threshold", MESH_LOD_THRESHOLD)))
	_track(entries, viewport, &"use_occlusion_culling", occlusion())
	var scale := float(tuning.get("render_scale", RENDER_SCALE))
	var xr := XRServer.primary_interface
	if xr != null and xr.is_initialized() and viewport.use_xr:
		# A live headset renders at a share of its recommended size through the
		# runtime (into a region of the same swapchain); 3D scaling on the
		# headset viewport is left alone, because on a standalone headset it
		# breaks the foveated eye images.
		if scale != 1.0 and &"render_target_size_multiplier" in xr:
			_track(entries, xr, &"render_target_size_multiplier", scale)
		if tuning.has("foveation_level") and &"foveation_level" in xr:
			_track(entries, xr, &"foveation_level", int(tuning.foveation_level))
		# Foveated shading follows the headset runtime.
		_track(entries, viewport, &"vrs_mode", Viewport.VRS_XR)
	else:
		_track(entries, viewport, &"scaling_3d_mode", Viewport.SCALING_3D_MODE_BILINEAR)
		_track(entries, viewport, &"scaling_3d_scale", scale)


## Environment values; `saved_from` supplies the values to restore instead of
## the environment's own (a copy made while the tier was on).
static func _track_environment(entries: Array, environment: Environment, saved_from: Environment) -> void:
	var source := saved_from if saved_from != null else environment
	for property: StringName in ENVIRONMENT:
		var saved: Variant = _saved_value(entries, source, property) if saved_from != null else environment.get(property)
		var value: Variant = ENVIRONMENT[property]
		if property == &"fog_depth_end": value = view_distance()
		elif property == &"fog_depth_begin": value = minf(float(tuning.get("fog_begin", FOG_BEGIN)), view_distance() * 0.9)
		_track(entries, environment, property, value, saved)
	var saved_color: Variant = _saved_value(entries, source, &"fog_light_color") if saved_from != null else environment.fog_light_color
	_track(entries, environment, &"fog_light_color", HAZE_DAY, saved_color)


static func _sign_batches(view: CityView3D) -> Node3D:
	if view.street_signage == null: return null
	return view.street_signage.batches()


static func _track(entries: Array, target: Object, property: StringName, value: Variant, saved: Variant = null) -> void:
	var before: Variant = target.get(property) if saved == null else saved
	target.set(property, value)
	# Keep the value as the setter stored it, so later comparisons are exact.
	entries.append([weakref(target), property, before, target.get(property)])


static func _tracks(entries: Array, target: Object, property: StringName) -> bool:
	for entry: Array in entries:
		if entry[1] == property and entry[0].get_ref() == target: return true
	return false


static func _saved_value(entries: Array, target: Object, property: StringName) -> Variant:
	for entry: Array in entries:
		if entry[1] == property and entry[0].get_ref() == target: return entry[2]
	return target.get(property)


static func _restore_entries(entries: Array) -> void:
	for i: int in range(entries.size() - 1, -1, -1):
		var entry: Array = entries[i]
		var target: Variant = entry[0].get_ref()
		if target != null: target.set(entry[1], entry[2])
	entries.clear()
