# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Visual flight only. Daily disaster records grant progress along the approach;
## the simulation still owns the impact and its effects on the city.
extends Node3D

signal impacted

const DESCENT_DISTANCE := 16.0
const FINAL_DAY_SECONDS := 0.38
const SMOKE_LIFETIME := 0.85
const STEP := float(DisasterParams.PLANE_STEP)

var crash_site: Vector2i
var _city: City
var _start: Vector2
var _end: Vector2
var _control: Vector2
var _distance: float
var _descent_distance: float
var _drop: float
var _days: float
var _allowed_days := 0.0
var _progress_days := 0.0
var _after_impact := 0.0
var _model: Node3D
var _smoke: CPUParticles3D
var _impact_plume: CPUParticles3D


func begin(city: City, entry: Vector2, site: Vector2i) -> void:
	_city = city
	crash_site = site
	_end = Vector2(site) + Vector2(0.5, 0.5)
	_start = entry + Vector2(0.5, 0.5)
	if _start == _end:
		# The selected tile can itself be at the edge where the plane appears.
		_start.x += 2.0 if site.x < City.WIDTH / 2 else -2.0
	var leg := _end - _start
	_distance = leg.length()
	_descent_distance = minf(_distance, DESCENT_DISTANCE)
	_days = ceilf(maxf(absf(leg.x), absf(leg.y)) / STEP)
	_control = _start.lerp(_end, 0.5) + leg.orthogonal().normalized() * minf(1.4, _distance * 0.055)
	_control = _control.clamp(Vector2(0.5, 0.5), Vector2(City.WIDTH - 0.5, City.HEIGHT - 0.5))
	var cruise := float(PortParams.PLANE_CRUISE_ALTITUDE) * CityGeometry3D.HEIGHT
	_drop = maxf(2.0, cruise + maxf(0.0, _surface(_start) - _surface(_end)))
	_model = CityTrafficCatalog.make_visual(&"plane")
	add_child(_model)
	_smoke = _make_smoke()
	add_child(_smoke)
	follow_record(entry)
	_place()


func follow_record(cell: Vector2) -> void:
	var remaining := (Vector2(crash_site) - cell).abs()
	var days_left := maxf(1.0, ceilf(maxf(remaining.x, remaining.y) / STEP))
	# Fly toward the next day's position, holding just shy of impact until
	# the simulation takes the plane out of its live records.
	_allowed_days = maxf(_allowed_days, minf(_days - 0.02, _days - days_left + 1.0))


func finish_approach() -> void:
	_allowed_days = _days


## Returns false after the smoke from the completed approach has dispersed.
func advance(delta: float, day_seconds: float) -> bool:
	var speed := 1.0 if delta > 0.0 else 0.0
	_smoke.speed_scale = speed
	if _impact_plume != null: _impact_plume.speed_scale = speed
	if delta == 0.0: return true
	if _progress_days == _days:
		_after_impact += delta
		return _after_impact < SMOKE_LIFETIME
	# City days can batch. Still give the last part of the dive time to read.
	var fast_days := minf(maxf(0.0, _days - 1.0 - _progress_days), delta / day_seconds)
	var final_seconds := delta - fast_days * day_seconds
	_progress_days = minf(_allowed_days, _progress_days + fast_days + final_seconds / maxf(day_seconds, FINAL_DAY_SECONDS))
	_place()
	if _progress_days == _days:
		_spawn_impact_plume()
		impacted.emit()
	return true


func _place() -> void:
	var t := _progress_days / _days
	var a := _start.lerp(_control, t)
	var b := _control.lerp(_end, t)
	var horizontal := a.lerp(b, t)
	var tangent := b - a
	var remaining := _distance * (1.0 - t)
	var descent := 1.0 - clampf(remaining / _descent_distance, 0.0, 1.0)
	var altitude := _surface(_end) + _drop * (1.0 - descent * descent)
	var clearance := minf(0.75, remaining * 0.55)
	position = Vector3(horizontal.x, maxf(altitude, _surface(horizontal) + clearance), horizontal.y)
	var yaw := CityAirFlights.yaw_toward(tangent)
	var pitch := -minf(0.85, atan(2.0 * _drop * descent / _descent_distance))
	var bank := -0.38 * smoothstep(0.0, 0.9, descent)
	basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Basis(Vector3.BACK, bank)
	_model.visible = t < 1.0
	_smoke.emitting = t < 1.0 and remaining <= DESCENT_DISTANCE


