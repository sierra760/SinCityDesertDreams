# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Where "Show File" leads on each platform. A browser has no file manager:
## its copy is handed to the browser's own download instead.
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

func test_browser_downloads_the_exact_share_copy() -> void:
	var downloads: Array = []
	var downloader := func(bytes: PackedByteArray, file_name: String) -> void: downloads.append([bytes,file_name])
	for features: Array in [["web"],["web","web_android"],["web","web_ios"]]:
		downloads.clear()
		var error := CitySharePlatform.reveal_file(PATH,{"os_name":"Web","features":features,"download":downloader})
		check_eq(error,OK,"a browser offers the copy as a download (%s)" % [features])
		check_eq(downloads.size(),1,"one download per request")
		if downloads.size() != 1: continue
		check_eq(downloads[0][0],FileAccess.get_file_as_bytes(PATH),"the download carries the share copy's exact bytes")
		check_eq(downloads[0][1],"Señora City.sc2d","the download keeps the city's file name")

func test_browser_reports_a_missing_copy() -> void:
	var downloads: Array = []
	var downloader := func(bytes: PackedByteArray, file_name: String) -> void: downloads.append([bytes,file_name])
	var error := CitySharePlatform.reveal_file("user://share-platform-fixture/missing.sc2d",{"os_name":"Web","features":["web"],"download":downloader})
	check_ne(error,OK,"a missing copy is reported, not downloaded empty")
	check(downloads.is_empty())

func test_mobile_has_no_file_manager_to_open() -> void:
	for os_name: String in ["iOS","Android"]:
		check_eq(CitySharePlatform.reveal_file(PATH,{"os_name":os_name,"features":[]}),ERR_UNAVAILABLE,os_name)
