# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The comfort vignette: the edges of the view darken while the player is
## moved or turned by the stick, which many people find eases motion
## sickness. Canvas layers do not reach a headset, so this is a small sphere
## around the camera, drawn on top of everything with a shader that leaves
## the centre of the view clear.
class_name VrComfortVignette
extends MeshInstance3D

const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, cull_disabled, blend_mix, shadows_disabled;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float angle = acos(clamp(dot(normalize(VERTEX), vec3(0.0, 0.0, -1.0)), -1.0, 1.0));
	float radius = mix(1.25, 0.5, intensity);
	ALBEDO = vec3(0.0);
	ALPHA = intensity * smoothstep(radius, radius + 0.3, angle);
}
"""
## Speed (tiles per second) at which walking reaches the full vignette.
const FULL_SPEED := .2

var enabled := true
## The player's chosen strength, 0 to 1.
var strength := .6
## The vignette now, 0 to 1, eased toward the motion's target.
var intensity := 0.0
var _material: ShaderMaterial
var _snap_flash := 0.0


func _init() -> void:
	name = "ComfortVignette"
	var sphere := SphereMesh.new()
	sphere.radius = .01
	sphere.height = .02
	sphere.radial_segments = 24
	sphere.rings = 12
	mesh = sphere
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.render_priority = 20
	material_override = _material
	layers = 1 | (1 << 20)
	visible = false


func configure(settings: Dictionary) -> void:
	enabled = bool(settings.get("vr_vignette", true))
	strength = float(settings.get("vr_vignette_strength", .6))


## `speed` is how fast the stick moves the player (tiles per second);
## `turn_rate` is the stick's turning in radians per second; `snapped` marks a
## snap turn this frame.
func update_motion(speed: float, turn_rate: float, snapped: bool, delta: float) -> void:
	if snapped: _snap_flash = .25
	_snap_flash = maxf(0.0, _snap_flash-maxf(delta, 0.0))
	var target := 0.0
	if enabled:
		var moving := clampf(speed/FULL_SPEED, 0.0, 1.0)
		var turning := clampf(absf(turn_rate)/deg_to_rad(90.0), 0.0, 1.0)
		target = strength*maxf(maxf(moving, turning), 1.0 if _snap_flash > 0.0 else 0.0)
	intensity = move_toward(intensity, target, maxf(delta, 0.0)*4.0)
	_material.set_shader_parameter("intensity", intensity)
	visible = intensity > .01
