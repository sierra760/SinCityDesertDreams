# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A metre-scale court inside the authored stadium bowl, viewed from the
## commentary box. The ball, athlete marks and sight line read the match.
extends Node3D

const Match := preload("res://scripts/exploration/stadium/bankline_match.gd")
const FLOOR := 0.34
const CAMERA_PITCH := deg_to_rad(20.0)
const CAMERA_NEAR := 0.025
const SKYLINE_LIMIT := 48.0
const SKYLINE_SEARCH := 23
const PLAYER := Color("#4fe3d3")
const COMPUTER := Color("#ff8d65")
const WHITE := Color("#f8e9ce")
const GOLD := Color("#f5be61")

var camera: Camera3D
var _framing: Rect2
var _home: ExploreActorVisual
var _away: ExploreActorVisual
var _home_mark: MeshInstance3D
var _away_mark: MeshInstance3D
var _ball: MeshInstance3D
var _guide: MeshInstance3D
var _rebound_guide: MeshInstance3D
var _last_ball := Vector2.ZERO
var _last_defender_x := 0.0
var _last_possession := -1


## Prefer the side with a substantial skyline near the stadium. Rotating the court with its camera preserves screen controls.
static func skyline_yaw(city: City, anchor: Vector2i, catalog: CityModelCatalog) -> float:
	var best_score := 0.0
	var yaw := 0.0
	var center := anchor + Buildings.size(Buildings.STADIUM) / 2
	for direction: Vector2i in [Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN, Vector2i.RIGHT]:
		var score := 0.0
		var across := Vector2i(-direction.y, direction.x)
		for depth in range(3, SKYLINE_SEARCH + 1):
			var span := ceili(depth * 0.52)
			for side in range(-span, span + 1):
				var cell := center + direction * depth + across * side
				if not city.in_bounds(cell.x, cell.y): continue
				var entry: Dictionary = catalog.entries.get(city.building.atv(cell), {})
				var height := float(entry.get("height", 0.0))
				score += height * height / float(depth + 3)
		if score > best_score:
			best_score = score
			yaw = atan2(-float(direction.x), -float(direction.y))
	return yaw


func build(character: String, explore_camera: Camera3D) -> void:
	camera = Camera3D.new()
	camera.name = "BroadcastCamera"
	camera.top_level = true
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.far = minf(SKYLINE_LIMIT, explore_camera.far)
	camera.environment = explore_camera.environment
	add_child(camera)
	var eye := Vector3(0.8, 8.7, 13.7)
	camera.look_at_from_position(to_global(eye), to_global(eye + Vector3(0, -tan(CAMERA_PITCH), -1)))
	# Frame the playable foreground with headroom for roofs and sky.
	var inverse := camera.global_transform.affine_inverse()
	var minimum := Vector2(INF, INF)
	var maximum := Vector2(-INF, -INF)
	for corner: Vector3 in [Vector3(-5.1, FLOOR, 8.75), Vector3(5.1, FLOOR, 8.75),
			Vector3(-5.1, FLOOR, -8.75), Vector3(5.1, FLOOR, -8.75)]:
		var at := inverse * to_global(corner)
		var slope := Vector2(at.x, at.y) / -at.z
		minimum = minimum.min(slope)
		maximum = maximum.max(slope)
	minimum -= Vector2(0.08, 0.08)
	maximum.x += 0.08
	maximum.y = tan(CAMERA_PITCH + deg_to_rad(15.0))
	_framing = Rect2(minimum, maximum - minimum)
	camera.make_current()

	_build_surface()
	_home = _athlete(character)
	_away = _athlete("woman" if character != "woman" else "man")
	_home_mark = _spot(0.47, PLAYER)
	_away_mark = _spot(0.47, COMPUTER)
	_guide = _box(Vector3.ONE, Vector3.ZERO, _material(WHITE, true))
	_rebound_guide = _box(Vector3.ONE, Vector3.ZERO, _material(GOLD, true))
	_ball = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = Match.BALL_RADIUS
	sphere.height = Match.BALL_RADIUS * 2.0
	_ball.mesh = sphere
	_ball.material_override = _material(Color("#ffc24d"))
	add_child(_ball)
	var stripe := MeshInstance3D.new()
	var seam := TorusMesh.new()
	seam.inner_radius = Match.BALL_RADIUS - 0.006
	seam.outer_radius = Match.BALL_RADIUS + 0.003
	seam.rings = 16
	seam.ring_segments = 8
	stripe.mesh = seam
	stripe.rotation.z = PI / 4.0
	stripe.material_override = _material(Color("#714020"))
	_ball.add_child(stripe)


