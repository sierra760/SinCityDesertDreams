# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Messages between the Build device and a VR headset.
##
## A message is var_to_bytes([kind, payload]) behind a one-byte header: 0 for
## raw, 1 for zstd-compressed with the raw size as a u32 after the header.
## Objects are never decoded, and every reader checks each field's type, so a
## stranger on the network can at worst have a message ignored.
class_name CompanionLinkCodec
extends RefCounted

## Bumped whenever a message changes shape; both ends must match. 2 added
## joining by approval on the Build device.
const PROTOCOL := 2
## ENet (UDP) port the Build device listens on.
const PORT := 47240
## UDP port the Build device announces itself on.
const BEACON_PORT := 47241
## Magic field naming a beacon of this game.
const BEACON_MAGIC := "scdd-vr-link"
## Reliable, ordered: handshake, city, changes, casino, missions.
const CHANNEL_STATE := 0
## Unreliable: the explorer's position.
const CHANNEL_POSE := 1
const CHANNELS := 2
## How long a silent peer is kept. A headset opening a large city can stall
## for many seconds, and a standalone headset taken off pauses the game until
## it is worn again; neither should drop the link.
const PEER_TIMEOUT_MIN_MS := 30000
const PEER_TIMEOUT_MAX_MS := 120000
const CODE_DIGITS := 6
const NONCE_BYTES := 16

enum Kind {
	HELLO = 1,         ## headset -> host: {protocol, version, name, approval}
	CHALLENGE,         ## host -> headset: {nonce, city}
	PROOF,             ## headset -> host: {nonce, proof}
	WELCOME,           ## host -> headset: {proof or approved, city, live_clock}
	REFUSED,           ## host -> headset: {reason, why}
	CITY,              ## host -> headset: {document, view_center, at_house, night}
	DELTA,             ## host -> headset: {seq, layers, fields, night?}
	START,             ## host -> headset: {at_house, view_center}
	CLOCK,             ## host -> headset: {paused}
	CASINO_OP,         ## headset -> host: {seq, op, args}
	CASINO_REPLY,      ## host -> headset: {seq, ok, reason}
	MOD_PROGRESS,      ## headset -> host: {snapshot}
	EXPLORE_ENTERED,   ## headset -> host: {}
	EXPLORE_LEFT,      ## headset -> host: {message}
	POSE,              ## headset -> host: {position, heading, mode}
	BYE,               ## either way: {reason}
	APPROVAL_PENDING,  ## host -> headset: {} the Build player is being asked
}

## Scheme and path of the join address a QR code carries.
const JOIN_PREFIX := "scdd-vr://join?"
const JOIN_MAX_LENGTH := 1024
const JOIN_MAX_ADDRESSES := 16

const _RAW := 0
const _PACKED := 1
## Messages larger than this are compressed.
const _COMPRESS_OVER := 2048


static func encode(kind: int, payload: Dictionary = {}) -> PackedByteArray:
	var body := var_to_bytes([kind, payload])
	var out := PackedByteArray()
	if body.size() > _COMPRESS_OVER:
		out.resize(5)
		out[0] = _PACKED
		out.encode_u32(1, body.size())
		return out + body.compress(FileAccess.COMPRESSION_ZSTD)
	out.append(_RAW)
	return out + body


## {kind, payload}, or {} for anything that is not a message of this game no
## larger than `max_bytes` once unpacked.
static func decode(packet: PackedByteArray, max_bytes: int, max_progress_bytes: int = 0) -> Dictionary:
	if packet.size() < 2:
		return {}
	var limit := maxi(max_bytes, max_progress_bytes)
	var body := PackedByteArray()
	if packet[0] == _RAW:
		body = packet.slice(1)
	elif packet[0] == _PACKED and packet.size() > 5:
		var size := packet.decode_u32(1)
		if size == 0 or size > limit:
			return {}
		body = packet.slice(5).decompress(size, FileAccess.COMPRESSION_ZSTD)
		if body.size() != size:
			return {}
	else:
		return {}
	if body.size() > limit:
		return {}
	var value: Variant = bytes_to_var(body)
	if typeof(value) != TYPE_ARRAY or (value as Array).size() != 2:
		return {}
	var parts: Array = value
	if typeof(parts[0]) != TYPE_INT or typeof(parts[1]) != TYPE_DICTIONARY:
		return {}
	if body.size() > max_bytes and parts[0] != Kind.MOD_PROGRESS: return {}
	return {"kind": int(parts[0]), "payload": parts[1]}


