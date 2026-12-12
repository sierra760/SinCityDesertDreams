# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Release identity and platform settings that the Godot editor may silently
## rewrite: one version everywhere, supported minimum systems, Android Back,
## the boot splash and iOS audio mixing.
extends "res://tests/test_case.gd"

const VERSION_KEYS := {
	"macOS": ["application/short_version"],
	"iOS": ["application/short_version"],
	"Windows Desktop": ["application/file_version", "application/product_version"],
	"Android": ["version/name"],
}


func _presets() -> ConfigFile:
	var presets := ConfigFile.new()
	check_eq(presets.load("res://export_presets.cfg"), OK)
	return presets


func test_only_desktop_and_mobile_export_presets_are_configured() -> void:
	var presets := _presets()
	var names := PackedStringArray()
	for section: String in presets.get_sections():
		if not presets.has_section_key(section, "platform"): continue
		names.append(presets.get_value(section, "name", ""))
	check_eq(names, PackedStringArray(["macOS", "Windows x64", "Linux", "iOS", "Android", "macOS App Store", "Meta Quest"]))
	check(not presets.has_section_key("runnable_presets", "Web"), "the editor has no Web run target")


func test_every_preset_reports_the_project_version() -> void:
	var version := String(ProjectSettings.get_setting("application/config/version", ""))
	check(not version.is_empty(), "project.godot names the version")
	var presets := _presets()
	var seen := {}
	for section: String in presets.get_sections():
		var platform := String(presets.get_value(section, "platform", ""))
		if not VERSION_KEYS.has(platform): continue
		seen[platform] = true
		for key: String in VERSION_KEYS[platform]:
			var value := String(presets.get_value(section + ".options", key, ""))
			# Blank fields fall back to application/config/version at export.
			check(value.is_empty() or value == version, "%s %s is %s, not %s" % [platform, key, value, version])
		var path := String(presets.get_value(section, "export_path", ""))
		if path.contains("-v"): check(path.contains("-v" + version), "%s export name carries %s" % [platform, version])
	check_eq(seen.size(), VERSION_KEYS.size(), "every versioned preset was checked")


## Apple's build number (CFBundleVersion) counts uploads and is not the
## version players see. A blank field would fall back to the project version,
## and the stores take each build number once, so the second upload of a
## version would be refused. tools/set_apple_build_number.py raises all three.
func test_apple_presets_share_a_build_number_apart_from_the_version() -> void:
	var version := String(ProjectSettings.get_setting("application/config/version", ""))
	var presets := _presets()
	var whole_number := RegEx.create_from_string("^[1-9][0-9]*$")
	var builds := {}
	var checked := 0
	for section: String in presets.get_sections():
		if section.ends_with(".options"): continue
		if String(presets.get_value(section, "platform", "")) not in ["macOS", "iOS"]: continue
		checked += 1
		var preset_name := String(presets.get_value(section, "name", ""))
		var build := String(presets.get_value(section + ".options", "application/version", ""))
		check(whole_number.search(build) != null, "%s build number is a whole number, not \"%s\"" % [preset_name, build])
		check(build != version, "%s build number is not the version" % preset_name)
		builds[build] = true
	check_eq(checked, 3, "macOS, macOS App Store and iOS")
	check_eq(builds.size(), 1, "the Apple presets carry the same build number: %s" % str(builds.keys()))


func test_minimum_systems_can_start_the_renderer() -> void:
	var presets := _presets()
	for section: String in presets.get_sections():
		if presets.get_value(section, "platform", "") != "macOS": continue
		var intel := String(presets.get_value(section + ".options", "application/min_macos_version_x86_64", ""))
		# The Mobile renderer runs through Vulkan/MoltenVK on Intel Macs.
		check(intel.naturalnocasecmp_to("10.15") >= 0, "Intel macOS minimum is at least 10.15, not " + intel)
		# The bundled native libraries (geometry, Lua, sharing, iCloud) are built
		# for macOS 12, and Godot 4.8's Apple Silicon slice for macOS 13. A lower
		# advertised minimum installs on systems where the app cannot launch.
		check(intel.naturalnocasecmp_to("12.0") >= 0, "Intel macOS minimum covers the native libraries (12.0), not " + intel)
		var silicon := String(presets.get_value(section + ".options", "application/min_macos_version_arm64", ""))
		check(silicon.naturalnocasecmp_to("13.0") >= 0, "%s Apple Silicon minimum covers the Godot 4.8 engine (13.0), not %s" % [presets.get_value(section, "name", ""), silicon])


func test_platform_project_settings() -> void:
	check_eq(ProjectSettings.get_setting("application/config/name.ios", ""), "Sin City", "iOS uses the short Home Screen name")
	check_eq(ProjectSettings.get_setting("application/config/quit_on_go_back", true), false, "Android Back reaches the game")
	check_eq(ProjectSettings.get_setting("display/window/energy_saving/keep_screen_on", true), false, "the game decides when to keep the display awake")
	check_eq(ProjectSettings.get_setting("audio/general/ios/mix_with_others", false), true, "iOS mixes with the player's own audio")
	# An iPad left the default Ambient session silent while the game was mixing sound.
	check_eq(ProjectSettings.get_setting("audio/general/ios/session_category", 0), 3, "iOS uses the Playback audio session")
	check_eq(ProjectSettings.get_setting("application/boot_splash/stretch_mode", -1), RenderingServer.SPLASH_STRETCH_MODE_COVER, "the splash fills the window without stretching the picture")
	var splash: Color = ProjectSettings.get_setting("application/boot_splash/bg_color", Color.BLACK)
	var presets := _presets()
	for section: String in presets.get_sections():
		if presets.get_value(section, "platform", "") == "Android":
			check_eq(presets.get_value(section + ".options", "screen/background_color", Color.BLACK), splash, "Android starts on the splash teal, not black")
