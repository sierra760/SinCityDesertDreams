// SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE and LICENSING.md in the repository root.

// Backlight the illustrated panel on its own depth-tested surface. The
// original light map picks out tubes and bulbs, but misses shaded strokes
// in the gold lettering. Give those strokes a continuous source of light.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled;

global uniform float scdd_night;
uniform sampler2D artwork : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D lights : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool pale_panel = false;
uniform bool ribbon = false;
uniform bool portrait = false;

void fragment() {
	vec3 paint = texture(artwork, UV).rgb;
	vec3 lamps = texture(lights, UV).rgb;
	// Compatibility samples in sRGB. Apply the same linear thresholds there.
	if (OUTPUT_IS_SRGB) {
		paint = pow(paint, vec3(2.2));
		lamps = pow(lamps, vec3(2.2));
	}
	vec3 glow;
	if (pale_panel) {
		// Silver Junction and Woolier Days have dark letters on light
		// enamel. Follow their painted masks, including the sheep's outline.
		float fill = mix(0.24, 0.075, smoothstep(0.24, 0.42, UV.y));
		glow = paint * fill + vec3(0.60, 1.40, 0.95) * smoothstep(0.02, 0.32, lamps.r);
	} else {
		float gold = smoothstep(0.19, 0.49, paint.g) * smoothstep(0.35, 0.65, paint.r);
		if (portrait) {
			// Keep the relief portrait above the name in softer light.
			gold *= smoothstep(0.25, 0.41, UV.y);
		}
		if (ribbon) {
			// Six-Week Alibi reverses the lettering on its upper ribbon.
			float lettering = smoothstep(0.46, 0.70, paint.r);
			gold = max(smoothstep(0.03, 0.28, lamps.r), gold * lettering * smoothstep(0.30, 0.43, UV.y));
		}
		glow = paint * (ribbon ? 0.32 : 0.62);
		glow += vec3(1.0, 0.58, 0.24) * gold * (ribbon ? 1.18 : 0.83);
		// Preserve the glass colours without adding the old patchy amber
		// highlights back over the lettering.
		glow += lamps * smoothstep(0.0, 0.10, lamps.b - min(lamps.r, lamps.g)) * 1.55;
	}
	ALBEDO = glow * scdd_night * (OUTPUT_IS_SRGB ? 0.78 : 1.0);
}
