# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Delivers the QR reader library beside the executable (macOS, Windows) or
## in the package's lib/arm64-v8a (Android), with quirc's license in every
## export, as the Lua runtime does.
@tool
extends EditorExportPlugin

const BASE := "res://addons/scdd_qr/"

func _get_name() -> String: return "SCDDQr"

## The library and feature tags for an export, or {} where none is built.
static func export_plan(features: PackedStringArray) -> Dictionary:
	if "windows" in features and "x86_64" in features:
		return {"library": BASE + "bin/SCDDQr.windows.x86_64.dll", "tags": PackedStringArray(["windows", "x86_64"])}
	if "android" in features and "arm64" in features:
		return {"library": BASE + "bin/libSCDDQr.android.arm64.so", "tags": PackedStringArray(["android", "arm64"])}
	if "macos" in features:
		return {"library": BASE + "bin/libSCDDQr.dylib", "tags": PackedStringArray(["macos"])}
	return {}

func _export_begin(features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
	add_file(BASE + "QUIRC-LICENSE.txt", FileAccess.get_file_as_bytes(BASE + "QUIRC-LICENSE.txt"), false)
	var plan := export_plan(features)
	if plan.is_empty() or not FileAccess.file_exists(plan.library): return
	add_file(BASE + "scdd_qr.cfg", FileAccess.get_file_as_bytes(BASE + "scdd_qr.cfg"), false)
	add_shared_object(plan.library, plan.tags, "")

func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	# Libraries are delivered as shared objects, never inside the PCK.
	if path.begins_with(BASE + "bin/"): skip()
