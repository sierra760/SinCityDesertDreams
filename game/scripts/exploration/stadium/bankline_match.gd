# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The match runs in metres on a flat court. The view can only supply input
## and draw this state. CPU and human rolls use the same ball and board rules.
extends RefCounted

signal play_cue(cue: StringName)

enum Phase { AIM, ROLLING, RESULT, FINISHED }

const SHOTS_PER_SIDE := 6
const HALF_WIDTH := 4.7
const LAUNCH_Z := 7.4
const GOAL_Z := -8.0
const DEFENSE_Z := -6.35
const BALL_RADIUS := 0.14
const BOARD_EDGE := HALF_WIDTH - BALL_RADIUS
const REBOUND := 0.82
const DRAG := 2.2
const FOOT_SPEED := 5.5
const MAX_ANGLE := 1.07
const CHARGE_TIME := 1.15
const RELEASE_BAND := 0.88
const DIVE_TIME := 0.24
const DIVE_RECOVERY := 0.40
const DIVE_SPEED := 10.5
const DIVE_REACH := 0.58
const SCOUTED_SHOTS := 5
const CPU_WINDUP := 1.55
# The two marked openings at the downcourt end, in metres.
const WIDE_GATE := Vector2(-2.25, 2.25)
const NARROW_GATE := Vector2(2.35, 1.35)
const _BLOCK_RADIUS := 0.54 + BALL_RADIUS
const _FIXED_STEP := 1.0 / 120.0

var phase: Phase = Phase.AIM
var player_score := 0
var computer_score := 0
var possessions := 0
var aim := -0.45
var defender_x := 0.0
var ball := Vector2(0, LAUNCH_Z)
var velocity := Vector2.ZERO
var banked := false
var last_call := ""
var phase_time := 0.0
var charge := 0.0
var overcharged := false
var dive_used := false
var cpu_shade := 0

var _rng := RandomNumberGenerator.new()
var _defense_rng := RandomNumberGenerator.new()
var _bank_history: Array[int] = []
var _dive_direction := 0.0
var _dive_left := 0.0
var _recovery_left := 0.0
var _cpu_power := 0.0
var _cpu_angle := 0.0
var _cpu_reaction := 0.0
var _cpu_target := 0.0
var _cpu_read_error := 0.0
var _cpu_reads_at := 0.0
var _accumulator := 0.0


func reset(seed_value: int) -> void:
	_rng.seed = seed_value
	_defense_rng.seed = seed_value ^ 7219
	_bank_history.clear()
	player_score = 0
	computer_score = 0
	possessions = 0
	_accumulator = 0.0
	_prepare_shot()


func player_shooting() -> bool:
	return possessions % 2 == 0


func overtime() -> bool:
	return possessions >= SHOTS_PER_SIDE * 2


func aim_at(angle: float) -> void:
	if phase == Phase.AIM and player_shooting():
		aim = clampf(angle, -MAX_ANGLE, MAX_ANGLE)


func charge_for(delta: float) -> void:
	if phase != Phase.AIM or not player_shooting() or overcharged: return
	charge += maxf(delta, 0.0) / CHARGE_TIME
	if charge >= 1.0:
		overcharged = true
		charge = 0.0
		play_cue.emit(&"fumble")


func cancel_charge() -> void:
	charge = 0.0
	overcharged = false


func release_charge() -> void:
	if phase != Phase.AIM or not player_shooting(): return
	roll(aim, charge, overcharged)
	cancel_charge()


func can_dive() -> bool:
	return phase == Phase.ROLLING and not player_shooting() and not dive_used and ball.y > DEFENSE_Z


func try_dive(axis: float) -> bool:
	if not can_dive(): return false
	_dive_direction = signf(axis) if absf(axis) > 0.15 else signf(ball.x - defender_x)
	# At release the ball can still be centered over the defender.
	if is_zero_approx(_dive_direction): _dive_direction = signf(velocity.x)
	if is_zero_approx(_dive_direction): return false
	dive_used = true
	_dive_left = DIVE_TIME
	_recovery_left = DIVE_RECOVERY
	play_cue.emit(&"dive")
	return true


