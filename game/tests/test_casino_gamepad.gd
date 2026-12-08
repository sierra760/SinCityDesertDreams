# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A controller alone plays the tables, through Main: the D-pad moves between
## the table, the chips and the buttons, the bottom button presses what has
## focus (and pressed again does the same thing again), and the right button
## cancels or leaves.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const COMSTOCK := &"arcology_comstock"
const PREFERENCES := "user://casino-gamepad.cfg"
const SIDES: Array[Side] = [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]
const DPAD := {SIDE_LEFT: JOY_BUTTON_DPAD_LEFT, SIDE_TOP: JOY_BUTTON_DPAD_UP, SIDE_RIGHT: JOY_BUTTON_DPAD_RIGHT, SIDE_BOTTOM: JOY_BUTTON_DPAD_DOWN}

var host: GameHost
var overlay: CasinoTableOverlay
var founded := false
## The clock the table's press guard reads, moved by hand.
var now_ms := 0


func before_all() -> void:
	CasinoTableOverlay.animation_scale = 0.0


func after_all() -> void:
	CasinoTableOverlay.animation_scale = 1.0


func before_each() -> void:
	host = MAIN.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)
	founded = false


func after_each() -> void:
	host.free()
	if FileAccess.file_exists(PREFERENCES):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFERENCES))
	await physics_frame


## Found a city with `funds` and sit down at `kind`.
func seat(kind: StringName, funds: int = 200000, resort: StringName = COMSTOCK) -> void:
	if not founded:
		founded = true
		host.begin_city(flat_city(funds), {}, 7, CityStats.new())
	host.sim.city.funds = funds
	check(host.open_casino_table(resort, kind, CasinoRng.new(4)), "fixture: %s opens" % kind)
	overlay = host.casino_overlay
	now_ms += 5000
	overlay.press_clock = func() -> int: return now_ms
	await frames()


func frames(count: int = 3) -> void:
	for frame in count:
		await process_frame


## One controller button, pressed and released `after_ms` after the last.
func pad(button: JoyButton, after_ms: int = 600) -> void:
	now_ms += after_ms
	for pressed: bool in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = pressed
		root.push_input(event, true)
	await frames()


## The left stick at `value` along `axis`, with no time passing.
func stick(value: float, axis: JoyAxis = JOY_AXIS_LEFT_X) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	root.push_input(event, true)


