# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/test_case.gd"

const RULES_PATH := "res://scripts/exploration/stadium/bankline_match.gd"


func _match() -> RefCounted:
	check(ResourceLoader.exists(RULES_PATH), "Bankline has playable match rules")
	if not ResourceLoader.exists(RULES_PATH): return null
	var match_state = load(RULES_PATH).new()
	match_state.reset(14)
	return match_state


func _resolve_roll(game) -> void:
	for frame in 480:
		if game.phase != game.Phase.ROLLING: break
		game.step(1.0 / 120.0, 0.0)
	check_eq(game.phase, game.Phase.RESULT, "every roll resolves")


func test_gate_requires_a_bank() -> void:
	var game = _match()
	if game == null: return
	# From the centre of the launch line, a shallow left roll enters the wide
	# gate directly and must earn nothing even with the defender well clear.
	game.defender_x = 4.1
	game.roll(-0.145, 1.0)
	_resolve_roll(game)
	check_eq(game.player_score, 0)
	check_eq(game.last_call, "No bank, no point")


func test_bank_into_each_gate_scores_its_own_value() -> void:
	for shot: Vector2 in [Vector2(-0.44, 1), Vector2(0.435, 2)]:
		var game = _match()
		if game == null: return
		game.defender_x = 4.0 if shot.x < 0.0 else -4.0
		game.roll(shot.x, 1.0)
		_resolve_roll(game)
		check_eq(game.player_score, int(shot.y), "a bank scores the value of its gate")


func test_defender_can_block_a_banked_ball() -> void:
	var game = _match()
	if game == null: return
	game.defender_x = -1.8
	game.roll(-0.44, 1.0)
	_resolve_roll(game)
	check_eq(game.player_score, 0)
	check_eq(game.last_call, "Blocked")


func test_computer_rolls_and_player_can_move_during_defense() -> void:
	var game = _match()
	if game == null: return
	game.roll(0.0, 0.0)
	_resolve_roll(game)
	for frame in 400:
		game.step(1.0 / 120.0, 1.0)
		if game.phase == game.Phase.ROLLING and not game.player_shooting(): break
	check_eq(game.phase, game.Phase.ROLLING, "the CPU releases its own ball")
	check(not game.player_shooting())
	check_gt(game.defender_x, 1.0, "the player can cover the right gate before release")
	_resolve_roll(game)


func test_regulation_and_overtime_compare_equal_possessions() -> void:
	var game = _match()
	if game == null: return
	for shot in 12:
		check_eq(game.player_shooting(), shot % 2 == 0)
		game._finish_roll("Missed", 0)
		game.step(1.0, 0.0)
	check(game.overtime(), "six tied pairs lead to overtime")
	game._finish_roll("Wide gate", 1)
	game.step(1.0, 0.0)
	check(not game.player_shooting(), "the CPU gets a reply even when behind")
	check(game.phase != game.Phase.FINISHED)
	game._finish_roll("Missed", 0)
	game.step(1.0, 0.0)
	check_eq(game.phase, game.Phase.FINISHED)
	check_eq(game.player_score, 1)
	check_eq(game.computer_score, 0)


func test_live_match_reaches_a_result_and_replay_clears_it() -> void:
	var game = _match()
	if game == null: return
	for frame in 7200:
		if game.phase == game.Phase.FINISHED: break
		if game.phase == game.Phase.AIM and game.player_shooting():
			var angle := -0.45 if game.possessions % 4 == 0 else 0.435
			game.roll(angle, 0.91)
		game.step(1.0 / 120.0, sin(float(frame) / 48.0))
	check_eq(game.phase, game.Phase.FINISHED)
	check_ge(game.possessions, 12)
	check_eq(game.possessions % 2, 0)
	check_ne(game.player_score, game.computer_score)
	game.reset(27)
	check_eq(game.phase, game.Phase.AIM)
	check(game.player_shooting())
	check_eq(game.possessions, 0)
	check_eq(game.player_score + game.computer_score, 0)


func test_both_sides_score_in_a_live_exchange() -> void:
	var game = _match()
	if game == null: return
	# Keep the shot and both defenders in their normal starting positions.
	# The CPU defends the opening bank and then chooses its own reply.
	game.roll(game.aim, 1.0)
	_resolve_roll(game)
	check_eq(game.last_call, "Wide gate  +1")
	check_eq(game.player_score, 1)
	check_eq(game.computer_score, 0)
	for frame in 400:
		if game.possessions == 1 and game.phase == game.Phase.RESULT: break
		game.step(1.0 / 120.0, 0.0)
	check_eq(game.phase, game.Phase.RESULT, "the CPU's own roll resolves")
	check(game.banked, "the CPU also needs a bank")
	check_eq(game.last_call, "Narrow gate  +2")
	check_eq(game.computer_score, 2, "the CPU scores through the narrow gate on its own possession")
	check_eq(game.player_score, 1, "the CPU goal only credits the CPU")


