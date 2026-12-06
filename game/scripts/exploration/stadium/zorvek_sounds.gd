# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Short synthesized court sounds. The stadium crowd uses the game's existing
## outdoor recording. All playback goes through the ordinary Effects bus.
extends RefCounted

const RATE := 22050
const LENGTHS := {&"roll": 0.37, &"bank": 0.24, &"dive": 0.34, &"block": 0.17, &"goal": 0.31, &"whistle": 0.37}
static var _streams: Dictionary = {}


static func prepare() -> void:
	for cue: StringName in LENGTHS:
		if not _streams.has(cue): _streams[cue] = _make(cue, LENGTHS[cue])


static func get_stream(cue: StringName) -> AudioStreamWAV:
	return _streams.get(cue)


static func _make(cue: StringName, duration: float) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4117 + String(cue).hash()
	var count := roundi(duration * RATE)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var low := 0.0
	var previous := 0.0
	for index in count:
		var t := float(index) / RATE
		var noise := rng.randf_range(-1.0, 1.0)
		low = lerpf(low, noise, 0.088)
		var grit := noise - previous
		previous = noise
		var sample := _foley(cue, t, low, grit)
		var envelope := minf(t / 0.003, 1.0) * minf((duration - t) / 0.024, 1.0)
		bytes.encode_s16(index * 2, roundi(clampf(sample * envelope, -1.0, 1.0) * 32767))
	var sound := AudioStreamWAV.new()
	sound.format = AudioStreamWAV.FORMAT_16_BITS
	sound.mix_rate = RATE
	sound.data = bytes
	return sound


static func _foley(cue: StringName, t: float, noise: float, grit: float) -> float:
	match cue:
		&"roll":
			var rumble := (noise + 0.08 * sin(TAU * 52.0 * t)) * exp(-6.5 * t)
			return rumble * (0.72 + 0.19 * sin(TAU * 33.0 * t))
		&"bank":
			return 0.23 * grit * exp(-73.0 * t) + _resonance(t, 225.0, 31.0, 0.38) + _resonance(t, 471.0, 27.0, 0.26)
		&"dive":
			var brush := noise * 1.36 * sin(PI * clampf(t / 0.34, 0.0, 1.0))
			var landing := _resonance(t - 0.15, 98.0, 28.0, 0.30) if t >= 0.15 else 0.0
			return brush + landing
		&"block":
			return noise * exp(-52.0 * t) + _resonance(t, 139.0, 47.0, 0.59)
		&"goal":
			return _resonance(t, 446.0, 22.0, 0.27) + _resonance(t, 893.0, 16.0, 0.34) \
				+ _resonance(t, 1327.0, 26.0, 0.12) + grit * 0.13 * exp(-54.0 * t)
		&"whistle":
			var pulse := fposmod(t, 0.18)
			var breath := smoothstep(0.0, 0.019, pulse) * (1.0 - smoothstep(0.125, 0.16, pulse))
			var trill := sin(TAU * 28.0 * t) * 1.2
			return (0.29 * sin(TAU * 2230.0 * t + trill) + 0.17 * sin(TAU * 2940.0 * t) + noise * 0.08) * breath
	return 0.0


static func _resonance(t: float, frequency: float, decay: float, gain: float) -> float:
	return gain * sin(TAU * frequency * t) * exp(-decay * t)
