# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Reads QR codes in an Image with the native quirc library (addons/scdd_qr).
## The headset uses it to read the join code shown on the Build device.
## Available on macOS, x86_64 Windows and arm64 Android; elsewhere, or when
## the library is missing, decode() finds nothing.
##
## decode() may run on a worker thread. The library is loaded on the main
## thread only, so call available() there first (the lobby does when it
## opens); a worker that finds it not yet loaded gets an empty result.
class_name QrCodeReader
extends RefCounted

const CONFIG := "res://addons/scdd_qr/scdd_qr.cfg"
const NATIVE_CLASS := &"SCDDQrDecoder"
## Larger images are refused by the native reader; scale them down first.
const MAX_SIDE := 8192
## The enlarged second reading is skipped above this size (a 1920x1080 frame
## still gets it).
const MAX_ENLARGED_PIXELS := 3840 * 2160

## Tests stand in for a build without the library.
static var force_unavailable := false
static var _load_attempted := false


## True where a QR reader library is built for this platform.
static func supported_platform(os_name: String = "", x86_64: bool = OS.has_feature("x86_64"), arm64: bool = OS.has_feature("arm64")) -> bool:
	if os_name.is_empty(): os_name = OS.get_name()
	return os_name == "macOS" or (os_name == "Windows" and x86_64) or (os_name == "Android" and arm64)


static func available() -> bool:
	if force_unavailable or not supported_platform(): return false
	if ClassDB.class_exists(NATIVE_CLASS): return true
	if _load_attempted or OS.get_thread_caller_id() != OS.get_main_thread_id(): return false
	_load_attempted = true
	if not FileAccess.file_exists(CONFIG): return false
	if OS.get_name() != "Android":
		# Exports put the library beside the executable (Windows) or in
		# Contents/Frameworks (macOS); the editor and tests use res://. Do not
		# ask the engine to load a library that is not there (it reports errors).
		var config := ConfigFile.new()
		if config.load(CONFIG) != OK: return false
		var key := "macos" if OS.get_name() == "macOS" else "windows.x86_64"
		var library: String = config.get_value("libraries", key, "")
		var executable_dir := OS.get_executable_path().get_base_dir()
		var exists := not library.is_empty() and FileAccess.file_exists(library)
		exists = exists or FileAccess.file_exists(executable_dir.path_join(library.get_file()))
		exists = exists or FileAccess.file_exists(executable_dir.path_join("../Frameworks").path_join(library.get_file()))
		if not exists: return false
	var status := GDExtensionManager.load_extension(CONFIG)
	return status in [GDExtensionManager.LOAD_STATUS_OK, GDExtensionManager.LOAD_STATUS_ALREADY_LOADED] and ClassDB.class_exists(NATIVE_CLASS)


## The text of every QR code found in the image, without duplicates; [] when
## there is none, the image is unusable or the reader is unavailable.
##
## Codes only a few pixels per module wide (far from the camera) are often
## missed when tilted; when nothing is found, `retry_enlarged` reads the image
## again at twice the size, which finds most of them (and costs about five
## times as long on a frame without a code).
static func decode(image: Image, retry_enlarged: bool = true) -> PackedStringArray:
	if image == null or image.is_empty(): return PackedStringArray()
	if image.get_width() > MAX_SIDE or image.get_height() > MAX_SIDE: return PackedStringArray()
	if not available(): return PackedStringArray()
	var luma := to_luma(image)
	if luma == null: return PackedStringArray()
	var decoder: Object = ClassDB.instantiate(NATIVE_CLASS)
	if decoder == null: return PackedStringArray()
	var found: PackedStringArray = decoder.call("decode_luma", luma.get_width(), luma.get_height(), luma.get_data())
	if not found.is_empty() or not retry_enlarged: return found
	var size := luma.get_size() * 2
	if size.x > MAX_SIDE or size.y > MAX_SIDE or size.x * size.y > MAX_ENLARGED_PIXELS: return found
	var enlarged: Image = luma.duplicate() if luma == image else luma
	enlarged.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
	found = decoder.call("decode_luma", size.x, size.y, enlarged.get_data())
	return found


## An 8-bit single-channel copy of the image (FORMAT_L8, or the image itself
## when it is already L8 or R8 without mipmaps). Transparent pixels count as
## white paper. Null when a compressed image cannot be decompressed.
static func to_luma(image: Image) -> Image:
	if image == null or image.is_empty(): return null
	var format := image.get_format()
	if format in [Image.FORMAT_L8, Image.FORMAT_R8] and not image.has_mipmaps(): return image
	var copy: Image = image.duplicate()
	if copy.is_compressed() and copy.decompress() != OK: return null
	if copy.has_mipmaps(): copy.clear_mipmaps()
	format = copy.get_format()
	if format in [Image.FORMAT_L8, Image.FORMAT_R8]: return copy
	if copy.detect_alpha() != Image.ALPHA_NONE:
		copy.convert(Image.FORMAT_RGBA8)
		var paper := Image.create_empty(copy.get_width(), copy.get_height(), false, Image.FORMAT_RGBA8)
		paper.fill(Color.WHITE)
		paper.blend_rect(copy, Rect2i(Vector2i.ZERO, copy.get_size()), Vector2i.ZERO)
		copy = paper
	copy.convert(Image.FORMAT_L8)
	return copy
