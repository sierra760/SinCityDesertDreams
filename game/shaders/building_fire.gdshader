// SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE and LICENSING.md in the repository root.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform float playback_seconds = 0.0;
uniform vec3 ember_color : source_color = vec3(0.92, 0.16, 0.025);
uniform vec3 flame_color : source_color = vec3(1.0, 0.52, 0.09);
uniform vec3 core_color : source_color = vec3(1.0, 0.89, 0.52);
uniform vec3 smoke_shadow : source_color = vec3(0.11, 0.085, 0.071);
uniform vec3 smoke_light : source_color = vec3(0.36, 0.34, 0.32);

varying flat float phase;

float random_value(vec2 cell) {
	vec3 p = fract(vec3(cell.xyx) * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise(vec2 point) {
	vec2 cell = floor(point);
	vec2 f = fract(point);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(random_value(cell), random_value(cell + vec2(1, 0)), f.x),
		mix(random_value(cell + vec2(0, 1)), random_value(cell + vec2(1, 1)), f.x), f.y);
}

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	vec3 toward_camera = INV_VIEW_MATRIX[3].xyz - base;
	if (PROJECTION_MATRIX[3][3] != 0.0 || dot(toward_camera, toward_camera) < 0.0001) {
		toward_camera = INV_VIEW_MATRIX[2].xyz;
	}
	vec3 facing = normalize(toward_camera);
	vec3 right = normalize(vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z));
	vec3 screen_up = normalize(cross(facing, right));
	// Keep the foot fixed while opening the plume to steep Explore views.
	// A vertical-only card collapses into a line from a helicopter overhead.
	float tilt = smoothstep(0.50, 0.97, abs(facing.y)) * 0.82;
	vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), screen_up, tilt));
	float size = length(MODEL_MATRIX[0].xyz);
	float lift = 1.0 - UV.y;
	vec3 wind = vec3(0.31, 0.0, 0.18) * lift * lift;
	vec3 world_position = base + size * (right * VERTEX.x + up * (VERTEX.y - 0.10) + wind);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world_position, 1.0);
	phase = INSTANCE_CUSTOM.r;
}

void fragment() {
	float y = 1.0 - UV.y;
	float x = UV.x * 2.0 - 1.0;
	float t = playback_seconds + phase * 57.0;
	float sway = noise(vec2(y * 5.0 - t * 1.8, phase * 13.0)) - 0.5;

	// Rising turbulence pulls thin tongues from the hot, continuous base.
	vec2 flame_flow = vec2((x - sway * y * 0.8) * 5.0, y * 8.0 - t * 3.8);
	float ripple = noise(flame_flow) * 0.68 + noise(flame_flow * 2.27) * 0.32;
	float tongue_top = 0.15 + ripple * 0.37;
	float flame_width = mix(0.42, 0.13, y * 1.7) + (ripple - 0.5) * y;
	float fire_body = (flame_width - abs(x + sway * y)) * 1.7;
	float fire_tip = (tongue_top - y) * 2.1;
	float fire_density = min(fire_body, fire_tip) + (ripple - 0.5) * 0.34;
	float fire_root = y - abs(x) * 0.20 + (ripple - 0.5) * 0.15;
	float fire = smoothstep(-0.045, 0.12, fire_density) * smoothstep(-0.025, 0.09, fire_root);
	vec3 flame = mix(ember_color, flame_color, smoothstep(-0.035, 0.22, fire_density));
	flame = mix(flame, core_color, smoothstep(0.19, 0.63, fire_density + (ripple - 0.5) * 0.36 - y * 0.2));

	// Smoke widens and thins with height. Moving noise breaks up its outline
	// and lights one side of each roll without using opaque smoke geometry.
	float smoke_x = x - sway * y * 0.62;
	vec2 smoke_flow = vec2(smoke_x * 3.4, y * 5.8 - t * 0.87);
	float billow = noise(smoke_flow) * 0.65 + noise(smoke_flow * 2.13) * 0.35;
	float smoke_width = mix(0.24, 0.83, y);
	float smoke_density = (smoke_width - abs(smoke_x)) * 0.92 + (billow - 0.6) * 1.15;
	float smoke = smoothstep(-0.075, 0.48, smoke_density);
	smoke *= smoothstep(0.10, 0.32, y) * (1.0 - smoothstep(0.44, 1.0, y)) * 0.90;
	vec3 soot = mix(smoke_shadow, smoke_light, smoothstep(0.11, 0.77, billow - smoke_x * 0.14));

	float opacity = fire + smoke * (1.0 - fire);
	if (opacity < 0.012) {
		discard;
	}
	ALBEDO = (flame * fire + soot * smoke * (1.0 - fire)) / opacity;
	ALPHA = opacity;
}
