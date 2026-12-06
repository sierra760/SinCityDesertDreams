# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The six authored masts point inward and light the bowl whenever Night Mode
## is on. Kept outside the building mesh batches so the fixtures can fade.
extends Node3D

const MASTS := [3, 9, 17, 25, 33, 41]
const LAMP_COLOR := Color("#fff2d9")
const ENERGY := 0.75
var _rigs: Dictionary = {}
var _panel_material := StandardMaterial3D.new()


func _ready() -> void:
	_panel_material.albedo_color = LAMP_COLOR
	_panel_material.emission_enabled = true
	_panel_material.emission = LAMP_COLOR


func refresh(lots: Dictionary, building_pose: Transform3D) -> void:
	for id: int in _rigs.keys():
		if lots.has(id): continue
		_remove(id)
	for id: int in lots:
		if _rigs.has(id): continue
		var lot: Node3D = lots[id]
		if not is_instance_valid(lot) or not lot.has_meta("authored_transform"): continue
		_add_rig(id, building_pose * (lot.get_meta("authored_transform") as Transform3D))


func set_amount(amount: float) -> void:
	_panel_material.emission_energy_multiplier = 1.4 * amount
	for rig: Node3D in _rigs.values():
		for child: Node3D in rig.get_children():
			if child is SpotLight3D: child.light_energy = ENERGY * amount


func clear() -> void:
	for id: int in _rigs.keys(): _remove(id)


func _remove(id: int) -> void:
	var rig: Node3D = _rigs[id]
	remove_child(rig)
	rig.queue_free()
	_rigs.erase(id)


func _add_rig(id: int, stadium_pose: Transform3D) -> void:
	var rig := Node3D.new()
	add_child(rig)
	rig.global_transform = stadium_pose
	_rigs[id] = rig
	var lens := BoxMesh.new()
	lens.size = Vector3(2.45, 2.10, 0.045)
	for index: int in MASTS:
		var angle := TAU * index / 48.0
		var housing := Vector3(27.7 * cos(angle), 13.85, -27.7 * 0.88 * sin(angle))
		var inward := Vector3(-housing.x, 0, -housing.z).normalized()
		var point := housing + inward * 0.33
		var panel := MeshInstance3D.new()
		panel.name = "StadiumLens%d" % index
		panel.mesh = lens
		panel.material_override = _panel_material
		panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var beam := SpotLight3D.new()
		beam.name = "StadiumBeam%d" % index
		beam.light_color = LAMP_COLOR
		beam.spot_range = 3.5
		beam.spot_angle = 39.0
		beam.spot_angle_attenuation = 0.62
		beam.distance_fade_enabled = true
		beam.distance_fade_begin = 24.0
		beam.distance_fade_length = 16.0
		beam.transform = Transform3D(Basis.looking_at(Vector3(0, 0.32, 0) - point), point)
		rig.add_child(beam)
		# Lights ignore scale. Attach the lens to the scaled rig so it
		# keeps the same size as the vertical mast housing.
		panel.transform = Transform3D(Basis.looking_at(inward), point)
		rig.add_child(panel)
