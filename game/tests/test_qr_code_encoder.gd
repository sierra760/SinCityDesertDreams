# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The QR code encoder against values taken from the QR code specification
## and its worked examples, and against module matrices worked out
## separately from the specification for fixed masks.
extends "res://tests/test_case.gd"

## Level M format information for masks 0..7, as the specification lists it.
const FORMAT_M := ["101010000010010", "101000100100101", "101111001111100", "101101101001011",
	"100010111111001", "100000011001110", "100111110010111", "100101010100000"]
## Version information for versions 7..10.
const VERSION_INFO := ["000111110010010100", "001000010110111100", "001001101010011001", "001010010011010011"]
## Byte-mode capacity at level M for versions 1..10.
const CAPACITY := [14, 26, 42, 62, 84, 106, 122, 152, 180, 213]
## "scdd-vr", version 1, level M, mask 3.
const VERSION1_MASK3 := [
	"111111101101101111111",
	"100000101111001000001",
	"101110100100101011101",
	"101110101101101011101",
	"101110100101001011101",
	"100000100101101000001",
	"111111101010101111111",
	"000000001001100000000",
	"101101110111101001011",
	"001000011001111100101",
	"111011100111000000111",
	"100011011101001001001",
	"010001101010100100000",
	"000000001011001110010",
	"111111101101100110000",
	"100000101010000111111",
	"101110100010111101111",
	"101110101011001101010",
	"101110101000101000100",
	"100000100000010101001",
	"111111101000010100100",
]
const VERSION8_TEXT := "scdd-vr://join?a=192.168.0.10,192.168.1.11,192.168.2.12,192.168.3.13,192.168.4.14,192.168.5.15,192.168.6.16&p=47240&c=377003&v=0.7&n=Studio%20Mac"
const VERSION8_MASK5_SHA256 := "7cd5d2341093c4b20ffe036c8fddabc40593aa21b9ef117ad98c60014fa8df60"
const VERSION10_TEXT := "scdd-vr://join?a=10.20.0.100,10.20.1.101,10.20.2.102,10.20.3.103,10.20.4.104,10.20.5.105,10.20.6.106,10.20.7.107,10.20.8.108,10.20.9.109,10.20.10.110,10.20.11.111,10.20.12.112&p=47240&c=012345&v=0.7.1&n=Mac"
const VERSION10_MASK6_SHA256 := "2205a9fd03250b160ece7aaa7b46705c05fb649bd4fb043b035ff1fba8a99a8e"


static func _rows_text(modules: Array) -> String:
	var lines := PackedStringArray()
	for row: PackedByteArray in modules:
		var line := ""
		for v in row: line += "1" if v == 1 else "0"
		lines.append(line)
	return "\n".join(lines)


func test_format_and_version_information() -> void:
	for mask in 8:
		check_eq(String.num_int64(QrCodeEncoder.format_bits(mask), 2).lpad(15, "0"), FORMAT_M[mask], "format bits for mask %d" % mask)
	for i in VERSION_INFO.size():
		check_eq(String.num_int64(QrCodeEncoder.version_bits(7 + i), 2).lpad(18, "0"), VERSION_INFO[i], "version bits for version %d" % (7 + i))


func test_error_correction_matches_the_worked_example() -> void:
	# The specification's worked example ("HELLO WORLD", version 1-M).
	var data := PackedByteArray([32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236, 17, 236, 17])
	check_eq(QrCodeEncoder.error_correction(data, 10), PackedByteArray([196, 35, 39, 119, 235, 215, 231, 226, 93, 23]))


func test_capacity_and_versions() -> void:
	for i in CAPACITY.size():
		check_eq(QrCodeEncoder.smallest_version(CAPACITY[i]), i + 1, "%d bytes fit version %d" % [CAPACITY[i], i + 1])
		check_eq(QrCodeEncoder.smallest_version(CAPACITY[i] + 1), i + 2 if i < 9 else 0, "one byte more needs the next version")
	check(QrCodeEncoder.encode("x".repeat(213)).size() == 57, "213 bytes make a version 10 code")
	check(QrCodeEncoder.encode("x".repeat(214)).is_empty(), "longer text is refused")
	check_eq(QrCodeEncoder.encode("").size(), 21, "empty text still makes a code")


