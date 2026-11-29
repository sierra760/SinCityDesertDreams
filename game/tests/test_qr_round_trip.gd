# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The Build device's QR codes, as the headset reads them: every code the
## encoder makes must come back from the reader as the same text.
extends "res://tests/test_case.gd"

func test_join_links_read_back_exactly() -> void:
	if not QrCodeReader.available():
		check(false, "the QR reader library is part of this platform's build")
		return
	var links := [
		CompanionLinkCodec.join_uri(PackedStringArray(["192.168.4.48"]), 47240, "377003", "0.7", "Mac"),
		CompanionLinkCodec.join_uri(PackedStringArray(["192.168.4.48", "10.211.55.2", "10.37.129.2"]), 47240, "074291", "0.7", "Mac — Valle del Mar"),
		CompanionLinkCodec.join_uri(PackedStringArray(["172.16.200.199", "192.168.100.250", "10.255.255.254", "169.254.12.34"]), 65535, "000001", "0.7.12", "Windows PC — Ciudad de la Montaña Grande"),
	]
	for link: String in links:
		var modules := QrCodeEncoder.encode(link)
		check(not modules.is_empty(), "fits a QR code: %s" % link)
		if modules.is_empty(): continue
		for scale: int in [3, 6]:
			var found := QrCodeReader.decode(QrCodeEncoder.to_image(modules, scale))
			check_eq(found, PackedStringArray([link]), "reads back at %d px per module" % scale)
		check_eq(CompanionLinkCodec.parse_join_uri(link).get("ok"), true)

func test_every_mask_and_size_reads_back() -> void:
	if not QrCodeReader.available():
		check(false, "the QR reader library is part of this platform's build")
		return
	for length: int in [1, 14, 15, 42, 63, 106, 152, 213]:
		var text := "".join(range(length).map(func(i: int) -> String: return char(0x41 + (i * 7) % 26)))
		for mask: int in range(8):
			var modules := QrCodeEncoder.encode(text, mask)
			check(not modules.is_empty())
			if modules.is_empty(): continue
			var found := QrCodeReader.decode(QrCodeEncoder.to_image(modules, 4), false)
			check_eq(found, PackedStringArray([text]), "%d bytes, mask %d" % [length, mask])
