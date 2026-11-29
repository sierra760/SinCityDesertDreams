# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The VR lobby's little world: open desert under the Explore sky, with a
## few mesas on the horizon. It renders into its own SubViewport, which the
## headset sees while no city is being explored; in desktop test mode the
## same picture fills the window.
class_name VrLobbyStage
extends CanvasLayer

const SKY := preload("res://assets/environment/desert_day_sky.tres")
const SAND := Color(.80, .66, .47)
const ROCK := Color(.62, .38, .26)

var viewport: SubViewport
var world: Node3D
var display: TextureRect


func _init() -> void:
	name = "VrLobbyStage"
	layer = -1
	display = TextureRect.new()
	display.name = "LobbyDisplay"
	display.set_anchors_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_SCALE
	display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(display)
	viewport = SubViewport.new()
	viewport.name = "LobbyViewport"
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	viewport.size = Vector2i(1280, 800)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	display.texture = viewport.get_texture()
	world = Node3D.new()
	world.name = "LobbyWorld"
	viewport.add_child(world)
	_build_world()


func _ready() -> void:
	_fit()
	get_viewport().size_changed.connect(_fit)


func _fit() -> void:
	var window := get_viewport().get_visible_rect().size
	if window.x >= 1 and window.y >= 1: viewport.size = Vector2i(window)


func show_stage(on: bool) -> void:
	visible = on
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED


func _build_world() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = SKY
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy = .8
	var setting := WorldEnvironment.new()
	setting.environment = environment
	world.add_child(setting)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-48.0), deg_to_rad(35.0), 0)
	sun.light_energy = 1.1
	world.add_child(sun)
	var ground := MeshInstance3D.new()
	ground.name = "Sand"
	var plane := PlaneMesh.new()
	plane.size = Vector2(240, 240)
	ground.mesh = plane
	ground.material_override = _material(SAND)
	world.add_child(ground)
	# Mesas a few kilometres out, so there is a horizon to stand against.
	var mesas := [[Vector3(-60, 0, -110), 22.0, 6.0], [Vector3(40, 0, -130), 30.0, 8.0],
		[Vector3(110, 0, -40), 18.0, 5.0], [Vector3(-120, 0, 30), 26.0, 7.0]]
	for entry: Array in mesas:
		var mesa := MeshInstance3D.new()
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = float(entry[1])*.8
		cylinder.bottom_radius = float(entry[1])
		cylinder.height = float(entry[2])
		cylinder.radial_segments = 9
		mesa.mesh = cylinder
		mesa.material_override = _material(ROCK)
		mesa.position = (entry[0] as Vector3)+Vector3.UP*float(entry[2])*.5
		world.add_child(mesa)


static func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 1.0
	return material
