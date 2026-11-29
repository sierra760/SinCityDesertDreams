# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Shows the VR headset's explorer on the Build device's minimap, from the
## positions the link reports.
class_name CompanionExplorerMarker
extends Node

## The view whose minimap shows the marker (MiniMap matches on it).
var view: CityView3D
var link: CompanionLinkHost


func _enter_tree() -> void:
	add_to_group(MiniMap.EXPLORE_MARKER_GROUP)


## {position: map point, heading: unit map direction, remote: true}, or {}
## while no headset explores.
func minimap_marker() -> Dictionary:
	if not is_instance_valid(link) or not link.is_exploring():
		return {}
	var pose := link.last_pose()
	if pose.is_empty():
		return {}
	var at: Vector3 = pose.position
	var heading := float(pose.heading)
	return {"position": Vector2(at.x, at.z), "heading": Vector2(-sin(heading), -cos(heading)), "remote": true}
