# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## What the Apple exports declare to the system and the stores: purpose
## strings that are never empty, the city document types, the export
## compliance answer and the narrowest file entitlement.
extends "res://tests/test_case.gd"

const AppleExport := preload("res://addons/apple_share/export_plugin.gd")
const CloudExport := preload("res://addons/apple_cloud/export_plugin.gd")

const CITY_TYPE := "com.sierraburkhart.sincitydesertdreams.city"
const CLASSIC_TYPE := "com.sierraburkhart.sincitydesertdreams.classic-city"
const SCRATCH := "user://apple-export-declarations"

## The shape Godot's iOS exporter writes: every purpose key is present, and an
## unset preset field becomes an empty string.
const GENERATED_PLIST := """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleShortVersionString</key>
	<string>$(MARKETING_VERSION)</string>
	<key>ITSAppUsesNonExemptEncryption</key>
	<false/>
	<key>NSCameraUsageDescription</key>
	<string></string>
	<key>NSPhotoLibraryUsageDescription</key>
	<string></string>
	<key>NSMicrophoneUsageDescription</key>
	<string>MICROPHONE</string>
	<key>NSLocalNetworkUsageDescription</key>
	<string>Pairs with a headset.</string>
	<key>NSLocationWhenInUseUsageDescription</key>
	<string>
	</string>
	<key>UIRequiresFullScreen</key>
	<true/>
</dict>
</plist>
"""

const GENERATED_STRINGS := """/* Localized versions of Info.plist keys */
NSCameraUsageDescription = "";
NSMicrophoneUsageDescription = "Aufnahme";
NSPhotoLibraryUsageDescription = "";
CFBundleDisplayName = "SC2D";
"""


func _presets() -> ConfigFile:
	var presets := ConfigFile.new()
	check_eq(presets.load("res://export_presets.cfg"), OK)
	return presets


## Option sections of the three Apple presets, by preset name.
func _apple_options(presets: ConfigFile) -> Dictionary:
	var found := {}
	for section: String in presets.get_sections():
		if section.ends_with(".options"): continue
		if String(presets.get_value(section, "platform", "")) in ["macOS", "iOS"]:
			found[String(presets.get_value(section, "name", ""))] = section + ".options"
	return found


func _remove_scratch() -> void:
	var root := ProjectSettings.globalize_path(SCRATCH)
	for path: String in ["SC2D/de.lproj/InfoPlist.strings", "SC2D/SC2D-Info.plist", "SC2D/de.lproj", "SC2D", "SC2D.xcodeproj", ""]:
		DirAccess.remove_absolute(root.path_join(path))


func after_all() -> void: _remove_scratch()


func test_empty_purpose_strings_are_removed_and_the_rest_is_kept() -> void:
	var removed := PackedStringArray()
	var cleaned: String = AppleExport.strip_empty_purpose_strings(GENERATED_PLIST.replace("MICROPHONE", "Does not record."), removed)
	check_eq(Array(removed), ["NSCameraUsageDescription", "NSPhotoLibraryUsageDescription", "NSLocationWhenInUseUsageDescription"])
	for key: String in removed: check(not cleaned.contains(key), key + " leaves the plist")
	check(cleaned.contains("<key>NSMicrophoneUsageDescription</key>\n\t<string>Does not record.</string>"), "a written purpose string stays")
	check(cleaned.contains("<key>NSLocalNetworkUsageDescription</key>\n\t<string>Pairs with a headset.</string>"))
	check(cleaned.contains("<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>\n\t<key>NSMicrophoneUsageDescription</key>"), "the neighbors of a removed key stay whole")
	check(cleaned.contains("<key>UIRequiresFullScreen</key>\n\t<true/>\n</dict>"))
	check_eq(Array(AppleExport.empty_purpose_strings(cleaned)), [])
	check_eq(Array(AppleExport.empty_purpose_strings(GENERATED_PLIST.replace("MICROPHONE", " "))).size(), 4, "a blank purpose string counts as empty")
	var again := PackedStringArray()
	check_eq(AppleExport.strip_empty_purpose_strings(cleaned, again), cleaned, "a clean plist is left alone")
	check_eq(again.size(), 0)