func test_data_codewords() -> void:
	var data := QrCodeEncoder.data_codewords("scdd-vr".to_utf8_buffer(), 1)
	check_eq(data.size(), 16)
	# Byte mode 0100, count 00000111, then 's' (0x73) starts.
	check_eq(data[0], 0x40)
	check_eq(data[1], 0x77)
	check_eq(data[2], 0x36, "rest of 's' and start of 'c'")
	check_eq(data.slice(9), PackedByteArray([0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC]), "padding alternates 0xEC and 0x11")


func test_matrices_match_the_references() -> void:
	check_eq(_rows_text(QrCodeEncoder.encode("scdd-vr", 3)), "\n".join(PackedStringArray(VERSION1_MASK3)), "version 1, mask 3")
	var v8 := QrCodeEncoder.encode(VERSION8_TEXT, 5)
	check_eq(v8.size(), 49, "version 8 is 49 modules wide")
	check_eq(_rows_text(v8).sha256_text(), VERSION8_MASK5_SHA256, "version 8, mask 5: two block groups and version information")
	var v10 := QrCodeEncoder.encode(VERSION10_TEXT, 6)
	check_eq(v10.size(), 57)
	check_eq(_rows_text(v10).sha256_text(), VERSION10_MASK6_SHA256, "version 10, mask 6: sixteen-bit count")


func test_chosen_mask_is_the_lowest_penalty() -> void:
	for text: String in ["scdd-vr", VERSION8_TEXT, "scdd-vr://join?a=192.168.4.48&p=47240&c=377003&v=0.7&n=Mac"]:
		var chosen := QrCodeEncoder.encode(text)
		var size := chosen.size()
		var best := -1
		var best_mask := -1
		for mask in 8:
			var score := QrCodeEncoder.penalty(QrCodeEncoder.encode(text, mask))
			if best < 0 or score < best:
				best = score
				best_mask = mask
		check_eq(_rows_text(chosen), _rows_text(QrCodeEncoder.encode(text, best_mask)), "the automatic mask is the best one")
		# Both copies of the format information agree and name level M and that mask.
		var first := 0
		var second := 0
		for i in 15:
			var a: int
			if i < 6: a = (chosen[i] as PackedByteArray)[8]
			elif i < 8: a = (chosen[i + 1] as PackedByteArray)[8]
			elif i == 8: a = (chosen[8] as PackedByteArray)[7]
			else: a = (chosen[8] as PackedByteArray)[14 - i]
			var b: int = (chosen[8] as PackedByteArray)[size - 1 - i] if i < 8 else (chosen[size - 15 + i] as PackedByteArray)[8]
			first |= a << i
			second |= b << i
		check_eq(first, second, "the two format copies agree")
		var unmasked := first ^ 0x5412
		check_eq(unmasked >> 13, 0, "level M")
		check_eq((unmasked >> 10) & 7, best_mask)
		check_eq((chosen[size - 8] as PackedByteArray)[8], 1, "the dark module")


func test_finders_and_timing() -> void:
	var modules := QrCodeEncoder.encode(VERSION8_TEXT)
	var size := modules.size()
	for corner: Vector2i in [Vector2i(0, 0), Vector2i(size - 7, 0), Vector2i(0, size - 7)]:
		for d in 7:
			check_eq((modules[corner.y] as PackedByteArray)[corner.x + d], 1, "finder top edge")
			check_eq((modules[corner.y + d] as PackedByteArray)[corner.x], 1, "finder left edge")
		check_eq((modules[corner.y + 1] as PackedByteArray)[corner.x + 1], 0, "finder light ring")
		check_eq((modules[corner.y + 3] as PackedByteArray)[corner.x + 3], 1, "finder centre")
	for i in range(8, size - 8):
		check_eq((modules[6] as PackedByteArray)[i], 1 - i % 2, "horizontal timing")
		check_eq((modules[i] as PackedByteArray)[6], 1 - i % 2, "vertical timing")


func test_image() -> void:
	var modules := QrCodeEncoder.encode("scdd-vr")
	var image := QrCodeEncoder.to_image(modules, 3)
	check_eq(image.get_size(), Vector2i((21 + 8) * 3, (21 + 8) * 3), "four modules of quiet zone on each side")
	check_eq(image.get_pixel(0, 0), Color.WHITE, "the quiet zone is light")
	check_eq(image.get_pixel(4 * 3, 4 * 3), Color.BLACK, "the top-left finder is dark")
	check_eq(image.get_pixel(4 * 3 + 3, 4 * 3 + 3), Color.WHITE, "with its light ring")
	check(QrCodeEncoder.to_image([], 3) == null, "no modules, no image")
