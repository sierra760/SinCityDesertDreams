# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The Meta Quest export sits beside the Android phone export: its own package,
## OpenXR through Gradle, the "vr" feature that switches OpenXR on, the network
## permissions the headset link needs, the camera permissions for scanning the
## Build device's QR code, and the same files. The phone export,
## desktop OpenXR default and Apple local-network text are checked too.
extends "res://tests/test_case.gd"

const HeadsetManifest := preload("res://addons/scdd_quest/export_plugin.gd")


func _presets() -> ConfigFile:
	var presets := ConfigFile.new()
	check_eq(presets.load("res://export_presets.cfg"), OK)
	return presets


func _section(presets: ConfigFile, name: String) -> String:
	for section: String in presets.get_sections():
		if section.ends_with(".options"): continue
		if presets.get_value(section, "name", "") == name: return section
	return ""


func test_quest_preset_is_an_openxr_gradle_build_with_its_own_package() -> void:
	var presets := _presets()
	var quest := _section(presets, "Meta Quest")
	check(not quest.is_empty(), "Meta Quest preset exists")
	if quest.is_empty(): return
	var options := quest + ".options"
	check_eq(presets.get_value(quest, "platform", ""), "Android")
	check_eq(presets.get_value(quest, "custom_features", ""), "vr", "the vr feature switches OpenXR on")
	check_eq(presets.get_value(options, "xr_features/xr_mode", -1), 1, "XR mode OpenXR")
	check_eq(presets.get_value(options, "gradle_build/use_gradle_build", false), true, "OpenXR needs the Gradle build (its loader is a Gradle dependency)")
	check_eq(presets.get_value(options, "gradle_build/min_sdk", ""), "29", "standalone headsets run Android 10 or later")
	check_eq(presets.get_value(options, "package/unique_name", ""), "org.sincitydesertdreams.vr")
	check_eq(presets.get_value(options, "package/name", ""), "Sin City: Desert Dreams VR")
	check_eq(presets.get_value(options, "architectures/arm64-v8a", false), true)
	for abi: String in ["armeabi-v7a", "x86", "x86_64"]:
		check_eq(presets.get_value(options, "architectures/" + abi, true), false, abi + " is not built")
	for permission: String in ["internet", "access_network_state", "access_wifi_state", "change_wifi_multicast_state"]:
		check_eq(presets.get_value(options, "permissions/" + permission, false), true, permission)
	check_eq(presets.get_value(options, "permissions/camera", false), true, "the headset reads the QR code with its cameras")
	var custom: PackedStringArray = presets.get_value(options, "permissions/custom_permissions", PackedStringArray())
	check(custom.has("horizonos.permission.HEADSET_CAMERA"), "Horizon OS headset camera permission")
	for required: String in HeadsetCamera.PERMISSIONS:
		check(required == "android.permission.CAMERA" or custom.has(required), "every permission the camera asks for is declared: " + required)
	var phone := _section(presets, "Android")
	for key: String in ["include_filter", "exclude_filter", "export_filter"]:
		check_eq(presets.get_value(quest, key, ""), presets.get_value(phone, key, ""), "the headset ships the phone's files: " + key)


func test_phone_preset_hosts_without_becoming_a_headset_build() -> void:
	var presets := _presets()
	var phone := _section(presets, "Android")
	check(not phone.is_empty())
	var options := phone + ".options"
	check_eq(presets.get_value(phone, "custom_features", "x"), "vr_host", "the phone build offers Explore in VR and nothing of the headset's")
	check_eq(presets.get_value(options, "xr_features/xr_mode", -1), 0)
	check_eq(presets.get_value(options, "gradle_build/use_gradle_build", true), false)
	check_eq(presets.get_value(options, "package/unique_name", ""), "org.sincitydesertdreams.game")
	check_eq(presets.get_value(options, "permissions/change_wifi_multicast_state", true), false)
	check_eq(presets.get_value(options, "permissions/camera", true), false, "only the headset uses a camera")
	check_eq(presets.get_value(options, "permissions/custom_permissions", PackedStringArray(["x"])), PackedStringArray())