## The game version both ends must share.
static func game_version() -> String:
	return String(ProjectSettings.get_setting("application/config/version", "Development"))


## A fresh six-digit pairing code.
static func new_code() -> String:
	var bytes := Crypto.new().generate_random_bytes(4)
	return "%06d" % (bytes.decode_u32(0) % 1000000)


static func valid_code(code: String) -> bool:
	return code.length() == CODE_DIGITS and code.is_valid_int() and not code.begins_with("-") and not code.begins_with("+")


static func nonce() -> PackedByteArray:
	return Crypto.new().generate_random_bytes(NONCE_BYTES)


## The keyed proof that `role` knows `code`, over both ends' nonces. The two
## roles sign in opposite order, so neither proof can be replayed as the other.
static func proof(code: String, first: PackedByteArray, second: PackedByteArray, role: String) -> PackedByteArray:
	var message := first + second + ("%s/%d/%s" % [BEACON_MAGIC, PROTOCOL, role]).to_utf8_buffer()
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, code.to_utf8_buffer(), message)


static func proof_matches(expected: PackedByteArray, received: Variant) -> bool:
	if typeof(received) != TYPE_PACKED_BYTE_ARRAY or (received as PackedByteArray).size() != expected.size():
		return false
	return Crypto.new().constant_time_compare(expected, received)


## Text of a payload field, or "" when it is missing or not text.
static func text(payload: Dictionary, key: String, limit: int = 256) -> String:
	var value: Variant = payload.get(key, "")
	if typeof(value) != TYPE_STRING and typeof(value) != TYPE_STRING_NAME:
		return ""
	return String(value).left(limit)


static func whole(payload: Dictionary, key: String, fallback: int = 0) -> int:
	var value: Variant = payload.get(key, fallback)
	return int(value) if typeof(value) == TYPE_INT else fallback


static func flag(payload: Dictionary, key: String, fallback: bool = false) -> bool:
	var value: Variant = payload.get(key, fallback)
	return bool(value) if typeof(value) == TYPE_BOOL else fallback


## The join address a Build device shows as a QR code, e.g.
## scdd-vr://join?a=192.168.4.48,10.0.0.5&p=47240&c=377003&v=0.7&n=Studio%20Mac
static func join_uri(addresses: PackedStringArray, port: int, code: String, version: String, name: String) -> String:
	return "%sa=%s&p=%d&c=%s&v=%s&n=%s" % [JOIN_PREFIX, ",".join(addresses), port, code.uri_encode(),
		version.uri_encode(), name.uri_encode()]


## {ok, addresses, port, code, version, name} from a join address; ok is false
## for anything that is not one, so a scanned stranger's code joins nothing.
static func parse_join_uri(text: String) -> Dictionary:
	var out := {"ok": false, "addresses": PackedStringArray(), "port": 0, "code": "", "version": "", "name": ""}
	text = text.strip_edges()
	if text.length() > JOIN_MAX_LENGTH or not text.begins_with(JOIN_PREFIX):
		return out
	var fields := {}
	for pair: String in text.substr(JOIN_PREFIX.length()).split("&", false):
		var cut := pair.find("=")
		if cut <= 0:
			return out
		var key := pair.left(cut)
		if fields.has(key):
			return out
		fields[key] = pair.substr(cut + 1).uri_decode()
	for key: String in ["a", "p", "c", "v"]:
		if not fields.has(key):
			return out
	var addresses := PackedStringArray()
	for address: String in String(fields.a).split(",", false):
		if not address.is_valid_ip_address() or addresses.size() >= JOIN_MAX_ADDRESSES:
			return out
		addresses.append(address)
	var port_text := String(fields.p)
	var code := String(fields.c)
	var version := String(fields.v)
	var name := String(fields.get("n", ""))
	if addresses.is_empty() or not port_text.is_valid_int() or str(int(port_text)) != port_text \
			or int(port_text) < 1 or int(port_text) > 65535 or not valid_code(code) \
			or version.is_empty() or version.length() > 32 or name.length() > 64:
		return out
	return {"ok": true, "addresses": addresses, "port": int(port_text), "code": code, "version": version, "name": name}
