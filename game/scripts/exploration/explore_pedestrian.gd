# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Tile-scale walking for the Explore session. The root transform is at the feet.
class_name ExplorePedestrian
extends CharacterBody3D

signal recovery_requested(reason: String)

var character := "woman"
const STEP := .045
const GRAVITY := .613
const SKIN := .001
## The city limits stop the walk this far inside the map, just clear of the
## .018 within which a pose no longer counts as inside.
const EDGE_STOP := .0185
var transit_support: Node3D
var _support_frame: Node3D
var _support_transform := Transform3D.IDENTITY
var _world: CityTraversalWorld3D
var _visual: ExploreActorVisual
var _shape: Shape3D
var _step_contact := KinematicCollision3D.new()
var _jump_time := 0.0
var _reported := false
var _reported_pose := Vector3.ZERO
var _grounded := false
## True after a step that ended standing: only then is there a place to go back to.
var _footing := false
## &"edge" or &"water" while the walk pushes against the city limits or open
## water. Like a wall, both only stop it; neither needs a recovery.
var barrier := &""

func _init() -> void:
	collision_layer = ExploreActorProfile.ACTOR
	collision_mask = ExploreActorProfile.WORLD | ExploreActorProfile.ACTOR
	safe_margin = SKIN
	floor_max_angle = deg_to_rad(55.0)
	floor_snap_length = .045
	floor_constant_speed = true
	# Riding is handled by the explicit carriage support frame, including turns.
	platform_floor_layers = 0
	platform_wall_layers = 0
	platform_on_leave = CharacterBody3D.PLATFORM_ON_LEAVE_DO_NOTHING
	_shape = ExploreActorProfile.shape(ExploreActorProfile.Mode.WALK)
	var collider := CollisionShape3D.new()
	collider.shape = _shape
	collider.position.y = ExploreActorProfile.geometry(ExploreActorProfile.Mode.WALK).foot_offset
	add_child(collider)
	_visual = ExploreCharacterCatalog.make_visual(character)
	add_child(_visual)
	set_physics_process(false)

## Replace only the appearance. Feet, capsule, velocity and transit state stay
## on this actor, including while it is hidden inside an occupied vehicle.
func set_character(value: String) -> void:
	var choice := ExploreCharacterCatalog.sanitize(value)
	if choice == character: return
	var previous := _visual
	_visual = ExploreCharacterCatalog.make_visual(choice)
	_visual.transform = previous.transform
	_visual.visible = previous.visible
	add_child(_visual)
	_visual.set_motion(previous._speed,previous._steering,previous._airborne)
	remove_child(previous)
	previous.free()
	character = choice

func bind(traversal: CityTraversalWorld3D) -> void:
	_world = traversal
	stop_input()

func stop_input() -> void:
	velocity = Vector3.ZERO
	_footing = false
	_jump_time = 0.0
	_reported = false
	if is_instance_valid(_visual): _visual.set_motion(0.0,0.0,not _grounded)

## Put the walker at `pose`, standing still and with the model facing the
## pose's forward. The model keeps its own yaw while walking (it turns toward
## the motion), so a bare transform assignment leaves it facing wherever it
## last walked, on top of the body's new yaw.
func place(pose: Transform3D) -> void:
	clear_support_frame()
	global_transform = pose
	if is_instance_valid(_visual): _visual.rotation.y = 0.0
	stop_input()

## The visible model, which turns toward the walk. Props held in the hand are
## its children; a character change replaces it.
func visual_node() -> Node3D:
	return _visual if is_instance_valid(_visual) else null

## Turn the model (not the body) to face a world heading, as for a swing.
func face_world_yaw(yaw: float) -> void:
	if is_instance_valid(_visual) and is_finite(yaw): _visual.rotation.y = yaw-global_rotation.y

func set_camera_occluded(hidden: bool) -> void:
	# Only the visible model is hidden; the controller still sees an active
	# pedestrian and keeps physical walking, doors and moving support running.
	if is_instance_valid(_visual): _visual.visible = not hidden

func clear_support_frame() -> void:
	_support_frame = null
	_support_transform = Transform3D.IDENTITY

func _apply_support_motion() -> void:
	if not is_instance_valid(_support_frame):
		clear_support_frame()
		return
	var current := _support_frame.global_transform
	if not current.is_finite():
		clear_support_frame()
		return
	var change := current*_support_transform.affine_inverse()
	global_transform = change*global_transform
	velocity = change.basis*velocity
	_support_transform = current

