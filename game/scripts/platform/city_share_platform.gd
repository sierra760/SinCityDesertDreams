# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The system share sheet, through an optional Apple extension. Builds without
## it offer the same playable file in the file manager (Files on iOS), or as
## a download in a browser.
class_name CitySharePlatform
extends RefCounted

const CONFIG := "res://addons/apple_share/apple_share.cfg"
var native: RefCounted

func _init() -> void:
	if OS.get_name() not in ["macOS","iOS"] or DisplayServer.get_name() == "headless": return
	if not ClassDB.class_exists("SCDDNativeShare"):
		var status := GDExtensionManager.load_extension(CONFIG)
		if status not in [GDExtensionManager.LOAD_STATUS_OK,GDExtensionManager.LOAD_STATUS_ALREADY_LOADED]: return
	if ClassDB.class_exists("SCDDNativeShare"): native = ClassDB.instantiate("SCDDNativeShare")

func available() -> bool:
	return native != null and bool(native.call("is_available"))

func busy() -> bool:
	return native != null and bool(native.call("is_busy"))

func share_file(path: String, title: String, message: String) -> Error:
	if not available(): return ERR_UNAVAILABLE
	return native.call("share_file",ProjectSettings.globalize_path(path),title,message)

func completion() -> int:
	return int(native.call("completion_status")) if native != null else -2

## Show the copy in the file manager. A browser has none (opening the
## virtual path only logs an error), so it downloads the copy instead.
## Environment keys os_name/features inject readings; "download" replaces the
## browser download with a Callable(bytes, file_name).
static func reveal_file(path: String, environment: Dictionary = {}) -> Error:
	if MobilePlatform.is_web(environment): return download_file(path,environment.get("download",Callable()))
	if MobilePlatform.is_mobile(environment): return ERR_UNAVAILABLE
	return OS.shell_show_in_file_manager(ProjectSettings.globalize_path(path))

static func download_file(path: String, downloader: Callable = Callable()) -> Error:
	if not FileAccess.file_exists(path): return ERR_FILE_NOT_FOUND
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty(): return ERR_FILE_CANT_READ
	if downloader.is_valid(): downloader.call(bytes,path.get_file())
	else: JavaScriptBridge.download_buffer(bytes,path.get_file(),"application/octet-stream")
	return OK
