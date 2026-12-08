# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Random source for casino games.
##
## Separate from the simulation's random stream so that play never changes
## what the city does next. Tests pass a seed; the tables play from the one
## source the city keeps and saves (`CasinoSystem.luck`).
class_name CasinoRng
extends RefCounted

## Set on the source a city saves. A game stirs each round's bets into it
## before the round draws, and each choice made during the round before
## anything follows from it, so a reload repeats a round exactly when the
## same bets and choices are made, and playing a round once does not show
## what a different bet or choice would have brought. Nothing is drawn from
## such a source before a round is committed: a shoe is not shuffled ahead
## (see CasinoDeck). Other sources ignore `stir` and repeat by seed alone.
var stirs := false

## Keeps a glance apart from the draw that would come next.
const GLANCE_SALT := 0x474c414e4345

var _rng := RandomNumberGenerator.new()


## A negative seed draws a fresh one; any other value repeats exactly.
func _init(seed_value: int = -1) -> void:
	_rng.seed = randi() if seed_value < 0 else seed_value


## Integer in [0, n). Returns 0 when n is 1 or less.
func below(n: int) -> int:
	if n <= 1:
		return 0
	return _rng.randi_range(0, n - 1)


## Float in [0, 1).
func randf() -> float:
	var value := _rng.randf()
	return value if value < 1.0 else 0.0


## Shuffle `items` in place (Fisher–Yates, drawing with below()).
func shuffle(items: Array) -> void:
	var i := items.size() - 1
	while i > 0:
		var j := below(i + 1)
		var held: Variant = items[i]
		items[i] = items[j]
		items[j] = held
		i -= 1


## Fold `value` into the stream of a source that stirs.
func stir(value: int) -> void:
	if not stirs:
		return
	_rng.state = _rng.state ^ value
	# Two steps carry the folded bits through the whole state.
	_rng.randi()
	_rng.randi()


## Integer in [0, n) read off where the stream stands without moving it on:
## the answer stays the same until something is drawn or stirred in. For
## what a table shows before any bet is placed.
func glance(n: int) -> int:
	if n <= 1:
		return 0
	var held := _rng.state
	_rng.state = held ^ GLANCE_SALT
	_rng.randi()
	_rng.randi()
	var value := _rng.randi_range(0, n - 1)
	_rng.state = held
	return value


func state() -> int:
	return _rng.state


func set_state(value: int) -> void:
	_rng.state = value
