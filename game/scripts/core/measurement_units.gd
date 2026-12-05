# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Converts physical quantities at the point where they are shown to players.
class_name MeasurementUnits
extends RefCounted

const METRIC := "metric"
const IMPERIAL := "imperial"
const KOKINTZ := "kokintz"
const SYSTEMS := [METRIC, IMPERIAL, KOKINTZ]
const LABELS := ["Metric", "Imperial (United States)", "Kokintz (Molossia)"]
const METRES_PER_MILE := 1609.344
const MPS_PER_MPH := METRES_PER_MILE / 3600.0

# Kokintz uses the published metric equivalents for Royal and Imperial Nortons.
# https://www.molossia.org/measurements.html
const LENGTH_UNITS := {
	METRIC: {"short_metres": 1.0, "short_symbol": "m", "long_metres": 1000.0, "long_symbol": "km"},
	IMPERIAL: {"short_metres": 0.3048, "short_symbol": "ft", "long_metres": METRES_PER_MILE, "long_symbol": "mi"},
	KOKINTZ: {"short_metres": 1.6, "short_symbol": "RN", "long_metres": 1000.0, "long_symbol": "IN"},
}
const PRECISIONS := ["%.0f %s", "%.1f %s", "%.2f %s"]

static var current := for_locale(OS.get_locale())


static func for_locale(locale: String) -> String:
	# CLDR customary and UK territories share the game's imperial option.
	var parts := locale.get_slice(".", 0).get_slice("@", 0).replace("-", "_").to_upper().split("_", false)
	for i: int in range(1, parts.size()):
		if parts[i].length() == 1: break # start of a BCP 47 extension
		if parts[i].length() == 2:
			if parts[i] in ["US", "GB", "LR", "MM"]: return IMPERIAL
			break
	return METRIC


static func sanitize(value: Variant) -> String:
	if value is String and value in SYSTEMS: return value
	return for_locale(OS.get_locale())


static func speed_text(metres_per_second: float, decimals := 1, system := "") -> String:
	match current if system.is_empty() else system:
		IMPERIAL: return PRECISIONS[decimals] % [metres_per_second / MPS_PER_MPH, "mph"]
		KOKINTZ: return PRECISIONS[decimals] % [metres_per_second * 3.6, "IN/h"]
		_: return PRECISIONS[decimals] % [metres_per_second * 3.6, "km/h"]


static func short_value(metres: float) -> float:
	return metres / float(LENGTH_UNITS[current].short_metres)


static func short_symbol() -> String:
	return LENGTH_UNITS[current].short_symbol


static func short_text(metres: float, decimals := 1) -> String:
	return PRECISIONS[decimals] % [short_value(metres), short_symbol()]


static func long_metres() -> float:
	return LENGTH_UNITS[current].long_metres


static func long_symbol() -> String:
	return LENGTH_UNITS[current].long_symbol


static func long_text(metres: float, decimals := 1) -> String:
	return PRECISIONS[decimals] % [metres / long_metres(), long_symbol()]


static func distance_text(metres: float) -> String:
	return long_text(metres) if absf(metres) >= long_metres() else short_text(metres, 0)