func fit_camera(stage: Rect2, view_rect: Rect2) -> void:
	if not is_instance_valid(camera) or stage.size.x < 1 or stage.size.y < 1: return
	var fraction := stage.size / view_rect.size
	var aspect := view_rect.size.x / view_rect.size.y
	var height := maxf(_framing.size.y / fraction.y, _framing.size.x / (fraction.x * aspect))
	var projection_size := Vector2(height * aspect, height)
	var offset := (stage.get_center() - view_rect.get_center()) / view_rect.size
	# Set the lens centre so the court is framed in the visible strip of
	# the viewport. Narrow screens get extra sky rather than clipping a rail.
	var center := Vector2(_framing.get_center().x, _framing.position.y + height * fraction.y * 0.5)
	center += Vector2(-offset.x, offset.y) * projection_size
	camera.set_frustum(projection_size.y * CAMERA_NEAR, center * CAMERA_NEAR, CAMERA_NEAR, camera.far)


func draw_match(game: Match, delta: float) -> void:
	var shooting := game.player_shooting()
	var shooter := _home if shooting else _away
	var defender := _away if shooting else _home
	var shoot_mark := _home_mark if shooting else _away_mark
	var defend_mark := _away_mark if shooting else _home_mark
	shooter.position = Vector3(-0.48, FLOOR, Match.LAUNCH_Z + 0.55)
	shooter.rotation.y = -game.aim
	shooter.rotation.z = 0.0
	var dive := game.dive_lean()
	defender.position = Vector3(game.defender_x, FLOOR + absf(dive) * 0.33, Match.DEFENSE_Z - 0.14)
	defender.rotation.z = dive * 1.26
	var lateral := 0.0
	if _last_possession == game.possessions and delta > 0.0:
		lateral = clampf((game.defender_x - _last_defender_x) / delta, -Match.FOOT_SPEED, Match.FOOT_SPEED)
	defender.rotation.y = PI + lateral * 0.12
	shooter.set_motion(0, 0, false)
	defender.set_motion(0.0 if absf(dive) > 0.06 else absf(lateral) / 16.0, 0, false)
	shooter.advance_visual(delta)
	defender.advance_visual(delta)
	shoot_mark.position = shooter.position + Vector3.UP * 0.012
	defend_mark.position = defender.position + Vector3.UP * 0.012
	_ball.position = Vector3(game.ball.x, FLOOR + Match.BALL_RADIUS, game.ball.y)
	var travel := game.ball - _last_ball
	if _last_possession == game.possessions and travel.length_squared() > 0.0000001:
		_ball.rotate(Vector3(travel.y, 0, -travel.x).normalized(), travel.length() / Match.BALL_RADIUS)
	_last_ball = game.ball
	_last_defender_x = game.defender_x
	_last_possession = game.possessions
	_draw_aim(game)


func _draw_aim(game: Match) -> void:
	_guide.visible = game.phase == Match.Phase.AIM and game.player_shooting()
	_rebound_guide.visible = false
	if not _guide.visible: return
	var direction := Vector2(sin(game.aim), -cos(game.aim))
	var side := signf(direction.x) * Match.BOARD_EDGE
	var goal_time := (Match.GOAL_Z - game.ball.y) / direction.y
	var board_time := side / direction.x if absf(direction.x) > 0.001 else INF
	var contact := game.ball + direction * minf(goal_time, board_time)
	_line(_guide, game.ball, contact, 0.042, FLOOR + 0.018)
	if board_time >= goal_time: return
	var onward := Vector2(-direction.x * Match.REBOUND, direction.y).normalized()
	var trail := minf(2.15, (Match.GOAL_Z - contact.y) / onward.y)
	_rebound_guide.visible = true
	_line(_rebound_guide, contact, contact + onward * trail, 0.062, FLOOR + 0.018)


