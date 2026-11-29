# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The headset player: an XR origin with the head camera and both
## controllers. In Explore it puts the player's eyes where the walker's eyes
## are, or in the seat of whatever they ride, in first person. The
## third-person orbit camera keeps running unseen, so walking, doors and
## recovery behave exactly as without a headset.
##
## World scale is 1/16: one tracked metre is one metre in the city. The eye
## height comes from the walker, not from how tall the player is, so seated
## and standing play see the same street. Leaning and stepping inside a
## small radius move the view; walls push it back to the walker.
class_name VrPlayerRig
extends XROrigin3D

## The walker's eye above its feet, in tiles (1.68 m). The capsule is
## ExploreActorProfile.WALK_HEIGHT (1.84 m) and the eye view the camera
## already uses indoors sits at this height.
const EYE_HEIGHT := .105
## How far (tiles) the tracked head may wander from the eye: 0.45 m.
const ROOM_RADIUS := .45/ExploreActorProfile.METRES_PER_TILE
const PANEL_MENU_DISTANCE := .85/ExploreActorProfile.METRES_PER_TILE
const PANEL_HUD_DISTANCE := .6/ExploreActorProfile.METRES_PER_TILE
const PANEL_HUD_DROP := .22/ExploreActorProfile.METRES_PER_TILE
const PANEL_MENU_DROP := .08/ExploreActorProfile.METRES_PER_TILE
## The panel turns to face the player once they look this far away from it.
const PANEL_FOLLOW_ANGLE := deg_to_rad(40.0)
const DESKTOP_LOOK_RATE := .003

## The menu button was pressed during play.
signal menu_requested
## The menu button was pressed while Explore was paused.
signal resume_requested

var head: XRCamera3D
var left_hand: XRController3D
var right_hand: XRController3D
var vignette: VrComfortVignette
var input := VrInputSource.new()
## The world panel (menus, HUD, notices), placed by this rig each frame.
var panel: VrWorldPanel
## &"menu" puts the panel at eye level in front; &"hud" lower, like a tablet held at the chest.
var panel_mode := &"menu"
## True with a headset; false in desktop test mode, where the mouse looks.
var xr_active := false
## A controller sample to use instead of the tracked controllers (tests).
var sample_override: Dictionary = {}
var use_sample_override := false
## View yaw in the world (walking, flying) or relative to the ride (vehicles,
## carriages), in radians.
var turn := 0.0
## The ray currently rests on the panel, so the trigger clicks instead of swinging.
var pointer_on_panel := false
## The hand that points at the panel: the one whose trigger was pressed last.
var pointer_hand: XRController3D
## A pointing stick pushed this far up or down scrolls the panel, one step
## every SCROLL_INTERVAL seconds.
const SCROLL_PUSH := .55
const SCROLL_INTERVAL := .09
var _scroll_wait := 0.0
var _triggers_down := {}
var last_turn_rate := 0.0
var _relative_to := 0
var _origin_yaw := 0.0
var _desktop_yaw := 0.0
var _desktop_pitch := 0.0
var _panel_yaw := 0.0
var _panel_placed := false
var _placed_mode := &""
var _ray: MeshInstance3D
var _occluded: WeakRef


func _init() -> void:
	name = "VrPlayerRig"
	world_scale = 1.0/ExploreActorProfile.METRES_PER_TILE
	head = XRCamera3D.new()
	head.name = "Head"
	head.near = .003
	head.far = 400.0
	# Resort casino floors render on layer 21, outside the default mask.
	head.cull_mask |= 1 << 20
	add_child(head)
	vignette = VrComfortVignette.new()
	head.add_child(vignette)
	left_hand = XRController3D.new()
	left_hand.name = "LeftHand"
	left_hand.tracker = &"left_hand"
	left_hand.pose = &"aim"
	add_child(left_hand)
	right_hand = XRController3D.new()
	right_hand.name = "RightHand"
	right_hand.tracker = &"right_hand"
	right_hand.pose = &"aim"
	add_child(right_hand)
	_ray = MeshInstance3D.new()
	_ray.name = "PointerRay"
	var beam := BoxMesh.new()
	beam.size = Vector3(.0006, .0006, .12)
	_ray.mesh = beam
	_ray.position = Vector3(0, 0, -.06)
	var beam_material := StandardMaterial3D.new()
	beam_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_material.albedo_color = Color(.98, .86, .55, .8)
	beam_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ray.material_override = beam_material
	_ray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ray.visible = false
	right_hand.add_child(_ray)


func configure(settings: Dictionary) -> void:
	input.configure(settings)
	vignette.configure(settings)


## The head's yaw in the world. Walking and flying move relative to it.
func view_yaw() -> float:
	var looking := global_basis*head.transform.basis if is_inside_tree() else Basis(Vector3.UP, _origin_yaw)*head.transform.basis
	return atan2(looking.z.x, looking.z.z)


func current_sample() -> Dictionary:
	if use_sample_override: return sample_override
	return VrInputSource.read_controllers(left_hand, right_hand) if xr_active else {}