func test_empty_purpose_translations_are_removed() -> void:
	var removed := PackedStringArray()
	var cleaned: String = AppleExport.strip_empty_purpose_translations(GENERATED_STRINGS, removed)
	check_eq(Array(removed), ["NSCameraUsageDescription", "NSPhotoLibraryUsageDescription"])
	check_eq(cleaned, "/* Localized versions of Info.plist keys */\nNSMicrophoneUsageDescription = \"Aufnahme\";\nCFBundleDisplayName = \"SC2D\";\n")


func test_a_generated_project_is_cleaned_where_the_exporter_wrote_it() -> void:
	_remove_scratch()
	var root := ProjectSettings.globalize_path(SCRATCH)
	check_eq(DirAccess.make_dir_recursive_absolute(root.path_join("SC2D/de.lproj")), OK)
	check_eq(DirAccess.make_dir_recursive_absolute(root.path_join("SC2D.xcodeproj")), OK)
	var plist_path := root.path_join("SC2D/SC2D-Info.plist")
	var strings_path := root.path_join("SC2D/de.lproj/InfoPlist.strings")
	var file := FileAccess.open(plist_path, FileAccess.WRITE)
	file.store_string(GENERATED_PLIST.replace("MICROPHONE", ""))
	file.close()
	file = FileAccess.open(strings_path, FileAccess.WRITE)
	file.store_string(GENERATED_STRINGS)
	file.close()
	var report: Dictionary = AppleExport.clean_ios_project(root.path_join("SC2D.xcodeproj"))
	check_eq(report.get("error", FAILED), OK)
	check_eq(String(report.get("plist", "")), plist_path)
	check_eq(Array(report.get("removed", [])), ["NSCameraUsageDescription", "NSPhotoLibraryUsageDescription", "NSMicrophoneUsageDescription", "NSLocationWhenInUseUsageDescription"])
	check_eq(Array(report.get("remaining", ["unset"])), [])
	var written := FileAccess.get_file_as_string(plist_path)
	check(not written.contains("UsageDescription</key>\n\t<string></string>"), "no empty purpose string is left on disk")
	check(written.contains("NSLocalNetworkUsageDescription"))
	check(not FileAccess.get_file_as_string(strings_path).contains("= \"\";"), "translated purpose strings are cleaned too")
	# The same call on the cleaned project changes nothing.
	var second: Dictionary = AppleExport.clean_ios_project(root.path_join("SC2D.xcodeproj"))
	check_eq(second.get("error", FAILED), OK)
	check_eq(Array(second.get("removed", ["unset"])), [])
	check_eq(FileAccess.get_file_as_string(plist_path), written)
	check_eq(AppleExport.clean_ios_project(root.path_join("Missing.xcodeproj")).get("error", OK), ERR_FILE_NOT_FOUND, "a project with no plist is reported, not ignored")
	_remove_scratch()


func test_the_ios_export_runs_the_cleanup_itself() -> void:
	var methods := {}
	for method: Dictionary in (AppleExport as Script).get_script_method_list(): methods[String(method.name)] = method
	check(methods.has("_end_generate_apple_embedded_project"), "the cleanup runs after Godot writes the Xcode project")
	check(methods.has("_supports_platform"), "Godot calls that step only for plugins that claim the platform")
	var offered := false
	for method: Dictionary in ClassDB.class_get_method_list("EditorExportPlugin", true):
		if String(method.name) == "_end_generate_apple_embedded_project": offered = true
	check(offered, "this engine still offers the step")
	var enabled: PackedStringArray = ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())
	check("res://addons/apple_share/plugin.cfg" in enabled, "the plugin that carries the step is switched on")