func test_power_window_and_overcharge_produce_different_real_rolls() -> void:
	var good = _match()
	if good == null: return
	if not good.has_method("charge_for"):
		check(false, "Zorvek has a timed power window")
		return
	good.charge_for(1.10)
	check_gt(good.charge, 0.9)
	good.release_charge()
	check_gt(good.velocity.length(), 22.0, "releasing before the top makes a strong roll")
	_resolve_roll(good)
	var late = _match()
	late.charge_for(1.16)
	check_eq(late.charge, 0.0, "overshooting drops the meter")
	check(late.overcharged)
	late.charge_for(0.9)
	check_eq(late.charge, 0.0, "holding longer cannot restart the meter")
	late.release_charge()
	check_lt(late.velocity.length(), 7.0)
	_resolve_roll(late)
	check_eq(late.last_call, "Came up short")
	check_eq(late.player_score, 0)


func test_dive_can_reach_a_ball_the_stationary_defender_misses() -> void:
	for wants_dive: bool in [false, true]:
		var game = _match()
		if game == null: return
		if not game.has_method("try_dive"):
			check(false, "Zorvek has a one-use dive")
			return
		check(not game.try_dive(-1), "no dive while shooting")
		game.roll(0.0, 0.0)
		_resolve_roll(game)
		game.step(0.96, 0.0)
		check(not game.player_shooting())
		check(not game.try_dive(-1), "the dive is reserved for a ball in flight")
		game.defender_x = -0.85
		game.roll(-0.44, 1.0)
		while game.phase == game.Phase.ROLLING and game.ball.y > -3.8:
			game.step(1.0 / 120.0, 0.0)
		if wants_dive:
			check(game.try_dive(-1))
			check(not game.try_dive(-1), "a possession gives one dive")
		_resolve_roll(game)
		check_eq(game.computer_score, 0 if wants_dive else 1)
		if wants_dive: check_eq(game.last_call, "Diving save")


func test_neutral_dive_at_release_follows_the_launch_direction() -> void:
	var game = _match()
	if game == null: return
	game.roll(0.0, 0.0)
	_resolve_roll(game)
	for frame in 400:
		game.step(1.0 / 120.0, 0.0)
		if game.phase == game.Phase.ROLLING: break
	check(game.can_dive())
	check_eq(game.ball.x, game.defender_x, "the ball has just launched from the center")
	var launch_direction := signf(game.velocity.x)
	check(game.try_dive(0.0), "a neutral dive works immediately after release")
	game.step(0.06, 0.0)
	check_gt(game.defender_x * launch_direction, 0.5, "the dive follows the live ball direction")


func test_cpu_shades_repeated_banks_but_mixed_banks_keep_it_centered() -> void:
	for repeated: bool in [true, false]:
		var game = _match()
		if game == null: return
		if not ("cpu_shade" in game):
			check(false, "Zorvek exposes the opponent's defensive shading")
			return
		for angle: float in [-0.45, -0.45 if repeated else 0.435]:
			game.roll(angle, 1.0)
			for frame in 600:
				game.step(1.0 / 120.0, 0.0)
				if game.player_shooting() and game.phase == game.Phase.AIM: break
		check_eq(game.cpu_shade, -1 if repeated else 0)
		if repeated: check_lt(game.defender_x, -1.0, "the CPU moves toward the familiar lane before release")
		game.reset(14)
		check_eq(game.cpu_shade, 0, "a rematch starts without remembered banks")


func test_identical_banks_have_variable_saves_and_repetition_hurts() -> void:
	var first_goals := 0
	var first_blocks := 0
	var third_goals := 0
	for seed_value in 24:
		var game = _match()
		if game == null: return
		game.reset(seed_value)
		for attempt in 3:
			var previous: int = game.player_score
			game.roll(-0.45, 0.85)
			_resolve_roll(game)
			if attempt == 0:
				first_goals += int(game.player_score > previous)
				first_blocks += int(game.last_call == "Blocked")
			if attempt == 2: third_goals += int(game.player_score > previous)
			for frame in 660:
				game.step(1.0 / 120.0, 0.0)
				if game.player_shooting() and game.phase == game.Phase.AIM: break
	check_gt(first_goals, 0, "a plausible bank can score")
	check_gt(first_blocks, 0, "the same bank can be caught")
	check_lt(third_goals, first_goals, "the repeated lane becomes harder to score through")