## One D-pad button going down or coming up, with no time passing.
func dpad(button: JoyButton, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = pressed
	root.push_input(event, true)


## Hold time passing on the table, apart from the frames the suite waits for.
func hold(seconds: float) -> void:
	overlay.stage.call("advance_hold", seconds)


func focused() -> Control:
	return root.gui_get_focus_owner()


func action(id: StringName) -> Button:
	var found: Button = overlay.bet_bar.action_buttons.get(id, null)
	return found if found != null and found.is_visible_in_tree() else null


## The D-pad presses that lead from `from` to `target` by the focus
## neighbors the engine would choose, or [] when there is no way.
func _route(from: Control, target: Control) -> Array[Side]:
	var came := {from: null}
	var queue: Array[Control] = [from]
	while not queue.is_empty():
		var at: Control = queue.pop_front()
		if at == target:
			break
		for side: Side in SIDES:
			var next := at.find_valid_focus_neighbor(side)
			if next != null and not came.has(next) and overlay.is_ancestor_of(next):
				came[next] = [at, side]
				queue.append(next)
	var route: Array[Side] = []
	if not came.has(target):
		return route
	var step: Control = target
	while came[step] != null:
		route.push_front(came[step][1] as Side)
		step = came[step][0]
	return route


## Steer focus to `target` with the D-pad alone. On the table a press moves
## the chosen spot or card first and leaves at the table's edge, so each
## step is pressed until focus moves on.
func reach(target: Control, label: String) -> bool:
	if target == null:
		check(false, "%s is on screen" % label)
		return false
	for attempt in 6:
		var from := focused()
		if from == target or from == null:
			break
		for side: Side in _route(from, target):
			var at := focused()
			for press in 24:
				await pad(DPAD[side])
				if focused() != at:
					break
			if focused() == at:
				break
	check(focused() == target, "the D-pad reaches %s (focus stopped on %s)" % [label, focused().name if focused() != null else "nothing"])
	return focused() == target


func cards() -> int:
	return (((overlay.game.view_state()["hands"] as Array)[0] as Dictionary)["cards"] as Array).size()


func test_bottom_button_on_hit_hits_again_and_again() -> void:
	await seat(&"blackjack")
	# Player 2+3 against 9+8; then the shoe gives 2, 2, 2, 3.
	overlay.game.rig([CasinoDeck.card(2, 0), CasinoDeck.card(9, 1), CasinoDeck.card(3, 2), CasinoDeck.card(8, 3),
		CasinoDeck.card(2, 1), CasinoDeck.card(2, 2), CasinoDeck.card(2, 3), CasinoDeck.card(3, 0)])
	overlay.press_chip(0)
	await frames()
	if not await reach(action(&"deal"), "Deal"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.PLAYING, "the bottom button on Deal deals")
	check_eq(cards(), 2)
	if not await reach(action(&"hit"), "Hit"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(cards(), 3, "the bottom button on Hit draws a card")
	check(focused() == action(&"hit"), "focus stays on Hit")
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.PLAYING, "a second press does not stand")
	check_eq(cards(), 4, "it hits again")
	await pad(JOY_BUTTON_A, 150)
	check_eq(cards(), 5, "and again, however quickly it follows")
	check(focused() == action(&"hit"), "with focus still on Hit")
	if not await reach(action(&"stand"), "Stand"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.SETTLED, "Stand, chosen with the D-pad, stands")
	await pad(JOY_BUTTON_B)
	await frames()
	check(not host.is_casino_open(), "the right button leaves between rounds")
	while host.notice_dialog.is_open():
		host.notice_dialog.dismiss()


func test_dpad_chooses_a_spot_and_the_bottom_button_bets_on_it() -> void:
	await seat(&"roulette")
	if not await reach(overlay.stage, "the table"):
		return
	var first := overlay.stage.selected_spot
	await pad(JOY_BUTTON_DPAD_UP)
	var second := overlay.stage.selected_spot
	check_ne(second, first, "the D-pad moves the chosen spot")
	check(focused() == overlay.stage, "and stays on the table")
	await pad(JOY_BUTTON_DPAD_RIGHT)
	var spot := overlay.stage.selected_spot
	check_ne(spot, second, "in each direction")
	check(overlay.bet_bar.spot_label.text.contains(overlay.stage.spot_label(spot)), "the readout names the chosen spot: %s" % overlay.bet_bar.spot_label.text)
	# A straight run off the table's lower edge is a way out, not a choice.
	for press in 12:
		if focused() != overlay.stage:
			break
		await pad(JOY_BUTTON_DPAD_DOWN)
	check(focused() != overlay.stage and focused() != null, "running down off the table moves on to the buttons")
	check_eq(overlay.stage.selected_spot, spot, "and leaves the chosen spot where it was")
	check(overlay.bet_bar.spot_label.text.contains(overlay.stage.spot_label(spot)), "the readout still names it: %s" % overlay.bet_bar.spot_label.text)
	if not await reach(overlay.stage, "the table again"):
		return
	check_eq(overlay.stage.selected_spot, spot, "coming back to the table finds the same spot")
	await pad(JOY_BUTTON_A)
	check_eq(int(overlay.game.bets().get(spot, 0)), 100, "the bottom button puts a chip on it")
	await pad(JOY_BUTTON_A)
	check_eq(int(overlay.game.bets().get(spot, 0)), 200, "and another")
	check(focused() == overlay.stage, "focus stays on the table")
	if await reach(overlay.bet_bar.chip_buttons[2], "the $500 chip"):
		await pad(JOY_BUTTON_A)
		check_eq(int(overlay.game.bets().get(spot, 0)), 700, "a chip chosen with the D-pad raises the stake")
	if await reach(overlay.bet_bar.minus_button, "the minus button"):
		await pad(JOY_BUTTON_A)
		check_eq(int(overlay.game.bets().get(spot, 0)), 200, "minus lowers it")
	overlay.game.rig([17])
	if not await reach(action(&"spin"), "Spin"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.SETTLED, "the bottom button on Spin spins")
	await pad(JOY_BUTTON_B)
	await frames()
	check(not host.is_casino_open(), "the right button leaves")
	while host.notice_dialog.is_open():
		host.notice_dialog.dismiss()


func test_dpad_holds_poker_cards() -> void:
	await seat(&"video_poker")
	overlay.press_chip(0)
	await frames()
	if not await reach(action(&"deal"), "Deal"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.PLAYING, "fixture: five cards are dealt")
	if not await reach(overlay.stage, "the cards"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.view_state()["held"], [true, false, false, false, false], "the bottom button holds the first card")
	await pad(JOY_BUTTON_DPAD_RIGHT)
	await pad(JOY_BUTTON_DPAD_RIGHT)
	check(focused() == overlay.stage, "the D-pad moves along the hand")
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.view_state()["held"], [true, false, true, false, false], "and holds the third")
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.view_state()["held"], [true, false, false, false, false], "pressed again it lets the card go")
	await pad(JOY_BUTTON_DPAD_LEFT)
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.view_state()["held"], [true, true, false, false, false])
	if not await reach(action(&"draw"), "Draw"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.SETTLED, "the bottom button on Draw draws")
	overlay.perform_action(&"next")
	host.escape()
	while host.notice_dialog.is_open():
		host.notice_dialog.dismiss()


