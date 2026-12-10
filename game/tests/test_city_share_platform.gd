# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The desktop file-manager action is unavailable on phones.
extends "res://tests/test_case.gd"

const PATH := "user://share-platform-fixture/Señora City.sc2d"

func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PATH.get_base_dir()))
	var file := FileAccess.open(PATH,FileAccess.WRITE)
	file.store_buffer(PackedByteArray([83,67,50,68,0,1,2,255]))
	file.close()

func after_each() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH.get_base_dir()))

func test_mobile_has_no_file_manager_to_open() -> void:
	for os_name: String in ["iOS","Android"]:
		check_eq(CitySharePlatform.reveal_file(PATH,{"os_name":os_name}),ERR_UNAVAILABLE,os_name)
