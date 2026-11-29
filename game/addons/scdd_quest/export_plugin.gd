# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Android manifest entries for standalone headsets, added only to presets with
## the "vr" custom feature (the Meta Quest preset). Godot's OpenXR exporter
## already adds the OpenXR permissions, runtime queries, the head-tracking
## feature and the immersive launch intent; these are the device list and the
## headset launcher category it does not write. Godot applies plugin manifest
## entries in Gradle builds only, which OpenXR exports need anyway (the OpenXR
## loader is a Gradle dependency).
@tool
extends EditorExportPlugin

const FEATURE := "vr"
## Headsets the build is offered to.
const DEVICES := "quest2|questpro|quest3|quest3s"

func _get_name() -> String: return "SCDDStandaloneHeadset"

func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform.get_os_name() == "Android"

func _headset_preset() -> bool:
	var preset := get_export_preset()
	if preset == null: return false
	return has_headset_feature(preset.get_custom_features())

## True when a preset's comma-separated custom features include "vr".
static func has_headset_feature(custom_features: String) -> bool:
	for feature: String in custom_features.split(",", false):
		if feature.strip_edges() == FEATURE: return true
	return false

func _get_android_manifest_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return manifest_contents() if _headset_preset() else ""

func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return application_contents() if _headset_preset() else ""

func _get_android_manifest_activity_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return activity_contents() if _headset_preset() else ""

## Inside <manifest>: the camera permission (QR scanning) would otherwise
## imply a required camera and keep the build from headsets without camera
## access; scanning is optional.
static func manifest_contents() -> String:
	return "    <uses-feature android:name=\"android.hardware.camera\" android:required=\"false\" />\n"

## Inside <application>: the headsets the store and launcher offer it to.
static func application_contents() -> String:
	return "        <meta-data android:name=\"com.oculus.supportedDevices\" android:value=\"%s\" />\n" % DEVICES

## Inside the game <activity>: launch it as an immersive headset app.
static func activity_contents() -> String:
	return "            <intent-filter>\n" \
		+ "                <action android:name=\"android.intent.action.MAIN\" />\n" \
		+ "                <category android:name=\"com.oculus.intent.category.VR\" />\n" \
		+ "            </intent-filter>\n"