func dive_lean() -> float:
	if _dive_left > 0.0:
		return _dive_direction * smoothstep(0.0, 0.09, DIVE_TIME - _dive_left)
	return _dive_direction * smoothstep(0.0, DIVE_RECOVERY, _recovery_left)


func roll(angle: float, power: float, fumbled: bool = false) -> void:
	if phase != Phase.AIM: return
	aim = clampf(angle, -MAX_ANGLE, MAX_ANGLE)
	var speed := 6.0 if fumbled else lerpf(10.0, 24.0, clampf(power, 0.0, 1.0))
	velocity = Vector2(sin(aim), -cos(aim)) * speed
	phase = Phase.ROLLING
	phase_time = 0.0
	_cpu_reaction = _rng.randf_range(0.26, 0.39)
	if player_shooting():
		# Errors are per release, rather than a coin flip after the player
		# sees a catch. The defender still has to get a hand to the ball.
		_cpu_read_error = _defense_rng.randf_range(-0.9, 0.9)
		if cpu_shade != 0: _cpu_reaction -= 0.075
	_cpu_reads_at = _cpu_reaction
	play_cue.emit(&"roll")


func step(delta: float, defend_axis: float) -> void:
	if phase == Phase.FINISHED: return
	_accumulator += clampf(delta, 0.0, 1.0)
	while _accumulator >= _FIXED_STEP:
		_accumulator -= _FIXED_STEP
		_tick(_FIXED_STEP, defend_axis)


func _tick(delta: float, defend_axis: float) -> void:
	phase_time += delta
	match phase:
		Phase.AIM:
			if player_shooting(): return
			_move_player(delta, defend_axis)
			aim = lerpf(0.0, _cpu_angle, smoothstep(0.24, CPU_WINDUP - 0.16, phase_time))
			if phase_time >= CPU_WINDUP: roll(aim, _cpu_power)
		Phase.ROLLING:
			if player_shooting():
				_move_computer(delta)
			else:
				_move_player(delta, defend_axis)
			_advance_ball(delta)
		Phase.RESULT:
			_advance_dive(delta)
			if phase_time >= 0.94: _next_shot()


func _move_player(delta: float, axis: float) -> void:
	var speed := axis * FOOT_SPEED
	if _dive_left > 0.0: speed = _dive_direction * DIVE_SPEED
	elif _recovery_left > 0.0: speed *= 0.25
	defender_x = clampf(defender_x + speed * delta, -BOARD_EDGE, BOARD_EDGE)
	_advance_dive(delta)


func _advance_dive(delta: float) -> void:
	if _dive_left > 0.0: _dive_left = maxf(0.0, _dive_left - delta)
	else: _recovery_left = maxf(0.0, _recovery_left - delta)


func _move_computer(delta: float) -> void:
	if phase_time < _cpu_reaction: return
	# The defender reads the current direction and commits briefly. It sees
	# the actual bounce when it happens and can recover from a wrong read.
	if phase_time >= _cpu_reads_at:
		var seconds := maxf(0.0, (DEFENSE_Z - ball.y) / velocity.y)
		_cpu_target = clampf(ball.x + velocity.x * minf(seconds, 0.32) + _cpu_read_error, -BOARD_EDGE, BOARD_EDGE)
		_cpu_reads_at = phase_time + 0.10
	defender_x = move_toward(defender_x, _cpu_target, FOOT_SPEED * delta)


func _advance_ball(delta: float) -> void:
	var next := ball + velocity * delta
	if absf(next.x) > BOARD_EDGE:
		var side := signf(next.x) * BOARD_EDGE
		var fraction := (side - ball.x) / (next.x - ball.x)
		var contact := ball.lerp(next, fraction)
		if _cross_court(contact): return
		banked = true
		play_cue.emit(&"bank")
		velocity.x *= -REBOUND
		next = ball + velocity * (1.0 - fraction) * delta
	if _cross_court(next): return
	velocity = velocity.move_toward(Vector2.ZERO, DRAG * delta)
	if velocity.length_squared() < 0.01: _finish_roll("Came up short", 0)