func _surface(point: Vector2) -> float:
	var cell := Vector2i(point.floor())
	return CityGeometry3D.point_over_corners(CityGeometry3D.surface_corners(_city, cell), cell, point - Vector2(cell)).y


func _spawn_impact_plume() -> void:
	var water := _city.is_water(crash_site.x, crash_site.y)
	var color := Color(0.73, 0.84, 0.88) if water else Color(0.66, 0.46, 0.29)
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.2, 1.0])
	fade.colors = PackedColorArray([Color(color, 0.7), Color(color, 0.55), Color(color, 0.0)])
	_impact_plume = CPUParticles3D.new()
	_impact_plume.name = "ImpactPlume"
	_impact_plume.mesh = _smoke.mesh
	_impact_plume.lifetime = SMOKE_LIFETIME
	_impact_plume.amount = 24
	_impact_plume.emitting = false
	_impact_plume.one_shot = true
	_impact_plume.explosiveness = 0.95
	_impact_plume.direction = Vector3.UP
	_impact_plume.spread = 52.0 if water else 82.0
	_impact_plume.gravity = Vector3.DOWN * (2.5 if water else 0.8)
	_impact_plume.initial_velocity_min = 0.7
	_impact_plume.initial_velocity_max = 2.1
	_impact_plume.scale_amount_min = 0.6
	_impact_plume.scale_amount_max = 2.1
	_impact_plume.scale_amount_curve = _smoke.scale_amount_curve
	_impact_plume.color_ramp = fade
	_impact_plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_impact_plume)
	_impact_plume.top_level = true
	_impact_plume.global_transform = Transform3D(Basis.IDENTITY, global_position + Vector3.UP * 0.08)
	_impact_plume.emitting = true


static func _make_smoke() -> CPUParticles3D:
	var feather := Gradient.new()
	feather.offsets = PackedFloat32Array([0.0, 0.47, 1.0])
	feather.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0.60), Color(1, 1, 1, 0)])
	var texture := GradientTexture2D.new()
	texture.gradient = feather
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	texture.width = 32
	texture.height = 32
	var material := StandardMaterial3D.new()
	material.albedo_texture = texture
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	var quad := QuadMesh.new()
	quad.size = Vector2(0.35, 0.35)
	quad.material = material
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.13, 0.52, 1.0])
	fade.colors = PackedColorArray([Color(0.21, 0.19, 0.17, 0.0), Color(0.28, 0.25, 0.22, 0.6),
		Color(0.43, 0.39, 0.35, 0.31), Color(0.53, 0.49, 0.44, 0.0)])
	var expansion := Curve.new()
	expansion.add_point(Vector2(0.0, 0.42))
	expansion.add_point(Vector2(1.0, 1.0))
	var smoke := CPUParticles3D.new()
	smoke.name = "EngineSmoke"
	smoke.position = Vector3(0.0, 0.11, -0.18)
	smoke.mesh = quad
	smoke.lifetime = SMOKE_LIFETIME
	smoke.amount = 36
	smoke.local_coords = false
	smoke.emitting = false
	smoke.speed_scale = 0.0
	smoke.direction = Vector3.UP
	smoke.spread = 28.0
	smoke.gravity = Vector3(0.18, 0.45, 0.09)
	smoke.initial_velocity_min = 0.12
	smoke.initial_velocity_max = 0.4
	smoke.scale_amount_min = 0.8
	smoke.scale_amount_max = 2.25
	smoke.scale_amount_curve = expansion
	smoke.color_ramp = fade
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return smoke
