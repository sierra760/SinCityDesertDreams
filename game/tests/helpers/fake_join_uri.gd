# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A stand-in for CompanionLinkCodec.parse_join_uri, reading the agreed join
## URI: scdd-vr://join?a=<addresses, comma separated>&p=<port>&c=<code>&v=<version>&n=<name>
extends RefCounted

const PREFIX := "scdd-vr://join?"


static func parse(text: String) -> Dictionary:
	var refused := {"ok": false, "addresses": PackedStringArray(), "port": 0, "code": "", "version": "", "name": ""}
	if not text.begins_with(PREFIX): return refused
	var values := {}
	for pair: String in text.substr(PREFIX.length()).split("&", false):
		var parts := pair.split("=", true, 1)
		if parts.size() == 2: values[parts[0]] = parts[1].uri_decode()
	var addresses := String(values.get("a", "")).split(",", false)
	var port := int(values.get("p", "0"))
	var code := String(values.get("c", ""))
	if addresses.is_empty() or port <= 0 or port > 65535 or code.length() != 6 or not code.is_valid_int(): return refused
	return {"ok": true, "addresses": addresses, "port": port, "code": code, "version": String(values.get("v", "")), "name": String(values.get("n", ""))}