func test_openxr_is_off_except_for_the_vr_feature() -> void:
	var project := ConfigFile.new()
	check_eq(project.load("res://project.godot"), OK)
	# The editor leaves this line out of project.godot while it holds the default.
	check_eq(project.get_value("xr", "openxr/enabled", false), false, "desktop and phone builds start without OpenXR")
	check_eq(project.get_value("xr", "openxr/enabled.vr", false), true, "the headset build starts OpenXR")
	check_eq(ProjectSettings.get_setting("xr/openxr/enabled"), false, "this desktop run has OpenXR off")
	check_eq(project.get_value("xr", "shaders/enabled", false), true, "stereo shader variants are available")
	check_eq(project.get_value("xr", "openxr/form_factor", -1), 0, "head mounted")
	check_eq(project.get_value("xr", "openxr/view_configuration", -1), 1, "stereo")
	check(int(project.get_value("xr", "openxr/reference_space", -1)) in [1, 2], "stage or local floor")
	check(int(project.get_value("xr", "openxr/foveation_level", 0)) > 0, "fixed foveated rendering")
	check_eq(project.get_value("xr", "openxr/submit_depth_buffer", false), true)
	check_eq(project.get_value("display", "window/handheld/orientation.vr", -1), 0, "the headset runs landscape")
	check_eq(ProjectSettings.get_setting("display/window/handheld/orientation"), 6, "phones keep sensor orientation")


func test_headset_manifest_entries_apply_only_to_vr_presets() -> void:
	check(HeadsetManifest.has_headset_feature("vr"))
	check(HeadsetManifest.has_headset_feature("demo, vr"))
	check(not HeadsetManifest.has_headset_feature(""))
	check(not HeadsetManifest.has_headset_feature("vrx,phone"))
	check(HeadsetManifest.application_contents().contains("android:name=\"com.oculus.supportedDevices\" android:value=\"quest2|questpro|quest3|quest3s\""))
	check(HeadsetManifest.activity_contents().contains("com.oculus.intent.category.VR"))
	check(HeadsetManifest.manifest_contents().contains("android:name=\"android.hardware.camera\" android:required=\"false\""), "the camera is optional")
	var project := ConfigFile.new()
	check_eq(project.load("res://project.godot"), OK)
	check(Array(project.get_value("editor_plugins", "enabled", PackedStringArray())).has("res://addons/scdd_quest/plugin.cfg"), "the manifest exporter is enabled")
	check(Array(project.get_value("editor_plugins", "enabled", PackedStringArray())).has("res://addons/scdd_qr/plugin.cfg"), "the QR reader exporter is enabled")


func test_store_apple_builds_do_not_host_and_the_phone_build_can() -> void:
	var presets := _presets()
	var apple := 0
	for section: String in presets.get_sections():
		if section.ends_with(".options") or not presets.get_value(section, "platform", "") in ["macOS", "iOS"]: continue
		apple += 1
		check(not String(presets.get_value(section, "custom_features", "")).contains("vr_host"),
			"%s leaves Explore in VR out" % presets.get_value(section, "name", section))
		var fragment := String(presets.get_value(section + ".options", "application/additional_plist_content", ""))
		check(not fragment.contains("NSLocalNetworkUsageDescription"),
			"%s asks for no local network access" % presets.get_value(section, "name", section))
	check_eq(apple, 3, "Developer ID, Mac App Store and iOS")
	var store := _section(presets, "macOS App Store")
	check_eq(presets.get_value(store + ".options", "codesign/entitlements/app_sandbox/network_server", true), false, "the sandboxed build accepts no incoming connections")
	check_eq(presets.get_value(store + ".options", "codesign/entitlements/app_sandbox/network_client", false), true, "and still downloads real-world terrain")
	check_eq(presets.get_value(_section(presets, "Android") + ".options", "permissions/internet", false), true, "a phone can host")
