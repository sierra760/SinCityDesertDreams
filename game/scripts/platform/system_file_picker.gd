# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## File selection through the operating system. Returns an Error
## if the picker cannot open. A completion receives (path, error, temporary).
## An empty path with OK means Cancel. The caller owns any temporary copy.
class_name SystemFilePicker
extends RefCounted

enum Kind {CLASSIC_CITY, SAVED_CITY, PACK_FILE, PACK_FOLDER}

const IOS_CLASS := &"SCDDNativeDocumentPicker"

var _last_directory := ""


func open(kind: Kind, window: Window, completed: Callable) -> Error:
	if MobilePlatform.is_ios(): return _open_ios(kind, completed)
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE): return ERR_UNAVAILABLE

	var title: String
	var filters := PackedStringArray()
	var mode := DisplayServer.FILE_DIALOG_MODE_OPEN_FILE
	match kind:
		Kind.CLASSIC_CITY:
			title = "Import Classic City"
			# Classic files can have other extensions or no extension.
			filters = PackedStringArray(["*.sc2;Classic city", "*.*;All files"])
		Kind.SAVED_CITY:
			title = "Open Saved City"
			filters = PackedStringArray(["*.sc2d;Desert Dreams city"])
		Kind.PACK_FILE:
			title = "Add a pack file"
			filters = PackedStringArray(["*.scddmod,*.zip;Explore mod pack"])
		Kind.PACK_FOLDER:
			title = "Add a pack folder"
			mode = DisplayServer.FILE_DIALOG_MODE_OPEN_DIR

	var start := _last_directory if not _last_directory.is_empty() else start_directory()
	return DisplayServer.file_dialog_show(title, start, "", false, mode, filters,
		_on_native_selection.bind(completed, mode), window.get_window_id())


static func start_directory(environment: Dictionary = {}) -> String:
	var os_name := String(environment.get("os_name", OS.get_name()))
	if os_name == "Android":
		return String(environment.get("downloads_dir", OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS, true)))
	return MobilePlatform.desktop_picker_start_dir(environment)


func _on_native_selection(accepted: bool, paths: PackedStringArray, _filter: int, completed: Callable, mode: DisplayServer.FileDialogMode) -> void:
	var path := paths[0] if accepted and not paths.is_empty() else ""
	if path.is_absolute_path() and not path.begins_with("content://"):
		_last_directory = path if mode == DisplayServer.FILE_DIALOG_MODE_OPEN_DIR else path.get_base_dir()
	completed.call_deferred(path, OK, false)


func _open_ios(kind: Kind, completed: Callable) -> Error:
	if kind not in [Kind.CLASSIC_CITY, Kind.SAVED_CITY]: return ERR_UNAVAILABLE
	if not ClassDB.class_exists(IOS_CLASS):
		var config := CitySharePlatform.CONFIG
		if not FileAccess.file_exists(config): return ERR_UNAVAILABLE
		var status := GDExtensionManager.load_extension(config)
		if status not in [GDExtensionManager.LOAD_STATUS_OK, GDExtensionManager.LOAD_STATUS_ALREADY_LOADED]:
			return ERR_UNAVAILABLE
	if not ClassDB.class_exists(IOS_CLASS): return ERR_UNAVAILABLE
	var picker: RefCounted = ClassDB.instantiate(IOS_CLASS)
	return picker.call("open_document", kind == Kind.SAVED_CITY, func(path: String, error: Error) -> void:
		completed.call(path, error, error == OK and not path.is_empty()))


static func remove_temporary_copy(path: String) -> void:
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(path.get_base_dir())
