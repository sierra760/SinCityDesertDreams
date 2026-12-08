# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Trajectory: a rising multiplier that burns out at a hidden point.
##
## On launch a burn-out multiplier M is drawn and kept hidden. The display
## climbs as exp(rate x seconds); cashing out at m < M returns floor(stake x m),
## reaching M first loses the stake. Multipliers are kept to hundredths.
##
## At a table playing from a city's luck a launch flown by hand has no M
## waiting: once off the pad, each stretch of the climb is drawn as it is
## reported (see `_reach`). The chances are those of the hidden M, but a
## launch cashed out early never draws the rest of its flight, so playing a
## launch once does not show where to cash out after a reload.
##
## Spot: `stake`. Actions: `launch` (commits; optional {auto: float} cash-out
## target), then `advance` {multiplier} as the display climbs (settles with a
## crash once it reaches M) and `cash_out` {multiplier}. Reported multipliers
## must be finite, at least 1.00 and never fall; one at or past the highest
## multiplier on the board is a burn-out, so every launch ends by then.
## Events: `launch` {auto},
## `cash_out` {multiplier, seconds}, `crash` {multiplier, seconds}, `settle`.
class_name TrajectoryGame
extends CasinoGame

const STAKE := &"stake"
const LAUNCH := &"launch"
const ADVANCE := &"advance"
const CASH_OUT := &"cash_out"
const HISTORY := 12
const MIN_TARGET := 1.01

var _burn_out := 1.0
var _current := 1.0
var _auto := 0.0
var _crashed := false
## True while a launch is flown stretch by stretch; `_burn_out` is then
## unknown until the engine burns out or the stake is cashed out.
var _stretches := false
var _history: Array[float] = []


func _init() -> void:
	kind = &"trajectory"


func commit_action() -> StringName:
	return LAUNCH


func commit_label() -> String:
	return "Launch"


func spots() -> Array[Dictionary]:
	return [_spot(STAKE, "Stake", "Cash out before burn-out", "stake")]


## The displayed multiplier `seconds` after launch, to hundredths.
static func multiplier_at(seconds: float) -> float:
	return hundredths(exp(CasinoParams.TRAJECTORY_RATE * maxf(0.0, seconds)))


## Seconds after launch at which the display reaches `multiplier`.
static func seconds_for(multiplier: float) -> float:
	return log(maxf(1.0, multiplier)) / CasinoParams.TRAJECTORY_RATE


## A multiplier rounded down to hundredths.
static func hundredths(value: float) -> float:
	return floorf(value * 100.0 + 0.000001) / 100.0


## The burn-out multiplier for a uniform draw `u` in [0, 1) when the engine
## does not fail on the pad.
static func burn_out_for(u: float) -> float:
	var raw := floorf(100.0 * CasinoParams.TRAJECTORY_EDGE / maxf(0.000001, 1.0 - u)) / 100.0
	return clampf(raw, 1.0, CasinoParams.TRAJECTORY_MAX_MULTIPLIER)


## The burn-out multiplier for a uniform draw `u` in [0, 1) of an engine
## still burning at `reached`: the curve of `burn_out_for` with everything
## up to `reached` ruled out. The chance of climbing on past m is
## (reached + 0.01) / (m + 0.01), which is the chance of passing m from the
## pad divided by that of passing `reached`.
static func burn_out_after(reached: float, u: float) -> float:
	var next := roundi(reached * 100.0) + 1
	var raw := floorf(float(next) / maxf(0.000001, 1.0 - u))
	return minf(maxf(raw, float(next)) / 100.0, CasinoParams.TRAJECTORY_MAX_MULTIPLIER)


## Chance that a launch ends at once at 1.00x: the pad failure, plus every
## curve draw whose burn-out multiplier comes to 1.00.
static func instant_loss_chance() -> float:
	var pad := 1.0 / float(CasinoParams.TRAJECTORY_FAIL_ONE_IN)
	var curve := clampf(1.0 - 100.0 * CasinoParams.TRAJECTORY_EDGE / 101.0, 0.0, 1.0)
	return pad + (1.0 - pad) * curve


## The same chance as "one launch in N", to the nearest whole launch.
static func instant_loss_one_in() -> int:
	return maxi(1, roundi(1.0 / instant_loss_chance()))


## Whole dollars returned for cashing `stake` out at `multiplier`.
static func payout(stake: int, multiplier: float) -> int:
	@warning_ignore("integer_division")
	return stake * roundi(hundredths(multiplier) * 100.0) / 100


## Tests only: the next launches burn out at these multipliers.
func rig(values: Array) -> void:
	_rigged = values.duplicate()


func _on_round_start() -> void:
	_burn_out = 1.0
	_current = 1.0
	_auto = 0.0
	_crashed = false
	_stretches = false