func _transit_contains(point: Vector3) -> bool:
	return is_instance_valid(transit_support) and transit_support.contains(point)

func _support_near(point: Vector3, rise: float, drop: float) -> Dictionary:
	if is_instance_valid(transit_support):
		var support: Dictionary = transit_support.support_for(point)
		if not support.is_empty():
			var difference := float(support.position.y)-point.y
			if difference>=-drop-.002 and difference<=rise+.002: return support
	return _world.support_near(point,rise,drop,_exclude())

func _update_support_frame() -> void:
	var frame: Node3D
	if is_instance_valid(transit_support):
		var support: Dictionary = transit_support.support_for(global_position)
		frame = support.get("frame")
	if frame != _support_frame:
		_support_frame = frame
	if is_instance_valid(frame): _support_transform = frame.global_transform
	else: clear_support_frame()

func feet_position() -> Vector3:
	return global_position

func landed() -> bool:
	return _grounded and _jump_time<=0.0

func _request(reason: String) -> void:
	velocity = Vector3.ZERO
	_grounded = false
	if _reported: return
	_reported = true
	_reported_pose = global_position
	recovery_requested.emit(reason)

func _inside(feet: Vector3) -> bool:
	return feet.x>=.018 and feet.z>=.018 and feet.x<=City.WIDTH-.018 and feet.z<=City.HEIGHT-.018

func _wet(feet: Vector3) -> bool:
	return _world.touches_water(feet) and not _transit_contains(feet)

func _stop_at_edge(dt: float) -> void:
	for axis: int in [Vector3.AXIS_X,Vector3.AXIS_Z]:
		var at := global_position[axis]
		var to := at+velocity[axis]*dt
		var limit := float(City.WIDTH if axis==Vector3.AXIS_X else City.HEIGHT)-EDGE_STOP
		if velocity[axis]<0.0 and to<EDGE_STOP: velocity[axis] = minf(0.0,(EDGE_STOP-at)/dt)
		elif velocity[axis]>0.0 and to>limit: velocity[axis] = maxf(0.0,(limit-at)/dt)
		else: continue
		barrier = &"edge"

func _move(scale: float) -> void:
	velocity *= scale
	move_and_slide()
	velocity /= scale

## Past a steep bank, with only water below and no ground within a step.
func _over_water(feet: Vector3) -> bool:
	var top := _world.water_top(feet)
	if top==-INF or _transit_contains(feet) or _world.inside_road_tunnel(feet): return false
	var support := _support_near(feet,.004,.048)
	# The rim of a bank can still hold the capsule while its middle is out over
	# the bed; that is no place to go back to either.
	return support.is_empty() or float(support.position.y)<=top+(0.0 if is_on_floor() else SKIN)

func _dry_inside(feet: Vector3) -> bool:
	return _inside(feet) and not _wet(feet) and not _over_water(feet)

## Undo a walk into water or off the map: keep whichever single direction stays
## clear, so the walker follows the bank, or stand still where the step began.
func _turn_back(from: Transform3D, wanted: Vector3, scale: float) -> void:
	var ways: Array[Vector3] = [Vector3(1,1,0),Vector3(0,1,1)]
	if absf(wanted.z)>absf(wanted.x): ways.reverse()
	for way: Vector3 in ways:
		global_transform = from
		velocity = wanted*way
		_move(scale)
		if is_on_floor() and _dry_inside(global_position): return
	global_transform = from
	velocity = Vector3.ZERO

func _exclude() -> Array[RID]:
	return [get_rid()]

func _step_edge_normal(normal: Vector3, direction: Vector3) -> Vector3:
	if absf(normal.y)>=.5 or normal.dot(direction)>=-.01: return Vector3.ZERO
	return Vector3(normal.x,0,normal.z).normalized()