func test_the_microphone_purpose_string_is_written_and_true() -> void:
	var presets := _presets()
	var options: String = _apple_options(presets).get("iOS", "")
	check(not options.is_empty(), "iOS preset exists")
	# The engine links the record-permission call, so the store's upload check
	# expects this key; the game never asks for the microphone.
	var microphone := String(presets.get_value(options, "privacy/microphone_usage_description", ""))
	check(microphone.strip_edges().length() >= 20, "the microphone purpose string is a sentence, not \"%s\"" % microphone)
	check(microphone.contains("does not"), "it says the game does not record")
	check_eq(ProjectSettings.get_setting("audio/driver/enable_input", false), false, "audio input stays off, as the purpose string says")


func test_apple_presets_declare_the_city_document_types() -> void:
	var presets := _presets()
	var apple := _apple_options(presets)
	check_eq(apple.size(), 3, "macOS, macOS App Store and iOS")
	for preset_name: String in apple:
		var fragment := String(presets.get_value(apple[preset_name], "application/additional_plist_content", ""))
		var parser := XMLParser.new()
		check_eq(parser.open_buffer(("<dict>" + fragment + "</dict>").to_utf8_buffer()), OK)
		var strings: Array[String] = []
		var keys: Array[String] = []
		var depth := 0
		var balanced := true
		while parser.read() == OK:
			match parser.get_node_type():
				XMLParser.NODE_ELEMENT:
					if not parser.is_empty(): depth += 1
					var element := parser.get_node_name()
					if element in ["key", "string"] and parser.read() == OK and parser.get_node_type() == XMLParser.NODE_TEXT:
						(keys if element == "key" else strings).append(parser.get_node_data())
				XMLParser.NODE_ELEMENT_END:
					depth -= 1
					if depth < 0: balanced = false
		check(balanced and depth == 0, preset_name + " plist content is well formed")
		check(not fragment.contains("\n"), preset_name + " plist content stays on one line for the preset checks")
		for key: String in ["UTExportedTypeDeclarations", "UTImportedTypeDeclarations", "UTTypeConformsTo"]:
			check(key in keys, "%s declares %s" % [preset_name, key])
		check("sc2d" in strings and "sc2" in strings, preset_name + " names both file extensions")
		# A Mac that is asked to open a document while the game is running
		# starts a second copy of the game on the same saved cities, so the
		# Mac builds describe the file types without offering to open them.
		var opens := preset_name == "iOS"
		for key: String in ["CFBundleDocumentTypes", "LSItemContentTypes", "LSHandlerRank"]:
			check_eq(key in keys, opens, "%s %s %s" % [preset_name, "declares" if opens else "leaves out", key])
		check_eq(strings.count(CITY_TYPE), 2 if opens else 1, preset_name + " exports the city type" + (" and opens it" if opens else ""))
		check_eq(strings.count(CLASSIC_TYPE), 2 if opens else 1, preset_name + " imports the classic city type" + (" and opens it" if opens else ""))
		check_eq("Owner" in strings and "Alternate" in strings, opens, preset_name + " owns its own format only")
		check(fragment.find("UTExportedTypeDeclarations") < fragment.find(">sc2d<") and fragment.find(">sc2d<") < fragment.find("UTImportedTypeDeclarations"), preset_name + " exports .sc2d, not .sc2")
		check(fragment.find("UTImportedTypeDeclarations") < fragment.find(">sc2<"), preset_name + " imports .sc2")


func test_mac_app_store_preset_answers_export_compliance_and_reads_only() -> void:
	var presets := _presets()
	var options: String = _apple_options(presets).get("macOS App Store", "")
	check(not options.is_empty(), "Mac App Store preset exists")
	var fragment := String(presets.get_value(options, "application/additional_plist_content", ""))
	check(fragment.contains("<key>ITSAppUsesNonExemptEncryption</key><false/>"), "the Mac upload answers the encryption question like the iOS one")
	# The game opens files the player picks and writes only inside its own folder.
	check_eq(presets.get_value(options, "codesign/entitlements/app_sandbox/files_user_selected", -1), 1, "user-selected files are read-only")


