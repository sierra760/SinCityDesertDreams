# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Export delivery records are consumed by the actual EditorExportPlugin callback.
extends "res://tests/test_case.gd"
const Exporter := preload("res://addons/scdd_geometry/export_plugin.gd")

func _plan(features: PackedStringArray) -> Dictionary:
	var exporter_script: Script = Exporter
	if not exporter_script.has_method("export_plan"): return {}
	return exporter_script.call("export_plan", features)

func test_unsupported_native_targets_do_not_ship_kernel() -> void:
	for features: PackedStringArray in [
		PackedStringArray(["linux", "x86_64"]), PackedStringArray(["android", "x86_64"]), PackedStringArray(["android", "arm32"])]:
		check_eq(_plan(features), {}, "unsupported export has no native delivery: %s" % str(features))

func test_existing_native_export_delivery_is_preserved() -> void:
	check_eq(_plan(["macos", "arm64"]), {"library": "res://addons/scdd_geometry/bin/libSCDDGeometry.dylib", "tags": PackedStringArray(["macos"]), "embedded_framework": false}, "macOS ships dylib")
	check_eq(_plan(["windows", "x86_64"]), {"library": "res://addons/scdd_geometry/bin/SCDDGeometry.windows.x86_64.dll", "tags": PackedStringArray(["windows", "x86_64"]), "embedded_framework": false}, "Windows ships x86_64 DLL")
	check_eq(_plan(["ios", "arm64"]), {"library": "res://addons/scdd_geometry/bin/SCDDGeometry.framework", "tags": PackedStringArray(["ios"]), "embedded_framework": true}, "iOS embeds its framework")
	check_eq(_plan(["windows", "arm64"]), {}, "Windows ARM has no x86_64 kernel")

func test_android_arm64_ships_its_shared_object() -> void:
	# Phones and standalone headsets (the Quest preset adds the "vr" feature).
	for features: PackedStringArray in [PackedStringArray(["android", "arm64"]), PackedStringArray(["android", "arm64", "vr"])]:
		check_eq(_plan(features), {"library": "res://addons/scdd_geometry/bin/libSCDDGeometry.android.arm64.so", "tags": PackedStringArray(["android", "arm64"]), "embedded_framework": false}, "Android arm64 ships the kernel: %s" % str(features))
	var config := ConfigFile.new()
	check_eq(config.load("res://addons/scdd_geometry/scdd_geometry.cfg"), OK)
	var library: String = config.get_value("libraries", "android.arm64", "")
	check_eq(library, "res://addons/scdd_geometry/bin/libSCDDGeometry.android.arm64.so", "the config names the Android library")
	check(FileAccess.file_exists(library), "the Android library is built")
	var lua := ConfigFile.new()
	check_eq(lua.load("res://addons/scdd_explore_lua/scdd_explore_lua.cfg"), OK)
	var lua_library: String = lua.get_value("libraries", "android.arm64", "")
	check(FileAccess.file_exists(lua_library), "the Android Lua runtime is built and named")
