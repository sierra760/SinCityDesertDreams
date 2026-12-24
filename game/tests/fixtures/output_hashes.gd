# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## SHA-256 hashes of deterministic outputs from the monthly simulation scans,
## network geometry and the 3D view's growth refresh, so later changes cannot
## alter them unnoticed. A mismatch prints the current hash. When an output
## changes on purpose, run the affected tests with PRINT_GOLDENS=1 and paste
## the printed lines here.
##
## The goldens are recorded on macOS and hold on Windows too. PLATFORM_HASHES
## can hold one platform's own hash, but look for the cause first: Vector2's
## rotated() and other single-precision trigonometry round differently there,
## while GDScript's double-precision sin() and cos() agree.
extends RefCounted

const HASHES := {
	"monthly_scan/economy": "120014198a51151a6d1b54129a2c5ac5a1db1ba26eefe36170a168b20fc295ce",
	"monthly_scan/population": "e56e7054a2ce978be74efd15ee1b8456f426b0e33b2f13d4d5395fbf7653e852",
	"monthly_scan/budget": "7005cf2678ddd55a74381c9fa1c52a9c8d2e16d5c387bf29d73fd402c3982987",
	# Disaster saves include the pending fire recap even when no fire is active.
	"monthly_scan/disaster": "8d8ccb710d5baf80376ffd29ac5d86e987194a3c25905e2c2c9a5834aeb7c215",
	"network_physics/mixed_far_city": "6e1eb54146edc6c776ef7442d13b573aa0628e2d73dd19979ca814f17a522f25",
	"resolve/curved_floor_walls_boxes": "2ddd1309c5d607b68c0050bfa6ba7cc5b2a9e3ed81e336f216dc32cf9f4717df",
	"resolve/multigroup": "8d894ae1211036592b2cc9637958a48e3935ec70380765f158fb64734b6b2f52",
	"partition/dense_grid": "da9ff483f68b2f3ff86c9c1ac0bd7ca7d090303095c1544b641a744f0093d93b",
	"partition/overlaps_holes_acute": "131765925ee088ea783e61c1a8d42e276fcfd99e10fa64e084c7b361b739effc",
	"deck_boundaries/microscopic_junctions": "46f5ad9a6fa8d10247522d7bae4d31bbbc268ae6c140eaa34b5501f5e349fe77",
	"deck_boundaries/rotated_acute_tips": "3b36b13c366af77c8225ade6a1d2f4e4259b99fa32b9e3bf403a6c8b91d4f176",
	"deck_boundaries/dense_curve": "77b2a8a09ee62cb6533e7c09cad232db95bd4624b13b5c275637885319adaefe",
	"deck_boundaries/broad_flat": "f3c65db71ab8e4173fcf9f954bd07d512a01b2c250fdcd6adfe98e5946e4cc90",
	"deck_boundaries/contributors": "830a2fe14039246826559c1f6651dbbda6b228b14acc4b9e45356502b7ac762d",
	"curved_surface/construction": "c78078585ce2dba423b08953265ba103caa64aaad517bcd37240ccd6ce12e930",
	"ramp/29_3": "91fc49429b955b160b2568a0c47c2649cf89384f47bdc6b212b6057c68da89a9",
	"ramp/32_3": "b2a9a42d9751e05c30c118ba5e4b5e1d31d3fc188c3b2569c127d2adffcec34b",
	"ramp/29_5": "081cd6b6c70a2aaf96cd50c5bdf4437a1de8f7cf8d2595f58f93f8cd1f016c09",
	"ramp/32_5": "d395de73e3030cd9f6c4bb3cb7b0fec0c87bb9897f8314785af1951537b0a080",
	"ramp/29_10": "6fa87dd096a2fcb3272d605b964706246dd000f3aa1c01b19cc48211f0fa797b",
	"ramp/32_10": "a1e1f262603f9822ebb7e23cc287a1096fdbbf0852a6f83b03374bfebb6a3705",
	"ramp/29_12": "6d9a1c6270905addab72f9043f5f0854a46e6e3d85285b424100116750df49b5",
	"ramp/32_12": "de0461ffda5db5b4c3f0d6011fe36c133dcfd202a6cf24b7a4401cde1a7a4747",
	"world_quad/random_quads": "e2539e14c565442ce3230c3a363c869041b4bffebd576a8db4c09929d3ca8afb",
	# Model subtrees include the prepared-night source tag; view refreshes also
	# include the casino and roadside signs, Mayor's House model, power lines
	# strung under highway decks and the walk-through zoo.
	"growth_lots/La Presa": "071c4f628ec73e2c5d1b70f429217e0d0af00428ac0fd48d35d1c029e5b2193d",
	"growth_lots/Foothills Ranch": "29fbc7b753024945cc88106c814375bd7226ed2242a06aae9ebfe51e573cf850",
	"growth_lots/Valle del Mar": "0b123ba7faded273ec935394e1711ab18ffb8c6bb99130b04639dde0aa17912c",
	"growth_lots/Oro Canyon": "5718202b1cb1cf4d90326f9d89e6edadca1d084eea39fb1d01c13082d7ca84bf",
	"growth_lots/Aliso Niguel": "d6f0310ee6fc043f625e31ddb70a28b141b819b4043793a97027bcaa507d1aad",
	"growth_lots/Grant Pass - Soledad": "641fcd2d0fb8d06e43c8724d6e6e29ed6dc1db2f62f8721d5ca3329df5400a52",
	"growth_lots/Lawndale": "f1ca29b3233106f81e522a508ba09ebdeb6ecc052483bcbbbd84f9950c22cf40",
	"growth_lots/Salton Shores": "55503fba69681ac743288be342a5bb987467108d5e1b1375d4767193015990b7",
	# The paired views include the concrete fire station and solar plant models
	# and the authored stadium transform used by the stadium show. Valle del Mar
	# also has drive-ins that face their street.
	"growth_view/La Presa": "719c5f267d240fdc9128648e7ad288160ddfbe998edd8967b4682615ce43bfe1",
	"growth_view/Foothills Ranch": "4f47b489a6de53b342ec4fcbbe69d3db2abd51ae04e96830c5228aedb5d3a81f",
	"growth_view/Valle del Mar": "30c575f63838a22cdb14371f474863a7d9454bd887fcef3015258ae0a49d137e",
	"growth_batcher/synthetic": "8dcae3a61c329ba42deaede987e93462214ae1def30a8021b45d84d5a1d2e365",
}