## Reports and cash-outs are taken into a city's luck with their multiplier,
## once they have been checked (see `_act` and `_reach`).
func _choice(_action: StringName, _payload: Dictionary) -> String:
	return ""


func _playing_actions() -> Array[Dictionary]:
	return [_action(CASH_OUT, "Cash out", true, true), _action(ADVANCE, "Climb", true, false)]


func _act(action: StringName, payload: Dictionary) -> Dictionary:
	match action:
		LAUNCH:
			var auto := 0.0
			if payload.has("auto"):
				auto = float(payload["auto"])
				if not is_finite(auto) or auto < MIN_TARGET or auto > CasinoParams.TRAJECTORY_MAX_MULTIPLIER:
					return _refuse(CasinoLines.BAD_TARGET)
				auto = hundredths(auto)
			_launch(auto)
			return _accept()
		ADVANCE, CASH_OUT:
			var m := float(payload.get("multiplier", -1.0))
			if not is_finite(m) or m < 1.0:
				return _refuse(CasinoLines.BAD_MULTIPLIER)
			# No burn-out is drawn above the highest multiplier, so a report at
			# or past it has reached the burn-out whatever was drawn.
			m = hundredths(minf(m, CasinoParams.TRAJECTORY_MAX_MULTIPLIER))
			if m < _current:
				return _refuse(CasinoLines.MULTIPLIER_FALLS)
			var burned := (not _reach(m)) if _stretches else m >= _burn_out
			if burned:
				_crash()
				return {"ok": true, "reason": "", "stake": 0, "crashed": true}
			_current = m
			if action == CASH_OUT:
				if _stretches:
					# The board shows where the engine would have burned
					# out. It is drawn only now, with the cash-out taken in,
					# so it says nothing about a flight that goes on instead.
					_rng.stir(-roundi(m * 100.0))
					_burn_out = burn_out_after(m, _rng.randf())
				_cash_out(m)
			return {"ok": true, "reason": "", "stake": 0, "crashed": false}
	return _refuse(CasinoLines.ACTION_UNAVAILABLE)


func _launch(auto: float) -> void:
	state = PLAYING
	_auto = auto
	if not _rigged.is_empty():
		_burn_out = clampf(hundredths(float(_rigged.pop_front())), 1.0, CasinoParams.TRAJECTORY_MAX_MULTIPLIER)
	else:
		# The cash-out target is part of the launch: a city's luck takes it
		# in, so a launch with one target says nothing of one with another.
		_rng.stir(roundi(auto * 100.0))
		if _rng.below(CasinoParams.TRAJECTORY_FAIL_ONE_IN) == 0:
			_burn_out = 1.0
		else:
			_burn_out = burn_out_for(_rng.randf())
		_stretches = _rng.stirs and auto <= 0.0 and _burn_out > 1.0
	_emit({"kind": "launch", "auto": auto})
	if _burn_out <= 1.0:
		_crash()
	elif auto > 0.0:
		if auto < _burn_out:
			_current = auto
			_cash_out(auto)
		else:
			_crash()
	elif _stretches:
		# Off the pad and burning at 1.00x is all that is settled so far.
		_burn_out = 0.0


## Fly a launch that is drawn stretch by stretch on from the multiplier
## reached to `m`, with `m` taken into the luck first. False when the engine
## burns out on the way; `_burn_out` then says where.
func _reach(m: float) -> bool:
	if m <= _current:
		return true
	_rng.stir(roundi(m * 100.0))
	var end := burn_out_after(_current, _rng.randf())
	if end > m:
		return true
	_burn_out = end
	return false


func _cash_out(m: float) -> void:
	var returned := payout(int(_bets.get(STAKE, 0)), m)
	_emit({"kind": "cash_out", "multiplier": m, "seconds": seconds_for(m)})
	_record()
	_settle(returned, "Cashed out at %.2fx." % m, {"multiplier": m, "burn_out": _burn_out}, _plain_reaction(returned))


func _crash() -> void:
	_crashed = true
	_current = _burn_out
	_emit({"kind": "crash", "multiplier": _burn_out, "seconds": seconds_for(_burn_out)})
	_record()
	var summary := "Engine failure on the pad." if _burn_out <= 1.0 else "Burn-out at %.2fx." % _burn_out
	_settle(0, summary, {"multiplier": 0.0, "burn_out": _burn_out}, "crash")


func _record() -> void:
	_history.push_front(_burn_out)
	while _history.size() > HISTORY:
		_history.pop_back()


func _view() -> Dictionary:
	return {
		"multiplier": _current,
		"auto": _auto,
		"crashed": _crashed,
		"burn_out": _burn_out if state == SETTLED else 0.0,
		"history": _history.duplicate(),
		"rate": CasinoParams.TRAJECTORY_RATE,
	}