func test_a_controller_answers_the_large_stake_question() -> void:
	await seat(&"blackjack", 8000)
	overlay.game.rig([CasinoDeck.card(10, 0), CasinoDeck.card(9, 1), CasinoDeck.card(7, 2), CasinoDeck.card(8, 3)])
	overlay.press_chip(4)
	await frames()
	check_eq(overlay.game.total_staked(), 8000, "fixture: Max is the whole treasury")
	if not await reach(action(&"deal"), "Deal"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.BETTING, "the first press only asks")
	check(action(&"confirm_stake") != null and action(&"cancel_stake") != null, "with Confirm bet and Cancel")
	check(action(&"cancel_stake") != null and focused() == action(&"cancel_stake"), "focus waits on Cancel")
	for press in 4:
		await pad(JOY_BUTTON_A, 150)
		check_eq(overlay.game.state, CasinoGame.BETTING, "hammering the bottom button never deals (press %d)" % (press + 2))
		check_eq(host.sim.city.funds, 8000)
	if action(&"cancel_stake") == null:
		# The hammering answered Cancel at some point; ask again.
		if not await reach(action(&"deal"), "Deal"):
			return
		await pad(JOY_BUTTON_A)
	await pad(JOY_BUTTON_B)
	await frames()
	check(host.is_casino_open(), "the right button answers no without leaving the table")
	check(action(&"deal") != null and action(&"confirm_stake") == null, "and Deal is back")
	check_eq(host.sim.city.funds, 8000)
	if not await reach(action(&"deal"), "Deal"):
		return
	await pad(JOY_BUTTON_A)
	if not await reach(action(&"confirm_stake"), "Confirm bet"):
		return
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.state, CasinoGame.PLAYING, "Confirm bet, chosen with the D-pad, deals")
	check_eq(host.sim.city.funds, 0)
	overlay.perform_action(&"stand")
	overlay.perform_action(&"next")
	host.escape()
	while host.notice_dialog.is_open():
		host.notice_dialog.dismiss()