func _build_surface() -> void:
	var stripe := _material(WHITE)
	var clay := _material(Color("#975842"))
	var lane := _material(Color("#ad6e50"))
	var board := _material(Color("#233b39"))
	var edge := _material(Color("#739b8c"))
	var goal_wall := _material(Color("#2a3430"))
	_box(Vector3(10.02, 0.08, 17.4), Vector3(0, FLOOR - 0.04, 0.08), clay)
	_box(Vector3(9.39, 0.015, 14.74), Vector3(0, FLOOR, -0.75), lane)
	for sign_value in [-1, 1]:
		var x := float(sign_value) * (Match.HALF_WIDTH + 0.12)
		_box(Vector3(0.24, 0.58, 16.35), Vector3(x, FLOOR + 0.28, 0.0), board)
		_box(Vector3(0.26, 0.055, 16.35), Vector3(x, FLOOR + 0.59, 0), edge)
		for z in [-6.9, -4.6, -2.3, 0.0, 2.3, 4.6, 6.9]:
			_box(Vector3(0.10, 0.55, 0.083), Vector3(x + float(sign_value) * 0.16, FLOOR + 0.27, z), board)
	for line_z: float in [Match.LAUNCH_Z, 0.0, Match.DEFENSE_Z]:
		_box(Vector3(9.32, 0.012, 0.047), Vector3(0, FLOOR + 0.018, line_z), stripe)
	_spot(0.29, WHITE).position = Vector3(0, FLOOR + 0.014, 0)

	var left := -Match.HALF_WIDTH
	for gate: Vector2 in [Match.WIDE_GATE, Match.NARROW_GATE]:
		var right := gate.x - gate.y * 0.5
		_goal_wall(left, right, goal_wall)
		_build_gate(gate, GOLD if gate == Match.NARROW_GATE else WHITE)
		left = gate.x + gate.y * 0.5
	_goal_wall(left, Match.HALF_WIDTH, goal_wall)


func _goal_wall(left: float, right: float, material: Material) -> void:
	_box(Vector3(right - left, 0.55, 0.23), Vector3((left + right) * 0.5, FLOOR + 0.275, Match.GOAL_Z - 0.08), material)


func _build_gate(gate: Vector2, tint: Color) -> void:
	var material := _material(tint)
	var finish := _material(tint.darkened(0.34))
	for sign_value in [-1, 1]:
		var x := gate.x + float(sign_value) * (gate.y * 0.5 + 0.052)
		_box(Vector3(0.104, 0.90, 0.11), Vector3(x, FLOOR + 0.45, Match.GOAL_Z), material)
	_box(Vector3(gate.y + 0.22, 0.10, 0.13), Vector3(gate.x, FLOOR + 0.92, Match.GOAL_Z), material)
	_box(Vector3(gate.y, 0.015, 0.83), Vector3(gate.x, FLOOR + 0.011, Match.GOAL_Z - 0.37), finish)
	var number := Label3D.new()
	number.text = "1" if gate == Match.WIDE_GATE else "2"
	number.position = Vector3(gate.x, FLOOR + 1.56, Match.GOAL_Z + 0.12)
	number.font_size = 76
	number.outline_size = 14
	number.pixel_size = 0.016
	number.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	number.modulate = tint
	add_child(number)


func _athlete(character: String) -> ExploreActorVisual:
	var actor := ExploreCharacterCatalog.make_visual(character)
	actor.scale = Vector3.ONE * 16.0
	add_child(actor)
	return actor


func _spot(radius: float, color: Color) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = 0.008
	mesh.radial_segments = 24
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _material(color, true)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node


func _box(extent: Vector3, point: Vector3, material: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = extent
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = point
	node.material_override = material
	add_child(node)
	return node


func _line(node: MeshInstance3D, from: Vector2, to: Vector2, width: float, height: float) -> void:
	var middle := (from + to) * 0.5
	var length := to - from
	node.position = Vector3(middle.x, height, middle.y)
	node.rotation.y = -length.angle()
	node.scale = Vector3(maxf(0.001, length.length()), 0.015, width)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	if unshaded: material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material
