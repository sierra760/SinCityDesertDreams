# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Real-world terrain is imported on a worker thread. A single-threaded Web
## build starts the thread but never runs it, so the import would wait for
## ever; there New City offers procedural terrain only.
extends "res://tests/exploration/async_test_case.gd"

const Fake = preload("res://tests/real_world/fake_terrain_transport.gd")
const FakeMap = preload("res://tests/real_world/fake_map_backend.gd")

var dialog: NewCityDialog
var fake: RefCounted
var maps: RefCounted


func before_each() -> void:
	root.size = Vector2i(1280, 900)
	dialog = NewCityDialog.new()
	fake = Fake.new()
	fake.install_flat_objects()
	dialog.terrain_transport_factory = fake.make_transport
	maps = FakeMap.new()
	dialog.terrain_dialog.basemap.request_factory = maps.factory
	dialog.terrain_dialog.basemap.configure_disk("")
	dialog.terrain_dialog.place_search.request_factory = maps.factory
	dialog.terrain_dialog.map_config.request_factory = maps.factory
	dialog.terrain_dialog.map_config.configure_cache("")
	root.add_child(dialog)


func after_each() -> void:
	dialog.close()
	if dialog.terrain_importer != null:
		dialog.terrain_importer.suspend()
		while not dialog.terrain_importer.is_drained(): await process_frame
	dialog.free()


func test_desktop_offers_real_world_terrain() -> void:
	check(dialog.real_world_available, "this build has threads")
	dialog.open()
	await process_frame
	check(dialog.source_choice.is_visible_in_tree(), "the terrain source can be chosen")
	dialog.set_source("real_world")
	check_eq(dialog.source, "real_world")


func test_a_build_without_threads_offers_procedural_terrain_only() -> void:
	dialog.real_world_available = false
	dialog.open()
	await process_frame
	check(not dialog.source_choice.is_visible_in_tree(), "no terrain source picker")
	dialog.set_source("real_world")
	check_eq(dialog.source, "procedural", "real-world terrain cannot be chosen")
	check(dialog.generate_button.is_visible_in_tree(), "procedural terrain stays available")
	check(not dialog.import_button.is_visible_in_tree())
