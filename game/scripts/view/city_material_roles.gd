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


static func role_for(material_name: String) -> int:
	var base := material_name.get_slice(" • ",0).strip_edges()
	var dot := base.rfind(".")
	if dot > 0 and base.substr(dot+1).is_valid_int(): base = base.substr(0,dot)
	return int(ROLE_NAMES.get(base,Role.NONE))