func test_the_icloud_library_ships_only_with_the_feature() -> void:
	check_eq(CloudExport.ships_library(false), false, "no CloudKit code in a build that cannot use it")
	check_eq(CloudExport.ships_library(true), true)
	check_eq(CloudExport.ships_library(null), false)
	check_eq(CloudExport.ships_library("true"), false, "only the boolean setting switches it on")
	check_eq(ProjectSettings.get_setting_with_override("apple_cloud/enabled"), false)
	var presets := _presets()
	var options := _apple_options(presets)
	for name: String in options:
		var section := String(options[name]).trim_suffix(".options")
		var features := String(presets.get_value(section, "custom_features", "")).split(",", false)
		var setting: Variant = ProjectSettings.get_setting_with_override_and_custom_features("apple_cloud/enabled", features)
		check_eq(CloudExport.ships_library(setting), name in ["iOS", "macOS App Store"], name)


## Godot matches each pattern against the path with and without res://, and an
## exclude pattern wins over an include pattern.
func _excluded(path: String, exclude_filter: String) -> bool:
	for pattern: String in exclude_filter.split(",", false):
		if path.matchn(pattern.strip_edges()) or ("res://" + path).matchn(pattern.strip_edges()): return true
	return false


func test_store_packages_leave_out_work_records_and_keep_every_notice() -> void:
	var presets := _presets()
	var checked := 0
	for section: String in presets.get_sections():
		if section.ends_with(".options"): continue
		var preset_name := String(presets.get_value(section, "name", ""))
		if preset_name not in ["macOS", "macOS App Store", "iOS", "Windows x64"]: continue
		checked += 1
		var include := String(presets.get_value(section, "include_filter", ""))
		var exclude := String(presets.get_value(section, "exclude_filter", ""))
		for dropped: String in ["assets/ui/desert-city-splash.prompt.txt", "assets/ui/boot-splash.provenance.json", "assets/ui/city-previews/adaven.provenance.json", "addons/scdd_quest/plugin.gd", "addons/scdd_quest/export_plugin.gd", "addons/apple_share/export_plugin.gd", "tests/test_case.gd"]:
			check(FileAccess.file_exists("res://" + dropped), dropped + " exists in the project")
			check(_excluded(dropped, exclude), "%s leaves out %s" % [preset_name, dropped])
		check(not include.contains(".prompt.txt") and not include.contains("explore_mods/*.md"), preset_name + " does not ask for work records or the mod API guide")
		# Every file a preset asks for by name still ships: licences, notices,
		# the provenance records the licensing text names, catalogs and cities.
		for wanted: String in include.split(",", false):
			if wanted.contains("*"): continue
			check(FileAccess.file_exists("res://" + wanted), "%s asks for %s, which exists" % [preset_name, wanted])
			check(not _excluded(wanted, exclude), "%s still ships %s" % [preset_name, wanted])
		for kept: String in ["legal/COPYING.txt", "legal/NOTICE.txt", "legal/CC-BY-NC-SA-4.0.txt", "legal/PRIVACY.txt", "assets/cities/provenance.json", "assets/drive-in/provenance.json", "assets/audio/provenance.json", "addons/scdd_explore_lua/LUA-LICENSE.txt", "addons/scdd_qr/QUIRC-LICENSE.txt", "addons/scdd_geometry/GODOT-CPP-LICENSE.md", "scripts/xr/xr_session.gd", "scripts/platform/mobile_platform.gd"]:
			check(FileAccess.file_exists("res://" + kept), kept + " exists in the project")
			check(not _excluded(kept, exclude), "%s does not exclude %s" % [preset_name, kept])
		for named: String in ["legal/COPYING.txt", "legal/NOTICE.txt", "legal/CC-BY-NC-SA-4.0.txt", "legal/PRIVACY.txt", "assets/cities/provenance.json"]:
			check_eq(include.split(",").count(named), 1, "%s asks for %s once" % [preset_name, named])
	check_eq(checked, 4, "macOS, macOS App Store, iOS and Windows")
