# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Every character the interface writes is drawn by a bundled font. Browsers
## give Godot no system font fallback, so a glyph a UI font lacks (an arrow, a
## disclosure triangle) showed as an empty box on Web.
extends "res://tests/test_case.gd"

## Folders whose scripts write text players read (recursively).
const TEXT_DIRS := ["res://scripts/ui/", "res://scripts/view/", "res://scripts/exploration/", "res://scripts/casino/", "res://scripts/content/"]


static func _covered(font: Font, code: int) -> bool:
	if font.has_char(code): return true
	for fallback: Font in font.fallbacks:
		if _covered(fallback, code): return true
	return false


static func _scripts_in(dir: String, into: Array[String]) -> void:
	for file: String in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"): into.append(dir + file)
	for sub: String in DirAccess.get_directories_at(dir):
		_scripts_in(dir + sub + "/", into)


## Characters beyond ASCII inside string literals of the scripts that write
## player-facing text.
static func _ui_characters() -> Dictionary:
	var found := {}
	var literal := RegEx.create_from_string("\"((?:[^\"\\\\]|\\\\.)*)\"")
	var files: Array[String] = []
	for dir: String in TEXT_DIRS: _scripts_in(dir, files)
	for path: String in files:
		var text := FileAccess.get_file_as_string(path)
		for line: String in text.split("\n"):
			if line.strip_edges().begins_with("#"): continue
			for match: RegExMatch in literal.search_all(line):
				var value := match.get_string(1)
				for i in value.length():
					var code := value.unicode_at(i)
					if code > 126 and not found.has(code): found[code] = path.get_file()
	return found


func test_ui_fonts_fall_back_to_a_bundled_font() -> void:
	UITheme.control_theme()
	UITheme.ensure_font_fallbacks()
	for font: Font in [UITheme.DISPLAY_FONT, UITheme.BODY_FONT, UITheme.EMPHASIS_FONT]:
		check_eq(font.fallbacks.count(UITheme.FALLBACK_FONT), 1, "one bundled fallback for " + font.get_font_name())


func test_every_interface_character_has_a_glyph() -> void:
	UITheme.control_theme()
	var characters := _ui_characters()
	check(characters.size() > 5, "fixture: the scan found interface text")
	for font: Font in [UITheme.DISPLAY_FONT, UITheme.BODY_FONT, UITheme.EMPHASIS_FONT]:
		for code: int in characters:
			check(_covered(font, code), "%s draws U+%04X (%s) in %s" %
				[font.get_font_name(), code, String.chr(code), characters[code]])
