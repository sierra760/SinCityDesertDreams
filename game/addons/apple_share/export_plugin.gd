# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Finishes Apple bundle metadata before Xcode or Godot signs the app.
## For the iOS Xcode project, Godot writes every camera, photo-library and
## microphone purpose key into the iOS Info.plist, empty when the preset field
## is empty, and the store refuses an upload with an empty purpose string. The
## empty ones are removed here as part of the export itself, before Xcode
## builds or archives the project.
@tool
extends EditorExportPlugin

func _get_name() -> String: return "SCDDAppleShare"

## Godot calls the project-generation step only for plugins that claim the platform.
func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform.get_os_name() in ["iOS", "macOS"]

## Runs after Godot writes the Xcode project and before any build or archive.
func _end_generate_apple_embedded_project(path: String, _will_build_archive: bool) -> void:
	var report := clean_ios_project(path)
	if int(report.error) != OK:
		push_error("iOS export: could not check the purpose strings in %s (%s). Run tools/clean_ios_usage_descriptions.py on the export before archiving." % [report.plist, error_string(int(report.error))])
		return
	var removed: PackedStringArray = report.removed
	if not removed.is_empty(): print("iOS export: removed empty purpose strings: " + ", ".join(removed))
	var remaining: PackedStringArray = report.remaining
	if not remaining.is_empty(): push_error("iOS export: empty purpose strings remain in %s: %s" % [report.plist, ", ".join(remaining)])

## Cleans the Info.plist and its translations of the Xcode project Godot wrote
## for `export_path` (the .xcodeproj the preset names). Returns the plist path,
## the keys removed, any empty purpose key still present and an Error.
static func clean_ios_project(export_path: String) -> Dictionary:
	var binary := export_path.get_file().get_basename()
	var source_dir := export_path.get_base_dir().path_join(binary)
	var plist_path := source_dir.path_join(binary + "-Info.plist")
	if not FileAccess.file_exists(plist_path) and export_path.is_relative_path():
		# The editor resolves a relative export path against the project folder.
		source_dir = ProjectSettings.globalize_path("res://").path_join(source_dir).simplify_path()
		plist_path = source_dir.path_join(binary + "-Info.plist")
	var report := {"plist": plist_path, "removed": PackedStringArray(), "remaining": PackedStringArray(), "error": OK}
	if not FileAccess.file_exists(plist_path):
		report.error = ERR_FILE_NOT_FOUND
		return report
	var removed := PackedStringArray()
	var plist := FileAccess.get_file_as_string(plist_path)
	var cleaned := strip_empty_purpose_strings(plist, removed)
	if cleaned != plist:
		report.error = _rewrite(plist_path, cleaned)
		if int(report.error) != OK: return report
	for folder: String in DirAccess.get_directories_at(source_dir):
		var strings_path := source_dir.path_join(folder).path_join("InfoPlist.strings")
		if not folder.ends_with(".lproj") or not FileAccess.file_exists(strings_path): continue
		var translated := PackedStringArray()
		var strings := FileAccess.get_file_as_string(strings_path)
		var kept := strip_empty_purpose_translations(strings, translated)
		if kept == strings: continue
		report.error = _rewrite(strings_path, kept)
		if int(report.error) != OK: return report
		for key: String in translated:
			if key not in removed: removed.append(key)
	report.removed = removed
	report.remaining = empty_purpose_strings(FileAccess.get_file_as_string(plist_path))
	return report

## The plist text without the purpose keys whose string is empty or blank;
## their names are appended to `removed`. Everything else is kept byte for byte.
static func strip_empty_purpose_strings(plist: String, removed: PackedStringArray) -> String:
	var cleaned := plist
	var matches := _empty_purpose_pattern().search_all(plist)
	matches.reverse()
	for found: RegExMatch in matches:
		cleaned = cleaned.substr(0, found.get_start()) + cleaned.substr(found.get_end())
	matches.reverse()
	for found: RegExMatch in matches: removed.append(found.get_string(1))
	return cleaned

## Names of the purpose keys in a plist whose string is empty or blank.
static func empty_purpose_strings(plist: String) -> PackedStringArray:
	var empty := PackedStringArray()
	for found: RegExMatch in _empty_purpose_pattern().search_all(plist): empty.append(found.get_string(1))
	return empty

## An InfoPlist.strings text without the lines that translate a purpose key to nothing.
static func strip_empty_purpose_translations(strings: String, removed: PackedStringArray) -> String:
	var pattern := RegEx.create_from_string("(?m)^[ \\t]*\"?(\\w+UsageDescription)\"?[ \\t]*=[ \\t]*\"\\s*\";[ \\t]*\\r?\\n?")
	for found: RegExMatch in pattern.search_all(strings): removed.append(found.get_string(1))
	return pattern.sub(strings, "", true)

static func _empty_purpose_pattern() -> RegEx:
	return RegEx.create_from_string("[ \\t]*<key>(\\w+UsageDescription)</key>\\s*(?:<string>\\s*</string>|<string\\s*/>)[ \\t]*\\r?\\n?")

static func _rewrite(path: String, text: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	file.store_string(text)
	file.close()
	return OK

func _export_begin(features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
	if "macos" not in features and "ios" not in features: return
	var config := "res://addons/apple_share/apple_share.cfg"
	add_file(config,FileAccess.get_file_as_bytes(config),false)
	var notice := "res://addons/apple_share/GODOT-CPP-LICENSE.md"
	add_file(notice,FileAccess.get_file_as_bytes(notice),false)
	if "ios" in features:
		add_ios_embedded_framework("res://addons/apple_share/bin/SCDDNativeShare.framework")
	else:
		add_shared_object("res://addons/apple_share/bin/libSCDDNativeShare.dylib",PackedStringArray(["macos"]),"")
		# Keep the on-disk bundle name and give macOS a separate display name.
		add_shared_object("res://addons/apple_share/macos/InfoPlist.strings", PackedStringArray(["macos"]), "Contents/Resources/en.lproj")

func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	# Native binaries belong beside the executable, never inside the PCK.
	if path.begins_with("res://addons/apple_share/bin/"): skip()