## Split movement on the board before testing the lines. A fast ball cannot
## skip past the narrow gate or through the defender between physics ticks.
func _cross_court(next: Vector2) -> bool:
	if ball.y >= DEFENSE_Z and next.y < DEFENSE_Z:
		var intercept := lerpf(ball.x, next.x, (ball.y - DEFENSE_Z) / (ball.y - next.y))
		if player_shooting() and banked:
			_bank_history.append(int(signf(intercept)) if absf(intercept) >= 0.7 else 0)
			if _bank_history.size() > SCOUTED_SHOTS: _bank_history.pop_front()
		var gap := intercept - defender_x
		var diving := not player_shooting() and _dive_left > 0.0
		var reaches := diving and gap * _dive_direction > 0.0 and absf(gap) <= _BLOCK_RADIUS + DIVE_REACH
		if absf(gap) <= _BLOCK_RADIUS or reaches:
			ball = Vector2(intercept, DEFENSE_Z)
			_finish_roll("Diving save" if diving else "Blocked", 0)
			play_cue.emit(&"save" if diving else &"block")
			return true
	if next.y <= GOAL_Z:
		ball.x = lerpf(ball.x, next.x, (ball.y - GOAL_Z) / (ball.y - next.y))
		ball.y = GOAL_Z
		if _inside_gate(WIDE_GATE): _award_gate("Wide gate", 1)
		elif _inside_gate(NARROW_GATE): _award_gate("Narrow gate", 2)
		else: _finish_roll("Missed the gates", 0)
		return true
	ball = next
	return false


func _inside_gate(gate: Vector2) -> bool:
	return absf(ball.x - gate.x) <= gate.y * 0.5 - BALL_RADIUS


func _award_gate(label: String, points: int) -> void:
	if banked:
		_finish_roll("%s  +%d" % [label, points], points)
		play_cue.emit(&"goal")
	else: _finish_roll("No bank, no point", 0)


func _finish_roll(call: String, points: int) -> void:
	if player_shooting(): player_score += points
	else: computer_score += points
	last_call = call
	velocity = Vector2.ZERO
	phase = Phase.RESULT
	phase_time = 0.0


func _next_shot() -> void:
	possessions += 1
	if possessions >= SHOTS_PER_SIDE * 2 and possessions % 2 == 0 and player_score != computer_score:
		phase = Phase.FINISHED
		play_cue.emit(&"whistle")
	else:
		_prepare_shot()


func _prepare_shot() -> void:
	phase = Phase.AIM
	phase_time = 0.0
	ball = Vector2(0, LAUNCH_Z)
	velocity = Vector2.ZERO
	banked = false
	last_call = ""
	cancel_charge()
	dive_used = false
	_dive_left = 0.0
	_recovery_left = 0.0
	_dive_direction = 0.0
	cpu_shade = _scouted_lane() if player_shooting() else 0
	defender_x = _rng.randf_range(-0.65, 0.65) + cpu_shade * 1.72 if player_shooting() else 0.0
	_cpu_target = 0.0
	aim = -0.45 if player_shooting() else 0.0
	if not player_shooting():
		var gate := NARROW_GATE if _rng.randf() < 0.55 else WIDE_GATE
		var board := BOARD_EDGE if _rng.randf() < 0.5 else -BOARD_EDGE
		# Unfold one damped reflection to find the nominal angle. The
		# opponent varies power and aim instead of targeting a guaranteed goal.
		_cpu_angle = atan((board + (board - gate.x) / REBOUND) / (LAUNCH_Z - GOAL_Z))
		_cpu_angle += _rng.randf_range(-0.052, 0.052)
		_cpu_power = _rng.randf_range(0.61, 0.99)


## The next stance is based only on banked balls that the defender has seen
## cross its line, including ones it blocked. Mixed lanes dilute the read.
func _scouted_lane() -> int:
	for lane: int in [-1, 1]:
		var seen := _bank_history.count(lane)
		if seen >= 2 and seen * 3 >= _bank_history.size() * 2: return lane
	return 0