## A stick sends many motion events on its way out and back. One push is
## one step, whatever the stick reports between leaving and returning.
func test_one_push_of_the_stick_moves_one_spot() -> void:
	await seat(&"roulette")
	if not await reach(overlay.stage, "the table"):
		return
	var home := overlay.stage.selected_spot
	await pad(JOY_BUTTON_DPAD_RIGHT)
	var beside := overlay.stage.selected_spot
	check_ne(beside, home, "fixture: one D-pad press moves one spot")
	await pad(JOY_BUTTON_DPAD_LEFT)
	check_eq(overlay.stage.selected_spot, home, "fixture: and one press comes back")
	for value: float in [0.2, 0.4, 0.6, 0.8, 1.0, 1.0, 0.9, 0.7, 0.5, 0.3, 0.1, 0.0]:
		stick(value)
	check_eq(overlay.stage.selected_spot, beside, "one push of the stick moves one spot")
	check(focused() == overlay.stage, "and stays on the table")
	for value: float in [-0.3, -0.7, -1.0, -1.0, -0.6, -0.2, 0.0]:
		stick(value)
	check_eq(overlay.stage.selected_spot, home, "one push the other way comes back")
	# Resting at the threshold, a stick's reading wavers either side of it.
	for value: float in [0.48, 0.52, 0.49, 0.53, 0.47, 0.51, 0.49, 0.52, 0.5]:
		stick(value)
	check_eq(overlay.stage.selected_spot, beside, "a stick wavering at the threshold steps once")
	stick(0.0)
	stick(1.0)
	check_ne(overlay.stage.selected_spot, beside, "let go and pushed again, it steps again")
	stick(0.0)
	var before := overlay.stage.selected_spot
	for value: float in [-0.4, -0.8, -1.0, -0.5, 0.0]:
		stick(value, JOY_AXIS_LEFT_Y)
	var above := overlay.stage.selected_spot
	overlay.stage.selected_spot = before
	await pad(JOY_BUTTON_DPAD_UP)
	check(above != before and overlay.stage.selected_spot == above, "up and down count one push as one step too")
	host.force_close_casino()


## A push that carried focus onto the table is finished: the stick's later
## readings from the same push do not also move the chosen spot.
func test_a_push_that_reached_the_table_does_not_move_the_spot() -> void:
	await seat(&"roulette")
	if not await reach(overlay.bet_bar.chip_buttons[0], "the first chip"):
		return
	var chosen := overlay.stage.selected_spot
	stick(-0.6, JOY_AXIS_LEFT_Y)
	overlay.stage.grab_focus()
	for value: float in [-0.8, -1.0, -1.0, -0.9]:
		stick(value, JOY_AXIS_LEFT_Y)
	check_eq(overlay.stage.selected_spot, chosen, "the rest of the push that arrived moves nothing")
	check(focused() == overlay.stage, "and focus stays on the table")
	stick(0.0, JOY_AXIS_LEFT_Y)
	stick(-1.0, JOY_AXIS_LEFT_Y)
	check_ne(overlay.stage.selected_spot, chosen, "the next push moves the spot")
	stick(0.0, JOY_AXIS_LEFT_Y)
	host.force_close_casino()


## Holding a direction steps once, waits, then repeats at a steady rate
## until it is let go, with the D-pad and with the stick alike.
func test_a_held_direction_repeats_after_a_pause() -> void:
	await seat(&"roulette")
	if not await reach(overlay.stage, "the table"):
		return
	if not overlay.stage.has_method("advance_hold"):
		check(false, "the table repeats a held direction")
		return
	for source: String in ["D-pad", "stick"]:
		var trail: Array[StringName] = [overlay.stage.selected_spot]
		for step in 4:
			await pad(JOY_BUTTON_DPAD_RIGHT)
			trail.append(overlay.stage.selected_spot)
		check_eq(trail.size(), 5, "%s fixture: four single steps to the right" % source)
		overlay.stage.selected_spot = trail[0]
		if source == "stick":
			stick(1.0)
		else:
			dpad(JOY_BUTTON_DPAD_RIGHT, true)
		check_eq(overlay.stage.selected_spot, trail[1], "%s: the press steps once" % source)
		if source == "stick":
			for value: float in [1.0, 0.95, 1.0]:
				stick(value)
			check_eq(overlay.stage.selected_spot, trail[1], "stick: readings while it is held step no further")
		hold(0.3)
		check_eq(overlay.stage.selected_spot, trail[1], "%s: nothing more before the pause is over" % source)
		hold(0.15)
		check_eq(overlay.stage.selected_spot, trail[2], "%s: then the step repeats" % source)
		hold(0.05)
		check_eq(overlay.stage.selected_spot, trail[2], "%s: at a steady rate, not on every frame" % source)
		hold(0.1)
		check_eq(overlay.stage.selected_spot, trail[3], "%s: and again" % source)
		if source == "stick":
			stick(0.0)
		else:
			dpad(JOY_BUTTON_DPAD_RIGHT, false)
		hold(2.0)
		check_eq(overlay.stage.selected_spot, trail[3], "%s: letting go stops it" % source)
		check(focused() == overlay.stage, "%s: focus stays on the table" % source)
		overlay.stage.selected_spot = trail[0]
	# Held to the table's edge, the repeat stops there. It never leaves the
	# table, and the spot it reached stays chosen when the next push leaves.
	stick(1.0, JOY_AXIS_LEFT_Y)
	for beat in 40:
		hold(0.5)
	var edge := overlay.stage.selected_spot
	check(focused() == overlay.stage, "holding down to the edge stays on the table")
	stick(0.0, JOY_AXIS_LEFT_Y)
	await pad(JOY_BUTTON_DPAD_DOWN)
	check(focused() != overlay.stage and focused() != null, "a new press at the edge moves on to the buttons")
	check_eq(overlay.stage.selected_spot, edge, "and the spot reached by holding stays chosen")
	host.force_close_casino()


