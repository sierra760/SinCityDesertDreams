# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Idle tables redraw only when something visible moves. Roulette's wheel
## turns slowly between spins on the wide table; the tall (phone) table hides
## the wheel until the ball spins, so it does not redraw the whole layout
## every idle frame.
extends "res://tests/exploration/async_test_case.gd"

var stage: RouletteStage
var draws := 0


func before_each() -> void:
	CasinoTableOverlay.animation_scale = 1.0
	var game := RouletteGame.new()
	game.begin(CasinoRng.new(3), {"minimum": 100, "maximum": 10000})
	game.place_bet(&"red", 100)
	stage = RouletteStage.new()
	root.add_child(stage)
	stage.setup(game, &"arcology_comstock", CasinoPalette.for_resort(&"arcology_comstock"))
	draws = 0
	stage.draw.connect(func() -> void: draws += 1)


func after_each() -> void:
	stage.free()
	await process_frame


func _idle_draws(frames: int) -> int:
	for i in 4: await process_frame
	draws = 0
	for i in frames: await process_frame
	return draws


func test_tall_roulette_idles_without_redrawing() -> void:
	stage.size = Vector2(380, 620)
	var idle: int = await _idle_draws(30)
	check_eq(idle, 0, "a hidden wheel's idle turn redraws nothing")
	# Turning the device to a wide table brings the turning wheel back.
	stage.size = Vector2(900, 420)
	var wide: int = await _idle_draws(30)
	check_gt(wide, 20, "the wide table's wheel keeps turning")


func test_tall_roulette_still_animates_a_spin() -> void:
	stage.size = Vector2(380, 620)
	await _idle_draws(4)
	stage.game.act(&"spin")
	stage.play(stage.game.take_events())
	var spinning: int = await _idle_draws(20)
	check_gt(spinning, 10, "the spin plays over the tall layout")
	stage.skip()


func test_finished_launch_stops_redrawing() -> void:
	var game := TrajectoryGame.new()
	game.begin(CasinoRng.new(3), {"minimum": 100, "maximum": 10000})
	game.place_bet(&"stake", 100)
	var launch := TrajectoryStage.new()
	root.add_child(launch)
	launch.size = Vector2(900, 420)
	launch.setup(game, &"arcology_orbit", CasinoPalette.for_resort(&"arcology_orbit"))
	var launch_draws := [0]
	launch.draw.connect(func() -> void: launch_draws[0] += 1)
	game.rig([4.0])
	game.act(&"launch")
	launch.play(game.take_events())
	launch.skip()
	game.act(&"cash_out", {"multiplier": 2.0})
	launch.play(game.take_events())
	launch.skip()
	check_eq(game.state, CasinoGame.SETTLED, "the launch cashed out")
	for i in 4: await process_frame
	launch_draws[0] = 0
	for i in 30: await process_frame
	check_eq(launch_draws[0], 0, "a finished launch is a still picture")
	launch.free()
