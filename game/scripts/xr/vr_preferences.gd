# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Headset comfort settings. They live in their own "vr" section of the same
## display preferences file, so the display settings keep their own section
## untouched; every value is validated on read.
class_name VrPreferences
extends RefCounted

const SECTION := "vr"
const TURN_MODES: Array[String] = ["snap", "smooth"]
const DEFAULTS := {
	"vr_vignette": true,
	"vr_vignette_strength": 0.6,
	"vr_turn_mode": "snap",
	## Snap angle. Stored under a new name: the old one (30 degrees by
	## default, with no way to change it) is ignored, so 45 replaces it.
	"vr_snap_angle": 45,
	"vr_smooth_turn_speed": 90.0,
	"vr_refresh_rate": 72,
	## The camera was allowed once, so the lobby starts scanning at once.
	"vr_camera_allowed": false,
	## The Build device joined last time: its name, addresses (comma
	## separated) and port. Never a pairing code.
	"vr_last_host_name": "",
	"vr_last_host_address": "",
	"vr_last_host_port": 47240,
}


static func sanitize(settings: Dictionary) -> Dictionary:
	var clean := DEFAULTS.duplicate()
	var vignette: Variant = settings.get("vr_vignette", true)
	if typeof(vignette) == TYPE_BOOL: clean["vr_vignette"] = vignette
	var strength: Variant = settings.get("vr_vignette_strength", clean["vr_vignette_strength"])
	if typeof(strength) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(strength)):
		clean["vr_vignette_strength"] = clampf(float(strength), 0.0, 1.0)
	var turn: Variant = settings.get("vr_turn_mode", "snap")
	if typeof(turn) in [TYPE_STRING, TYPE_STRING_NAME] and String(turn) in TURN_MODES:
		clean["vr_turn_mode"] = String(turn)
	var snap: Variant = settings.get("vr_snap_angle", 45)
	if typeof(snap) in [TYPE_INT, TYPE_FLOAT] and int(snap) in [15, 30, 45, 90]:
		clean["vr_snap_angle"] = int(snap)
	var smooth: Variant = settings.get("vr_smooth_turn_speed", 90.0)
	if typeof(smooth) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(smooth)):
		clean["vr_smooth_turn_speed"] = clampf(float(smooth), 30.0, 240.0)
	var rate: Variant = settings.get("vr_refresh_rate", 72)
	if typeof(rate) in [TYPE_INT, TYPE_FLOAT] and int(rate) in [72, 90]:
		clean["vr_refresh_rate"] = int(rate)
	var allowed: Variant = settings.get("vr_camera_allowed", false)
	if typeof(allowed) == TYPE_BOOL: clean["vr_camera_allowed"] = allowed
	var host_name: Variant = settings.get("vr_last_host_name", "")
	if typeof(host_name) == TYPE_STRING: clean["vr_last_host_name"] = ViewPreferences.clean_mayor_name(host_name).left(64)
	var addresses: Variant = settings.get("vr_last_host_address", "")
	if typeof(addresses) == TYPE_STRING and String(addresses).length() <= 256:
		var valid := true
		for character: String in String(addresses):
			if not character in "0123456789abcdefABCDEF.:,": valid = false
		if valid: clean["vr_last_host_address"] = addresses
	var port: Variant = settings.get("vr_last_host_port", 47240)
	if typeof(port) in [TYPE_INT, TYPE_FLOAT] and int(port) >= 1 and int(port) <= 65535:
		clean["vr_last_host_port"] = int(port)
	return clean


static func read(path: String = ViewPreferences.PATH) -> Dictionary:
	var config := ConfigFile.new()
	if config.load(path) != OK: return sanitize({})
	var settings: Dictionary = {}
	for key: String in DEFAULTS:
		if config.has_section_key(SECTION, key): settings[key] = config.get_value(SECTION, key)
	return sanitize(settings)


## Write only the "vr" section; the rest of the file is kept as it is.
static func write(settings: Dictionary, path: String = ViewPreferences.PATH) -> Error:
	var config := ConfigFile.new()
	if FileAccess.file_exists(path) and config.load(path) != OK: config = ConfigFile.new()
	if config.has_section(SECTION): config.erase_section(SECTION)
	var clean := sanitize(settings)
	for key: String in clean: config.set_value(SECTION, key, clean[key])
	return config.save(path)
