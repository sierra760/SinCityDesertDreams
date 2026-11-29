# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A flat panel in the world that shows ordinary Godot controls. The headset
## cannot see 2D canvas layers, so menus, the Explore HUD and notices render
## into this panel's SubViewport. A controller ray (or, in desktop test mode,
## the mouse) points at it; hits become mouse events inside the SubViewport,
## so the controls work exactly as they do on a screen.
class_name VrWorldPanel
extends Node3D

const PIXELS := Vector2i(1280, 800)
## 0.9 m wide in tile units (1 unit = 16 m).
const WIDTH := .9/ExploreActorProfile.METRES_PER_TILE

var viewport: SubViewport
var mesh: MeshInstance3D
var size := Vector2(WIDTH, WIDTH*float(PIXELS.y)/float(PIXELS.x))
var _pressed := false
var _last_pixel := Vector2(-1, -1)
var _hovering := false


## `shared` lets the owner keep the SubViewport (and the controls in it)
## outside this node, so moving the panel never re-enters those controls.
func _init(shared: SubViewport = null) -> void:
	name = "VrWorldPanel"
	viewport = shared
	if viewport == null:
		viewport = SubViewport.new()
		viewport.name = "PanelViewport"
		add_child(viewport)
	viewport.size = PIXELS
	viewport.transparent_bg = true
	viewport.disable_3d = true
	viewport.gui_embed_subwindows = true
	viewport.handle_input_locally = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	mesh = MeshInstance3D.new()
	mesh.name = "PanelSurface"
	var quad := QuadMesh.new()
	quad.size = size
	mesh.mesh = quad
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.no_depth_test = true
	material.render_priority = 10
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	material.albedo_texture = viewport.get_texture()
	mesh.material_override = material
	# Resort casino floors render on layer 21; the panel shows there too.
	mesh.layers = 1 | (1 << 20)
	add_child(mesh)


func set_shown(on: bool) -> void:
	visible = on
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	if not on: release_pointer()


## Where a world ray meets the panel's front face: {pixel, point, distance},
## or {} when it misses, hits the back or the panel is hidden.
func ray_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	if not is_visible_in_tree() or not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 1e-12: return {}
	var inverse := mesh.global_transform.affine_inverse()
	var local_origin := inverse*origin
	var local_direction := inverse.basis*direction
	if local_origin.z <= 0.0 or local_direction.z >= 0.0: return {}
	var t := -local_origin.z/local_direction.z
	var local := local_origin+local_direction*t
	var pixel := pixel_for_local(local)
	if pixel.x < 0 or pixel.y < 0 or pixel.x > PIXELS.x or pixel.y > PIXELS.y: return {}
	var point := mesh.global_transform*local
	return {"pixel":pixel, "point":point, "distance":origin.distance_to(point)}


## A point on the quad (its local plane) to SubViewport pixels; top-left is 0,0.
func pixel_for_local(local: Vector3) -> Vector2:
	return Vector2((local.x/size.x+.5)*PIXELS.x, (.5-local.y/size.y)*PIXELS.y)


## Point a ray at the panel with the select button `pressed` or not. Sends
## mouse motion, and a left button press or release when that changes.
## Returns true while the ray is on the panel.
func point(origin: Vector3, direction: Vector3, pressed: bool) -> bool:
	var hit := ray_hit(origin, direction)
	if hit.is_empty():
		_hovering = false
		# A press that began on the panel ends where it was last seen.
		if _pressed and not pressed: _send_button(_last_pixel, false)
		return false
	_hovering = true
	var pixel: Vector2 = hit.pixel
	if pixel != _last_pixel: _send_motion(pixel)
	if pressed != _pressed: _send_button(pixel, pressed)
	return true


## Scroll whatever is under the pointer one step: +1 up, -1 down, as a mouse
## wheel does.
func scroll(direction: int) -> void:
	if not _hovering or _last_pixel.x < 0: return
	for pressed: bool in [true, false]:
		var wheel := InputEventMouseButton.new()
		wheel.position = _last_pixel
		wheel.global_position = _last_pixel
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP if direction > 0 else MOUSE_BUTTON_WHEEL_DOWN
		wheel.pressed = pressed
		wheel.factor = 1.0
		viewport.push_input(wheel, true)


func is_hovering() -> bool:
	return _hovering


func release_pointer() -> void:
	if _pressed: _send_button(_last_pixel, false)
	_hovering = false


func _send_motion(pixel: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pixel
	motion.global_position = pixel
	if _last_pixel.x >= 0: motion.relative = pixel-_last_pixel
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT if _pressed else 0
	_last_pixel = pixel
	viewport.push_input(motion, true)


func _send_button(pixel: Vector2, pressed: bool) -> void:
	_pressed = pressed
	var button := InputEventMouseButton.new()
	button.position = pixel
	button.global_position = pixel
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = pressed
	button.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	viewport.push_input(button, true)