## Buttons held now do nothing until released (entering Explore, resuming).
func arm() -> void:
	input.arm(current_sample())


## Called by the Explore controller once per active physics tick, before the
## actor moves. Returns the headset's input frame and, when walking or
## flying, points the movement at the head's yaw.
func apply_input(controller: CityExplorationController) -> ExploreInputFrame:
	var delta := get_physics_process_delta_time()
	var frame := input.sample(current_sample(), delta, controller.mode)
	if pointer_on_panel: frame.attack = false
	turn = wrapf(turn+input.turn, -PI, PI)
	last_turn_rate = input.turn/delta if delta > 0.0 else 0.0
	if input.menu_pressed: menu_requested.emit()
	if controller.mode != ExploreActorProfile.Mode.DRIVE and is_instance_valid(controller.camera_rig):
		controller.camera_rig.yaw = view_yaw()
	return frame


## While Explore is paused only the menu button is read, so it can resume.
## The eyes stay with the walker, so a session that starts paused (a window
## without focus, a headset not yet on) is already in place.
func poll_paused(controller: CityExplorationController) -> void:
	input.sample(current_sample(), get_physics_process_delta_time())
	if input.menu_pressed: resume_requested.emit()
	follow(controller, 0.0)


## Place the origin so the head sits at the occupied actor's eye (or seat),
## after the actor moved and the orbit camera updated.
func follow(controller: CityExplorationController, delta: float) -> void:
	var actor := controller.occupied
	var rig := controller.camera_rig
	if not is_instance_valid(actor) or not is_instance_valid(rig) or not is_inside_tree(): return
	var relative := _relative_frame(controller)
	var base := float(relative.yaw)
	var key: int = relative.key
	if key != _relative_to:
		# Boarding or leaving keeps the view facing where it faced.
		turn = wrapf(_origin_yaw-base, -PI, PI)
		_relative_to = key
	_origin_yaw = wrapf(base+turn, -PI, PI)
	var turned := Basis(Vector3.UP, _origin_yaw)
	var eye := _eye(controller)
	var tracked := head.transform.origin
	var lean := Vector3(tracked.x, 0, tracked.z).limit_length(ROOM_RADIUS)
	var wanted := eye+turned*lean
	var seen := eye
	if rig.point_clear(eye): seen = rig.clear_move(eye, wanted)
	global_transform = Transform3D(turned, seen-turned*tracked)
	_sync_camera(rig.camera)
	if controller.mode == ExploreActorProfile.Mode.WALK and actor.has_method("set_camera_occluded"):
		actor.set_camera_occluded(true)
		_occluded = weakref(actor)
	var speed := actor.velocity.length() if "velocity" in actor else 0.0
	vignette.update_motion(speed, last_turn_rate, input.snapped, delta)
	last_turn_rate = 0.0


## Where the eyes go: the orbit camera's own eye view when it uses one
## (carriages, stations, tunnels), the walker's eye height, or a seat.
func _eye(controller: CityExplorationController) -> Vector3:
	var actor := controller.occupied
	var rig := controller.camera_rig
	if rig.cabin_first_person: return rig.camera.global_position
	if controller.mode == ExploreActorProfile.Mode.WALK: return actor.global_position+Vector3.UP*EYE_HEIGHT
	var size: Vector3 = actor.call("vehicle_size") if actor.has_method("vehicle_size") else ExploreActorProfile.geometry(controller.mode).size
	var centre := actor.global_position+Vector3.UP*size.y*.5
	# The driver's seat: a little left of centre, forward, with the eyes
	# near the roof line.
	var seat := actor.global_transform*Vector3(-size.x*.2, size.y*.8, -size.z*.1)
	if rig.point_clear(centre): return rig.clear_move(centre, seat)
	return seat


## The yaw the view turns with: a vehicle's heading, a carriage's heading,
## or the world. `key` names that frame so a change can be detected.
func _relative_frame(controller: CityExplorationController) -> Dictionary:
	var actor := controller.occupied
	var rig := controller.camera_rig
	if controller.mode == ExploreActorProfile.Mode.DRIVE:
		var b := actor.global_basis
		return {"yaw":atan2(b.z.x, b.z.z), "key":actor.get_instance_id()}
	if rig.cabin_active:
		var cabin := rig.cabin_transform().basis
		return {"yaw":atan2(cabin.z.x, cabin.z.z), "key":-1}
	return {"yaw":0.0, "key":0}


func _sync_camera(source: Camera3D) -> void:
	if is_instance_valid(source):
		if head.environment != source.environment: head.environment = source.environment
		head.near = source.near
		head.far = source.far
		head.cull_mask = source.cull_mask
		if not xr_active: head.fov = source.fov
	if not head.current: head.make_current()


## Begin a session at a new place: forget the old ride and face `yaw`.
func reset_view(yaw: float = 0.0) -> void:
	turn = yaw
	_origin_yaw = yaw
	_relative_to = 0
	_panel_placed = false
	vignette.intensity = 0.0
	vignette.visible = false


