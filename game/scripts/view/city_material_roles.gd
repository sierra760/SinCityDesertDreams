# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## What the authored models' material names mean at night. Kept free of other
## scripts so model loading can read it without loading night mode itself.
extends RefCounted

## Material roles, found by material name in the authored models.
enum Role { NONE, WINDOW, WINDOW_DIM, NEON, SIGN, HEADLIGHT, TAILLIGHT, INDICATOR, STREET_LAMP, LOGO, FLAG }
const ROLE_NAMES := {
	"glass": Role.WINDOW, "glass_light": Role.WINDOW, "resort_glass": Role.WINDOW,
	"band_glass": Role.WINDOW_DIM, "store_glass": Role.WINDOW, "role_glass": Role.WINDOW,
	"glass_dark": Role.WINDOW_DIM,
	"sign_neon_amber": Role.NEON, "sign_neon_ivory": Role.NEON, "sign_neon_teal": Role.NEON,
	"resort_lamp": Role.NEON, "warm_light": Role.NEON,
	"sign_ivory": Role.SIGN, "sign_gold": Role.SIGN, "sign_teal": Role.SIGN, "sign_coral": Role.SIGN,
	"sign_teal_enamel": Role.SIGN, "sign_teal_face": Role.SIGN, "resort_sign": Role.SIGN,
	"traffic_light": Role.HEADLIGHT, "Ivory lamp": Role.HEADLIGHT,
	"Red lamp": Role.TAILLIGHT, "Amber lamp": Role.INDICATOR,
	"street_lamp_glow": Role.STREET_LAMP,
	# Logo cabinets stay painted and dark; only their authored channel letters,
	# glass and bulbs glow. Each material retains its own emission color.
	"sign_logo_letters": Role.LOGO, "sign_logo_neon_a": Role.LOGO,
	"sign_logo_neon_b": Role.LOGO, "sign_logo_bulbs": Role.LOGO,
	# Preserve the Ikurrina's red field, green saltire and white cross on
	# their own depth-tested cloth surfaces, with no additive copies.
	"flag_red": Role.FLAG, "flag_green": Role.FLAG, "flag_white": Role.FLAG,
}

## Glass that stays dark on purpose: boarded-up windows, balcony railings, clear
## greenhouse panels and vehicle windows. The Neon Dome has its own night show.
const DARK_GLASS: Array[String] = ["glass_dead", "balcony_glass", "farm_glass", "traffic_glass",
	"dome_glass", "dome_glass_light"]
## A lamp in some models and pale stone trim in others. Only the lamps were
## authored to shine, so only those light up.
const LAMP_OR_STONE: Array[String] = ["warm_light"]


static func role_for(material_name: String) -> int:
	return int(ROLE_NAMES.get(base_name(material_name),Role.NONE))


## What a material in its day state does at night, by its name and authored light.
static func role_of(material: BaseMaterial3D) -> int:
	if not material.emission_enabled and base_name(material.resource_name) in LAMP_OR_STONE: return Role.NONE
	return role_for(material.resource_name)


## The authored name without its surface or import suffix.
static func base_name(material_name: String) -> String:
	var base := material_name.get_slice(" • ",0).strip_edges()
	var dot := base.rfind(".")
	if dot > 0 and base.substr(dot+1).is_valid_int(): base = base.substr(0,dot)
	return base