func test_one_push_of_the_stick_moves_one_poker_card() -> void:
	await seat(&"video_poker")
	overlay.press_chip(0)
	await frames()
	if not await reach(action(&"deal"), "Deal"):
		return
	await pad(JOY_BUTTON_A)
	if not await reach(overlay.stage, "the cards"):
		return
	for value: float in [0.3, 0.6, 0.9, 1.0, 0.7, 0.4, 0.0]:
		stick(value)
	await pad(JOY_BUTTON_A)
	check_eq(overlay.game.view_state()["held"], [false, true, false, false, false], "one push of the stick moves to the next card")
	host.force_close_casino()


## Every control a table shows, before and during a round, can be walked to
## from wherever focus starts: nothing needs a pointer.
func test_every_table_control_is_within_the_dpads_reach() -> void:
	var original := root.size
	for display: Array in [["desktop", Vector2i(1280, 800), false], ["tablet", Vector2i(1024, 768), true],
			["phone landscape", Vector2i(844, 390), true], ["phone portrait", Vector2i(390, 844), true]]:
		root.size = display[1]
		host.display_layout.refresh_with_metrics(display[1], 1.0, Rect2i(), 0, bool(display[2]))
		await frames(6)
		var seen: Array[StringName] = []
		for venue: StringName in ResortThemes.venues():
			for kind: StringName in ResortThemes.games(venue):
				if kind in seen:
					continue
				seen.append(kind)
				await seat(kind, 10000000, venue)
				await frames(4)
				_check_reach("%s %s before the round" % [display[0], kind])
				overlay.press_chip(0)
				overlay.perform_action(overlay.game.commit_action())
				await frames(6)
				if overlay.game.state == CasinoGame.PLAYING:
					_check_reach("%s %s during the round" % [display[0], kind])
				host.force_close_casino()
				await frames()
		check_eq(seen.size(), 15, "nine house games and six signature games")
	root.size = original
	host.display_layout.refresh_with_metrics(original, 1.0, Rect2i(), 0, false)
	await frames(6)


func _check_reach(label: String) -> void:
	check(focused() != null and overlay.is_ancestor_of(focused()), "%s: focus starts inside the table" % label)
	# The links between the controls under the table are made as a step is taken.
	if overlay.has_method("_link_focus"):
		overlay.call("_link_focus")
	var playing := overlay.game.state == CasinoGame.PLAYING
	var choosing := (not playing and overlay.stage.spot_order().size() > 1) or (playing and overlay.kind == &"video_poker")
	var stops: Array[Control] = []
	if choosing:
		check_eq(overlay.stage.focus_mode, Control.FOCUS_ALL, "%s: the table takes focus" % label)
		stops.append(overlay.stage)
	for control: Button in overlay.find_children("*", "Button", true, false):
		if control.is_visible_in_tree() and not control.disabled and control.focus_mode == Control.FOCUS_ALL:
			stops.append(control)
	for start: Control in stops:
		var reached: Array[Control] = [start]
		var index := 0
		while index < reached.size():
			var at := reached[index]
			index += 1
			for side: Side in SIDES:
				var next := at.find_valid_focus_neighbor(side)
				if next != null and next not in reached and overlay.is_ancestor_of(next):
					reached.append(next)
		for stop: Control in stops:
			check(stop in reached, "%s: the D-pad gets from %s to %s" % [label, start.name, stop.name])
