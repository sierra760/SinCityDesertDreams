# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The rules sheet says what the tables do at their limits.
extends "res://tests/test_case.gd"

const LIMITS := {"minimum": 100, "maximum": 1000}


func _card(rank: int, suit: int) -> Dictionary:
	return {"rank": rank, "suit": suit}


func _enabled(game: CasinoGame, id: StringName) -> bool:
	for action: Dictionary in game.actions():
		if StringName(action["id"]) == id:
			return bool(action.get("enabled", false))
	return false


func _deal_pair(bet: int) -> BlackjackGame:
	var game := BlackjackGame.new()
	game.begin(CasinoRng.new(3), LIMITS)
	game.rig([_card(8, 0), _card(6, 1), _card(8, 2), _card(10, 3), _card(3, 0), _card(2, 1)])
	game.place_bet(BlackjackGame.MAIN, bet)
	game.act(BlackjackGame.DEAL)
	return game


func test_blackjack_rules_say_when_a_bet_cannot_double_or_split() -> void:
	var half := _deal_pair(500)
	check(_enabled(half, BlackjackGame.DOUBLE), "half the maximum can double")
	check(_enabled(half, BlackjackGame.SPLIT), "half the maximum can split")
	half.act(BlackjackGame.SPLIT)
	check(not _enabled(half, BlackjackGame.DOUBLE), "after the split a third bet no longer fits")
	var over := _deal_pair(600)
	check(not _enabled(over, BlackjackGame.DOUBLE), "over half the maximum cannot double")
	check(not _enabled(over, BlackjackGame.SPLIT), "over half the maximum cannot split")
	for keyboard: bool in [true, false]:
		var rules := CasinoTableOverlay.rules_text(&"blackjack", &"arcology_comstock", LIMITS, keyboard)
		check(rules.contains("a bet over half the maximum cannot double or split"), rules)
		check(rules.contains("after a split a hand can double only while a third bet still fits"), rules)


func test_launch_rules_name_the_highest_multiplier() -> void:
	for keyboard: bool in [true, false]:
		var rules := CasinoTableOverlay.rules_text(&"trajectory", &"arcology_orbit", LIMITS, keyboard)
		check(rules.contains("No engine lasts to 1,000x"), rules)


## Every rules sheet, at every venue, says what a heavy loss costs the mayor,
## that the money is virtual, and how a large stake is confirmed.
func test_every_rules_sheet_states_the_house_rules() -> void:
	var sheets := 0
	for venue: StringName in ResortThemes.venues():
		for kind: StringName in ResortThemes.games(venue):
			for keyboard: bool in [true, false]:
				var rules := CasinoTableOverlay.rules_text(kind, venue, LIMITS, keyboard)
				var label := "%s %s %s" % [venue, kind, "keyboard" if keyboard else "touch"]
				sheets += 1
				check(rules.contains("Leave a casino having lost more than half of what the city had when you walked in, and voters get a recall election."), "%s rules state the recall rule" % label)
				check(rules.contains("Casino funds are virtual city money. They cannot be purchased with real money, withdrawn, exchanged or redeemed for prizes."), "%s rules say the money is virtual" % label)
				check(rules.contains("asks first: choose Confirm bet") and rules.contains("Pressing the same button again never confirms."), "%s rules explain the large-stake question" % label)
				check(not rules.contains("again to confirm") and not rules.contains("button again plays"), "%s rules never say that pressing a button again confirms" % label)
				if not keyboard:
					for key_text: String in ["Keys:", "Enter", "Escape", "(Y)", "(N)", "(A)"]:
						check(not rules.contains(key_text), "%s rules name no key: %s" % [label, key_text])
	check_eq(sheets, (14 * 6 + 2) * 2, "fourteen resorts with six games each and the store's two")


## The controller paragraph is written only for a controller in use.
func test_rules_explain_the_controller_only_when_one_is_in_use() -> void:
	var without := CasinoTableOverlay.rules_text(&"roulette", &"arcology_comstock", LIMITS, true)
	check(not without.contains("Controller:"), without)
	var sheet: Callable = CasinoTableOverlay.rules_text
	var with_pad := String(sheet.call(&"roulette", &"arcology_comstock", LIMITS, false, true))
	check(with_pad.contains("Controller: the D-pad or the left stick moves between the table, the chips and the buttons."), with_pad)
	check(with_pad.contains("Hold a direction to keep moving."), with_pad)
	check(with_pad.contains("The right button answers Cancel, finishes the animation and then leaves between rounds."), with_pad)


## A sheet written for a controller names its buttons at every table: no
## key and no tap.
func test_controller_rules_name_no_key_and_no_tap() -> void:
	var sheet: Callable = CasinoTableOverlay.rules_text
	for venue: StringName in ResortThemes.venues():
		for kind: StringName in ResortThemes.games(venue):
			var rules := String(sheet.call(kind, venue, LIMITS, false, true))
			var label := "%s %s controller" % [venue, kind]
			check(rules.contains("Controller:"), "%s rules explain the controller" % label)
			check(rules.contains("asks first: choose Confirm bet or Cancel."), "%s rules explain the large-stake question" % label)
			for text: String in ["Keys:", "Enter", "Escape", "(Y)", "(N)", "(A)", "Tab ", " tap ", " tap.", "keys 1 to 5"]:
				check(not rules.contains(text), "%s rules name no key and no tap: %s" % [label, text])
	var poker := String(sheet.call(&"video_poker", &"arcology_comstock", LIMITS, false, true))
	check(poker.contains("hold the ones you want (move to each and press the bottom button)"), poker)


## The stake question ends by naming the answer for the device in use.
func test_the_stake_question_names_the_device_in_use() -> void:
	var question: Callable = CasinoLines.confirm_stake
	check(String(question.call(8000, 8000)).ends_with(" Y confirms, N cancels."), "keys are named for a keyboard")
	check_eq(String(question.call(8000, 8000, false)), "Bet $8,000 of the city's $8,000? " + CasinoLines.RECALL_RULE, "touch has the two buttons on screen and no more to say")
	var pad := String(question.call(8000, 8000, false, false, true))
	check(pad.ends_with(" Choose Confirm bet or Cancel; the right button also cancels."), pad)
	check(not pad.contains("Y confirms"), pad)
	var raise := String(question.call(8000, 8000, true, true, true))
	check(raise.begins_with("Raise this hand to $8,000") and raise.ends_with("the right button also cancels.") and not raise.contains("Y confirms"), raise)
