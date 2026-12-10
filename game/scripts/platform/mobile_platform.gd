# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Native platform readings and sandbox policy. Physical display readings are
## converted by DisplayLayout, never by individual controls.
class_name MobilePlatform
extends RefCounted

static func is_mobile(environment: Dictionary = {}) -> bool:
	var os_name := String(environment.get("os_name",OS.get_name()))
	return os_name in ["iOS","Android"]

static func is_ios(environment: Dictionary = {}) -> bool:
	return String(environment.get("os_name",OS.get_name())) == "iOS"

## Touch-first presentation follows the platform. A touch-capable computer
## keeps its mouse-and-keyboard presentation until the player uses touch in Explore.
static func uses_touch(environment: Dictionary = {}) -> bool:
	return is_mobile(environment)

## iOS returns to the title when the player closes a city.
static func can_quit_application(environment: Dictionary = {}) -> bool:
	return not is_ios(environment)

## Mobile reports actual hardware, independently of the on-screen keyboard.
## Desktop display servers do not implement Godot's mobile hardware query.
static func has_keyboard(environment: Dictionary = {}) -> bool:
	if environment.has("hardware_keyboard"): return bool(environment.hardware_keyboard)
	return DisplayServer.has_hardware_keyboard() if is_mobile(environment) else true

static func display_readings(window: Window) -> Dictionary:
	var safe := Rect2i()
	var keyboard := 0
	if is_mobile():
		# iOS safe-area values already include screen backing scale. Both this
		# rect and keyboard height are physical pixels (Godot 4.6.1).
		safe = DisplayServer.get_display_safe_area()
		if window != null:
			safe.position -= window.position
		if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
			keyboard = DisplayServer.virtual_keyboard_get_height()
	return {"safe_area_px":safe,"keyboard_height_px":keyboard,"mobile":is_mobile()}

static func configure_file_picker(picker: FileDialog, environment: Dictionary = {}) -> void:
	if picker == null:
		return
	# Prefer the OS picker on every display server that provides one.
	var native_supported := bool(environment.get("native_file_dialog",DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)))
	picker.use_native_dialog = native_supported
	if not is_mobile(environment):
		return
	# Godot's iOS display server (through 4.8) does not provide
	# FEATURE_NATIVE_DIALOG_FILE, so there is no system document picker. Its
	# user:// is Documents, exposed by the Files export options. ACCESS_USERDATA
	# also prevents navigating above the app sandbox in the custom picker.
	picker.access = FileDialog.ACCESS_FILESYSTEM if native_supported else FileDialog.ACCESS_USERDATA
	picker.current_dir = ProjectSettings.globalize_path("user://") if native_supported else "user://"
	# Android's user:// is app-private internal storage the system picker cannot
	# browse; shared and downloaded cities arrive in Downloads.
	if native_supported and String(environment.get("os_name",OS.get_name())) == "Android":
		var downloads := String(environment.get("downloads_dir",OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)))
		if not downloads.is_empty(): picker.current_dir = downloads
	picker.show_hidden_files = false
	picker.hidden_files_toggle_enabled = false

## iOS copies a city another app hands to the game (AirDrop, Mail, "Open in")
## into Documents/Inbox, which the game may read and delete from but not write
## to. Cities found there are moved where the game can use them: .sc2d into the
## saves folder, so they join the Load City list, and classic .sc2 files into
## their own folder for importing. A name already taken gets a number; nothing
## is replaced. Returns the new paths, by name. Other files are left alone.
## Environment keys inbox_dir/saves_dir/received_dir inject folders.
const INBOX_DIR := "user://Inbox"
const RECEIVED_DIR := "user://received"

static func take_incoming_cities(environment: Dictionary = {}) -> PackedStringArray:
	var taken := PackedStringArray()
	if not is_ios(environment): return taken
	var inbox := String(environment.get("inbox_dir",INBOX_DIR))
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(inbox)): return taken
	var targets := {SaveFormat.EXTENSION: String(environment.get("saves_dir",SaveFormat.default_dir())), "sc2": String(environment.get("received_dir",RECEIVED_DIR))}
	var names := Array(DirAccess.get_files_at(ProjectSettings.globalize_path(inbox)))
	names.sort()
	for file_name: String in names:
		var folder := String(targets.get(file_name.get_extension().to_lower(),""))
		if folder.is_empty(): continue
		if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder)) != OK: continue
		var target := folder.path_join(file_name)
		var copy := 2
		while FileAccess.file_exists(target) and copy < 1000:
			target = folder.path_join("%s %d.%s" % [file_name.get_basename(),copy,file_name.get_extension()])
			copy += 1
		if FileAccess.file_exists(target): continue
		var source := inbox.path_join(file_name)
		if DirAccess.rename_absolute(ProjectSettings.globalize_path(source),ProjectSettings.globalize_path(target)) != OK:
			if DirAccess.copy_absolute(ProjectSettings.globalize_path(source),ProjectSettings.globalize_path(target)) != OK: continue
			DirAccess.remove_absolute(ProjectSettings.globalize_path(source))
		taken.append(target)
	return taken

## Where a desktop city picker first opens: Downloads (shared and downloaded
## cities arrive there), then Documents, then home. "" when none exists, which
## leaves the picker's own default. Mobile pickers are set up by
## configure_file_picker instead. Environment key system_dirs injects readings.
static func desktop_picker_start_dir(environment: Dictionary = {}) -> String:
	if is_mobile(environment): return ""
	var candidates: Array = environment.get("system_dirs",[OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS),OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS),OS.get_environment("USERPROFILE" if OS.get_name() == "Windows" else "HOME")])
	for path: String in candidates:
		if not path.is_empty() and DirAccess.dir_exists_absolute(path): return path
	return ""

## First-run presentation. Desktop renders 3D at 75% on a backing scale of 2 or
## more (Retina/200% displays), and Windows/Linux integrated GPUs start on
## Balanced. Environment keys backing_scale/video_adapter_type inject readings.
static func presentation_defaults(environment: Dictionary = {}) -> Dictionary:
	if is_mobile(environment):
		return {"render_quality":"balanced","render_scale":75}
	var os_name := String(environment.get("os_name",OS.get_name()))
	var backing := float(environment["backing_scale"]) if environment.has("backing_scale") else DisplayLayout.screen_backing(DisplayServer.window_get_current_screen())
	var adapter := int(environment["video_adapter_type"]) if environment.has("video_adapter_type") else RenderingServer.get_video_adapter_type()
	var integrated := os_name in ["Windows","Linux","FreeBSD","NetBSD","OpenBSD","BSD"] and adapter == RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU
	return {"render_quality":"balanced" if integrated else "high","render_scale":75 if is_finite(backing) and backing >= 2.0 else 100}

## Only absent presentation preferences receive platform defaults. Explicit
## player quality/resolution choices survive subsequent launches unchanged.
static func read_view_preferences(path: String = ViewPreferences.PATH, environment: Dictionary = {}) -> Dictionary:
	var preferences := ViewPreferences.read(path)
	var stored := ConfigFile.new()
	stored.load(path)
	var defaults := presentation_defaults(environment)
	for key: String in defaults:
		if not stored.has_section_key(ViewPreferences.SECTION,key):
			preferences[key] = defaults[key]
	return preferences