func _step_up(motion: Vector3) -> bool:
	if motion.length_squared()<.000000001: return false
	var direction := motion.normalized()
	var obstructed := test_move(global_transform,motion,_step_contact)
	var edge := _step_edge_normal(_step_contact.get_normal(),direction) if obstructed else Vector3.ZERO
	# move_and_slide can stop at its separation margin while the next tiny
	# acceleration step is too short to register in test_move. Also count
	# last frame's wall contacts that oppose this requested direction.
	if edge == Vector3.ZERO:
		for index: int in get_slide_collision_count():
			edge = _step_edge_normal(get_slide_collision(index).get_normal(),direction)
			if edge != Vector3.ZERO: break
	if not obstructed and edge == Vector3.ZERO: return false
	# Probe past the capsule lip, then require a real top within the step budget.
	# At a shallow angle the capsule hits the curb with its side. Reach across
	# the edge by the capsule radius while keeping the requested along-edge move.
	var forward := direction*maxf(motion.length(),.024)
	var reach := ExploreActorProfile.WALK_RADIUS+SKIN*3.0
	if edge != Vector3.ZERO and -forward.dot(edge)<reach:
		forward = motion.slide(edge)-edge*reach
	var support := _support_near(global_position+forward,STEP+.002,.003)
	if support.is_empty(): return false
	var rise: float = support.position.y-global_position.y
	if rise<=.002 or rise>STEP: return false
	var lifted := global_transform
	var lift := Vector3.UP*(rise+SKIN*2.0)
	if test_move(lifted,lift): return false
	lifted.origin += lift
	if test_move(lifted,forward): return false
	lifted.origin += forward
	var shape_at := lifted
	shape_at.origin.y += .0575
	if not _world.has_clearance(shape_at,_shape,_exclude()): return false
	if _world.touches_water(support.position) and not _transit_contains(support.position): return false
	global_transform = lifted
	velocity.y = 0.0
	return true

func step(frame: ExploreInputFrame, camera_yaw: float, delta: float) -> void:
	if not is_instance_valid(_world) or not is_inside_tree(): return
	if not global_transform.is_finite() or not velocity.is_finite():
		_request("nonfinite")
		return
	if not is_finite(delta) or not is_finite(camera_yaw) or not frame.move.is_finite():
		_request("nonfinite")
		return
	barrier = &""
	_apply_support_motion()
	if _reported:
		if global_position.is_equal_approx(_reported_pose): return
		_reported = false
	if not _inside(global_position):
		_request("bounds")
		return
	if _wet(global_position):
		_request("water")
		return
	var dt := clampf(delta,0.0,.1)
	if dt<=0.0: return
	var support := _support_near(global_position,.004,.048)
	_grounded = not support.is_empty() and absf(global_position.y-float(support.position.y))<.005 and velocity.y<=.001
	if support.is_empty() and _jump_time<=0.0:
		_request("unsupported")
		return
	if _grounded: _jump_time = 0.0
	var desired := Basis(Vector3.UP,camera_yaw)*Vector3(frame.move.x,0,frame.move.y).limit_length(1.0)
	var speed := .20 if frame.sprint else .09
	velocity.x = move_toward(velocity.x,desired.x*speed,.8*dt)
	velocity.z = move_toward(velocity.z,desired.z*speed,.8*dt)
	if frame.jump and _grounded:
		velocity.y = .20
		_jump_time = .85
		_grounded = false
	if _jump_time>0.0: _jump_time = maxf(0.0,_jump_time-dt)
	_stop_at_edge(dt)
	var before := global_position
	var horizontal := Vector3(velocity.x,0,velocity.z)*dt
	if _grounded and not frame.jump: _step_up(horizontal)
	velocity.y -= GRAVITY*dt
	# move_and_slide uses the physics delta. Scale only for a bounded explicit
	# stall delta; ordinary session calls use the unmodified physical velocity.
	var physics_dt := get_physics_process_delta_time()
	var scale := dt/physics_dt if physics_dt>0.0 else 1.0
	# On steep ground the capsule rests too high to count as grounded above,
	# yet any supported walker can go back to where this step began.
	var walking := _footing and not support.is_empty() and _jump_time<=0.0
	var from := global_transform
	var wanted := velocity
	_move(scale)
	_grounded = is_on_floor()
	_footing = _grounded and _dry_inside(global_position)
	if walking and global_position.is_finite() and not _dry_inside(global_position):
		barrier = &"water" if _inside(global_position) else &"edge"
		_turn_back(from,wanted,scale)
		_grounded = true
		_footing = true
	if _grounded: _jump_time = 0.0
	if not global_position.is_finite():
		_request("nonfinite")
		return
	if not _inside(global_position):
		_request("bounds")
		return
	if _wet(global_position):
		_request("water")
		return
	_update_support_frame()
	var actual := global_position-before
	var planar := Vector2(actual.x,actual.z).length()/dt
	if planar>.0001:
		# The model's yaw is local to the body, which may itself face a street or
		# a door after place(); aim it at the world motion minus the body's yaw.
		var heading := atan2(-actual.x,-actual.z)-global_rotation.y
		_visual.rotation.y = lerp_angle(_visual.rotation.y,heading,1.0-exp(-12.0*dt))
	_visual.set_motion(planar,0.0,not _grounded)
	_visual.advance_visual(dt)
