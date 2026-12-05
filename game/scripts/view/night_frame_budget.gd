# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Main-thread work shared by the lights and shows while Build stays live.
extends RefCounted

const SLICE_USEC := 2400
var active := true
var _tree: SceneTree
var _end := Time.get_ticks_usec() + SLICE_USEC


func _init(tree: SceneTree) -> void:
	_tree = tree


func due() -> bool:
	return Time.get_ticks_usec() >= _end


func next_frame() -> bool:
	await _tree.process_frame
	_end = Time.get_ticks_usec() + SLICE_USEC
	return active