## Turn to face the occupied actor's direction ("Reset camera").
func recenter(controller: CityExplorationController) -> void:
	if not is_instance_valid(controller.occupied): return
	var b := controller.occupied.global_basis
	var yaw := atan2(b.z.x, b.z.z)
	var head_yaw := atan2(head.transform.basis.z.x, head.transform.basis.z.z)
	_origin_yaw = wrapf(yaw-head_yaw, -PI, PI)
	turn = wrapf(_origin_yaw-float(_relative_frame(controller).yaw), -PI, PI)
	_panel_placed = false


## Release the walker's hidden body, so Build sees it again.
func release_body() -> void:
	var actor: Object = _occluded.get_ref() if _occluded != null else null
	if is_instance_valid(actor) and actor.has_method("set_camera_occluded"): actor.call("set_camera_occluded", false)
	_occluded = null


## Desktop test mode: a mouse movement turns the head.
func desktop_look(relative: Vector2) -> void:
	if xr_active or not relative.is_finite(): return
	_desktop_yaw = wrapf(_desktop_yaw-relative.x*DESKTOP_LOOK_RATE, -PI, PI)
	_desktop_pitch = clampf(_desktop_pitch-relative.y*DESKTOP_LOOK_RATE, -1.3, 1.3)
	head.transform = Transform3D(Basis.from_euler(Vector3(_desktop_pitch, _desktop_yaw, 0)), head.transform.origin)


## Desktop test mode: a ray from the head through `pixel` of the viewport the
## head renders into.
func desktop_ray(pixel: Vector2) -> Array:
	return [head.project_ray_origin(pixel), head.project_ray_normal(pixel)]


## Point at the panel with a ray and the select button state.
func point_panel(origin: Vector3, direction: Vector3, pressed: bool) -> bool:
	pointer_on_panel = is_instance_valid(panel) and panel.point(origin, direction, pressed)
	return pointer_on_panel


func _process(delta: float) -> void:
	if not is_instance_valid(panel): return
	_place_panel()
	if not xr_active:
		_ray.visible = false
		return
	_choose_pointer_hand()
	_ray.visible = pointer_hand != null and panel.is_visible_in_tree()
	if pointer_hand == null or not panel.is_visible_in_tree(): return
	point_panel(pointer_hand.global_position, -pointer_hand.global_basis.z, pointer_hand.get_float("trigger") > .5)
	_scroll_wait = maxf(0.0, _scroll_wait-delta)
	var push := pointer_hand.get_vector2("primary").y
	if pointer_on_panel and absf(push) >= SCROLL_PUSH and _scroll_wait <= 0.0:
		panel.scroll(1 if push > 0.0 else -1)
		_scroll_wait = SCROLL_INTERVAL


## Either hand points: a trigger press moves the pointer to that hand. The
## right hand points until the left trigger is pressed.
func _choose_pointer_hand() -> void:
	for hand: XRController3D in [left_hand, right_hand]:
		var down := hand.get_is_active() and hand.get_float("trigger") > .5
		if down and not bool(_triggers_down.get(hand, false)) and hand != pointer_hand:
			if pointer_hand != null and is_instance_valid(panel): panel.release_pointer()
			pointer_hand = hand
		_triggers_down[hand] = down
	if pointer_hand == null or not pointer_hand.get_is_active():
		pointer_hand = right_hand if right_hand.get_is_active() else (left_hand if left_hand.get_is_active() else null)
	if pointer_hand != null and _ray.get_parent() != pointer_hand: _ray.reparent(pointer_hand, false)


## Keep the panel in view: re-centred in front of the head once the player
## looks well away from it, at eye level for menus or lower while playing.
func _place_panel() -> void:
	if not panel.is_inside_tree() or not is_inside_tree(): return
	var head_basis := head.global_basis
	var yaw := atan2(head_basis.z.x, head_basis.z.z)
	# A menu that opens comes up straight ahead; otherwise the panel stays put
	# until the player looks well away from it.
	if not _panel_placed or panel_mode != _placed_mode or absf(wrapf(yaw-_panel_yaw, -PI, PI)) > PANEL_FOLLOW_ANGLE:
		_panel_yaw = yaw
		_panel_placed = true
		_placed_mode = panel_mode
	var forward := Vector3(-sin(_panel_yaw), 0, -cos(_panel_yaw))
	var hud := panel_mode == &"hud"
	var at := head.global_position+forward*(PANEL_HUD_DISTANCE if hud else PANEL_MENU_DISTANCE)+Vector3.DOWN*(PANEL_HUD_DROP if hud else PANEL_MENU_DROP)
	var facing := Basis(Vector3.UP, _panel_yaw)
	# Tilt the low panel up toward the eyes, like a tablet.
	if hud: facing = facing*Basis(Vector3.RIGHT, deg_to_rad(-35.0))
	panel.global_transform = Transform3D(facing, at)