const PLATFORM_HASHES := {}


## Returns a copy of reference in which the entries recorded for the running
## platform in overrides (keyed by OS.get_name()) replace their counterparts.
## Works for golden dictionaries and for arrays of goldens keyed by index.
static func for_platform(reference: Variant, overrides: Dictionary) -> Variant:
	var table: Variant = reference.duplicate()
	var platform: Dictionary = overrides.get(OS.get_name(), {})
	for key: Variant in platform:
		table[key] = platform[key]
	return table


static func sha(value: Variant) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(var_to_bytes(value))
	return hash.finish().hex_encode()


## Hash with dictionary keys sorted, for values compared with == where
## insertion order does not matter.
static func unordered_sha(value: Variant) -> String:
	return sha(_sorted(value))


static func _sorted(value: Variant) -> Variant:
	if value is Dictionary:
		var keys: Array = value.keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool: return var_to_str(a) < var_to_str(b))
		var pairs := []
		for key: Variant in keys:
			pairs.append([key, _sorted(value[key])])
		return pairs
	if value is Array:
		var items := []
		for item: Variant in value:
			items.append(_sorted(item))
		return items
	return value


## True when digest equals the stored hash for key.
static func matches(key: String, digest: String) -> bool:
	var expected: String = for_platform(HASHES, PLATFORM_HASHES).get(key, "")
	if digest != expected or not OS.get_environment("PRINT_GOLDENS").is_empty():
		print("\t\"%s\": \"%s\"," % [key, digest])
	return digest == expected
