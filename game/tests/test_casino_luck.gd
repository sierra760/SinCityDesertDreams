# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Casino luck belongs to the city and is saved with it: loading a save and
## placing the same bets plays out the same way at every table.
extends "res://tests/exploration/async_test_case.gd"

const RESORT := &"arcology_comstock"
const FUNDS := 5000000
const ROUNDS := 3

var _sims: Array[Simulation] = []
var _layout: DisplayLayout
var _original_size: Vector2i


func before_all() -> void:
	_original_size = root.size
	CasinoTableOverlay.animation_scale = 0.0
	_layout = DisplayLayout.new()
	root.add_child(_layout)
	_layout.bind(root)
	root.size = Vector2i(1280, 800)
	_layout.refresh_with_metrics(Vector2i(1280, 800), 1.0, Rect2i(), 0, false)


func after_all() -> void:
	CasinoTableOverlay.animation_scale = 1.0
	_layout.free()
	root.size = _original_size


func after_each() -> void:
	for sim: Simulation in _sims:
		sim.free()
	_sims.clear()
	await process_frame


func _kinds() -> Array[StringName]:
	return [&"blackjack", &"roulette", &"slots", &"video_poker", ResortThemes.signature(RESORT)]


func _saved_city(seed_value: int) -> PackedByteArray:
	var sim := make_simulation(flat_city(FUNDS), seed_value)
	var bytes := SaveFormat.to_bytes(sim.city, sim.snapshot())
	sim.free()
	return bytes


func _load(bytes: PackedByteArray) -> Simulation:
	var loaded: Dictionary = SaveFormat.load_bytes(bytes)
	var sim := Simulation.new()
	root.add_child(sim)
	var snapshot: Dictionary = loaded["snapshot"]
	sim.setup(loaded["city"], 1, null, snapshot)
	check_eq(sim.restore(snapshot), OK, "the save loads")
	sim.set_speed(GameClock.Speed.PAUSED)
	_sims.append(sim)
	return sim


## The source a table plays from when the host passes none.
func _luck(sim: Simulation) -> CasinoRng:
	var casino := sim.casino()
	check(casino.has_method("luck"), "the city keeps its casino luck")
	return casino.call("luck") if casino.has_method("luck") else CasinoRng.new()


## Sit down, put `chips` table minimums on a spot, and play the round out
## with the first choice offered at every step (drawing at once in video
## poker). Returns what the table showed.
func _round(sim: Simulation, kind: StringName, chips: int = 1, spot_index: int = 0) -> Dictionary:
	var game := ResortThemes.make_game(kind)
	game.begin(_luck(sim), sim.casino().limits(RESORT, sim.city.funds))
	var spots := game.spots()
	var spot: StringName = spots[spot_index % spots.size()]["id"]
	var placed := game.place_bet(spot, int(game.limits["minimum"]) * chips)
	check(bool(placed["ok"]), "%s takes the bet (%s)" % [kind, placed["reason"]])
	game.act(game.commit_action())
	var guard := 0
	while game.state != CasinoGame.SETTLED and guard < 60:
		guard += 1
		var choice: StringName = &""
		for action: Dictionary in game.actions():
			if not bool(action["enabled"]):
				continue
			# Holding a card only marks it; drawing is what moves the hand on.
			if choice == &"" or action["id"] == &"draw":
				choice = action["id"]
		if choice == &"":
			break
		game.act(choice)
	check_eq(game.state, CasinoGame.SETTLED, "%s plays out" % kind)
	return {"kind": kind, "outcome": game.outcome(), "view": game.view_state()}


func _evening(sim: Simulation) -> Array:
	var seen: Array = []
	for kind: StringName in _kinds():
		for i in ROUNDS:
			seen.append(_round(sim, kind, 1 + i))
	return seen


func test_reloading_and_repeating_the_same_bets_gives_the_same_results() -> void:
	var bytes := _saved_city(21)
	var first := _evening(_load(bytes))
	var again := _evening(_load(bytes))
	check_eq(first.size(), _kinds().size() * ROUNDS)
	for i in first.size():
		check_eq(again[i], first[i], "%s round %d repeats after a reload" % [first[i]["kind"], i % ROUNDS + 1])
	var varied := {}
	for round: Dictionary in first:
		varied[str(round["view"])] = true
	check_gt(varied.size(), first.size() / 2, "the rounds themselves differ from one another")


func test_every_save_writes_the_luck_and_play_continues_from_it() -> void:
	var sim := _load(_saved_city(22))
	_round(sim, &"roulette")
	_round(sim, &"blackjack")
	var snapshot := sim.snapshot()
	var saved: Dictionary = snapshot["systems"]["casino"]
	check(saved.has("luck") and saved["luck"] is String, "the casino's saved state carries the luck")
	var bytes := SaveFormat.to_bytes(sim.city, snapshot)
	var next := [_round(sim, &"roulette"), _round(sim, &"slots"), _round(sim, &"video_poker")]
	var reloaded := _load(bytes)
	check_eq([_round(reloaded, &"roulette"), _round(reloaded, &"slots"), _round(reloaded, &"video_poker")], next,
		"a reload carries on where the saved luck stood")
	check_eq(str(reloaded.snapshot()["systems"]["casino"].get("luck", "")), str(sim.snapshot()["systems"]["casino"].get("luck", "")),
		"and stands in the same place afterwards")


func test_two_cities_do_not_share_their_luck() -> void:
	var here := _load(_saved_city(31))
	var there := _load(_saved_city(32))
	var a: Array = []
	var b: Array = []
	for _i in 12:
		a.append(_round(here, &"roulette")["view"])
		b.append(_round(there, &"roulette")["view"])
	check_ne(a, b, "another city spins differently")


func test_a_city_saved_without_luck_plays_the_same_on_every_load() -> void:
	var loaded: Dictionary = SaveFormat.load_bytes(_saved_city(41))
	var snapshot: Dictionary = loaded["snapshot"]
	check(not (snapshot["systems"]["casino"] as Dictionary).has("luck"), "a city that has not played has no luck to save yet")
	var bytes := _saved_city(41)
	var first := _load(bytes)
	var second := _load(bytes)
	var a := [_round(first, &"roulette"), _round(first, &"slots")]
	var b := [_round(second, &"roulette"), _round(second, &"slots")]
	check_eq(a, b, "its first luck is the same on every load")
	check((first.snapshot()["systems"]["casino"] as Dictionary).has("luck"), "and is saved from then on")


func test_play_leaves_the_citys_own_random_stream_alone() -> void:
	var sim := _load(_saved_city(51))
	var before := sim.rng.state()
	_evening(sim)
	check_eq(sim.rng.state(), before, "what the city does next does not depend on the tables")


func test_a_different_bet_is_a_different_round() -> void:
	# Playing a round to see where the ball lands, then reloading to bet on
	# that number, must not work: the bets are part of the draw.
	var bytes := _saved_city(61)
	var scout := _load(bytes)
	var bettor := _load(bytes)
	var seen: Array = []
	var played: Array = []
	for _i in 12:
		seen.append(_round(scout, &"roulette", 1, 0)["view"].get("pocket", -1))
		played.append(_round(bettor, &"roulette", 3, 5)["view"].get("pocket", -1))
	check_ne(seen, played, "the wheel does not land the same way for a different bet")


## Sit down once and play `rounds` rounds with `chips` table minimums on one
## spot, standing or drawing at once. Returns the cards each round showed.
func _sitting(sim: Simulation, kind: StringName, chips: int, spot_index: int, rounds: int) -> Array:
	var game := ResortThemes.make_game(kind)
	game.begin(_luck(sim), sim.casino().limits(RESORT, sim.city.funds))
	var shown: Array = []
	for _i in rounds:
		if game.state == CasinoGame.SETTLED:
			game.next_round()
		var spots := game.spots()
		var spot: StringName = spots[spot_index % spots.size()]["id"]
		check(bool(game.place_bet(spot, int(game.limits["minimum"]) * chips)["ok"]), "%s takes the bet" % kind)
		game.act(game.commit_action())
		if game.state == CasinoGame.PLAYING:
			game.act(&"stand")
		check_eq(game.state, CasinoGame.SETTLED, "%s plays out" % kind)
		shown.append(_cards(kind, game.view_state()))
	return shown


## The cards a settled card table shows, without the bets or the result.
func _cards(kind: StringName, view: Dictionary) -> Array:
	match kind:
		&"blackjack":
			var hands: Array = []
			for hand: Dictionary in view["hands"]:
				hands.append(hand["cards"])
			return [hands, view["dealer"]["cards"]]
		&"baccarat":
			return [view["player"]["cards"], view["banker"]["cards"]]
		&"faro":
			return [view["banker"], view["player"]]
	return []


func test_a_different_bet_deals_different_cards() -> void:
	# The reload trick at a card table: play a few hands at the minimum from
	# one seat, note the cards, reload and bet big on what is coming.
	for kind: StringName in [&"blackjack", &"baccarat", &"faro"]:
		var bytes := _saved_city(62)
		var scouted := _sitting(_load(bytes), kind, 1, 0, 8)
		var repeated := _sitting(_load(bytes), kind, 1, 0, 8)
		check_eq(repeated, scouted, "%s deals the same cards again for the same bets" % kind)
		var raised := _sitting(_load(bytes), kind, 3, 0, 8)
		check_ne(raised[0], scouted[0], "%s deals other cards from the first hand when the bet is bigger" % kind)
		var same := 0
		for i in scouted.size():
			if raised[i] == scouted[i]:
				same += 1
		check_eq(same, 0, "no %s hand of the sitting repeats for a different bet" % kind)
		if kind != &"blackjack":
			var moved := _sitting(_load(bytes), kind, 1, 1, 8)
			check_ne(moved[0], scouted[0], "%s deals other cards when the chip sits on another spot" % kind)


func test_a_seeded_source_repeats_by_seed_whatever_the_bets() -> void:
	var a := ResortThemes.make_game(&"roulette")
	var b := ResortThemes.make_game(&"roulette")
	a.begin(CasinoRng.new(42), {"minimum": 100, "maximum": 100000})
	b.begin(CasinoRng.new(42), {"minimum": 100, "maximum": 100000})
	a.place_bet(a.spots()[0]["id"], 100)
	b.place_bet(b.spots()[7]["id"], 900)
	a.act(a.commit_action())
	b.act(b.commit_action())
	a.take_events()
	b.take_events()
	check_between(int(a.view_state().get("pocket", -1)), 0, CasinoParams.ROULETTE_POCKETS - 1)
	check_eq(a.view_state().get("pocket"), b.view_state().get("pocket"), "a test's seed alone decides the spin")


func _table(sim: Simulation, kind: StringName) -> CasinoTableOverlay:
	var overlay := CasinoTableOverlay.new()
	root.add_child(overlay)
	overlay.bind_layout(_layout)
	overlay.open(sim, RESORT, kind)
	return overlay


## One roulette spin through the table the player sits at.
func _spin(sim: Simulation) -> Dictionary:
	var overlay := _table(sim, &"roulette")
	await process_frame
	var spot: StringName = overlay.game.spots()[0]["id"]
	check(bool(overlay.game.place_bet(spot, int(overlay.game.limits["minimum"]))["ok"]), "the table takes a chip")
	var result := overlay.perform_action(overlay.game.commit_action())
	check(bool(result["ok"]), "the wheel spins")
	var guard := 0
	while overlay.game.state != CasinoGame.SETTLED and guard < 20:
		guard += 1
		overlay.perform_action(&"advance")
		await process_frame
	var seen := {"outcome": overlay.game.outcome(), "view": overlay.game.view_state(), "funds": sim.city.funds}
	overlay.free()
	return seen


func test_the_table_the_player_sits_at_plays_from_the_citys_luck() -> void:
	var bytes := _saved_city(71)
	var first := _load(bytes)
	var again := _load(bytes)
	var a := [await _spin(first), await _spin(first)]
	var b := [await _spin(again), await _spin(again)]
	check_eq(b, a, "sitting down again after a reload spins the same numbers")
	check_between(int(a[0]["view"].get("pocket", -1)), 0, CasinoParams.ROULETTE_POCKETS - 1, "a number was drawn")


func test_sitting_down_and_table_talk_do_not_use_up_luck() -> void:
	var sim := _load(_saved_city(81))
	var before := _luck(sim).state()
	var overlay := _table(sim, &"roulette")
	await process_frame
	await process_frame
	check_eq(_luck(sim).state(), before, "a welcome from the croupier draws nothing from the city's luck")
	overlay.free()


func test_sitting_down_at_any_table_uses_no_luck() -> void:
	var sim := _load(_saved_city(82))
	var before := _luck(sim).state()
	for kind: StringName in ResortThemes.KINDS:
		var game := ResortThemes.make_game(kind)
		game.begin(_luck(sim), sim.casino().limits(RESORT, sim.city.funds))
		game.view_state()
		game.actions()
		check_eq(_luck(sim).state(), before, "taking a seat at %s draws nothing" % kind)
		# Chips on the felt are not a round yet either.
		var spot: StringName = game.spots()[0]["id"]
		game.place_bet(spot, int(game.limits["minimum"]))
		game.clear_bets()
		check_eq(_luck(sim).state(), before, "putting chips down and taking them back at %s draws nothing" % kind)
	# The same through the table the player sits at, in a house that has it.
	for kind: StringName in ResortThemes.KINDS:
		var house: StringName = &""
		for venue: StringName in ResortThemes.venues():
			if ResortThemes.offers(venue, kind):
				house = venue
				break
		check(house != &"", "some house offers %s" % kind)
		if house == &"":
			continue
		var overlay := CasinoTableOverlay.new()
		root.add_child(overlay)
		overlay.bind_layout(_layout)
		overlay.open(sim, house, kind)
		await process_frame
		check_eq(_luck(sim).state(), before, "sitting down at the %s table draws nothing" % kind)
		overlay.free()
	var spun := _round(sim, &"roulette")
	var fresh := _load(_saved_city(82))
	check_eq(spun, _round(fresh, &"roulette"), "the wheel spins as if no one had sat anywhere first")


# ── Choices inside a round ───────────────────────────────────────────────

## A table with one table minimum (times `chips`) staked and the round begun.
func _begun(sim: Simulation, kind: StringName, chips: int = 1, payload: Dictionary = {}) -> CasinoGame:
	var game := ResortThemes.make_game(kind)
	game.begin(_luck(sim), sim.casino().limits(RESORT, sim.city.funds))
	var spot: StringName = game.spots()[0]["id"]
	check(bool(game.place_bet(spot, int(game.limits["minimum"]) * chips)["ok"]), "%s takes the bet" % kind)
	check(bool(game.act(game.commit_action(), payload)["ok"]), "%s begins" % kind)
	return game


func test_a_cashed_out_launch_does_not_show_where_to_cash_out_next_time() -> void:
	# Cash out at once, read the burn-out the table shows, reload, stake the
	# same and ride to just under it.
	var sim := _load(_saved_city(91))
	var luck := _luck(sim)
	for automatic: bool in [false, true]:
		var tries := 0
		var wins := 0
		for _i in 60:
			var mark := luck.state()
			var scout := _begun(sim, &"trajectory", 1, {"auto": 1.01} if automatic else {})
			if scout.state == CasinoGame.PLAYING:
				scout.act(&"cash_out", {"multiplier": 1.01})
			if String(scout.outcome().get("reaction", "")) == "crash":
				continue
			var history: Array = scout.view_state()["history"]
			var told := float(history[0])
			if told < 1.03:
				continue
			# The reload: the luck stands where it stood before the scouting.
			luck.set_state(mark)
			var target := TrajectoryGame.hundredths(told - 0.01)
			var rider := _begun(sim, &"trajectory", 1, {"auto": target} if automatic else {})
			if rider.state == CasinoGame.PLAYING:
				rider.act(&"cash_out", {"multiplier": target})
			tries += 1
			if int(rider.outcome().get("net", 0)) > 0:
				wins += 1
		var way := "an automatic" if automatic else "a hand"
		check_gt(tries, 20, "enough launches were scouted with %s cash-out" % way)
		check(wins * 4 <= tries * 3, "riding to just under a scouted burn-out is no sure thing with %s cash-out (%d of %d won)" % [way, wins, tries])


func test_the_cards_held_change_the_cards_drawn() -> void:
	var sim := _load(_saved_city(92))
	var luck := _luck(sim)
	var mark := luck.state()
	var dealt: Array = []
	var piles: Array = []
	for held: Array in [[false, false, false, false, false], [true, true, false, false, false], [false, false, false, true, true]]:
		luck.set_state(mark)
		var game := _begun(sim, &"video_poker")
		dealt.append(game.view_state()["cards"])
		game.take_events()
		# Holds go in the way the player presses them, one card at a time.
		for i in 5:
			if held[i]:
				check(bool(game.act(&"hold", {"index": i})["ok"]), "a card is held")
		check(bool(game.act(&"draw")["ok"]), "the hand draws")
		var pile: Array = []
		for event: Dictionary in game.take_events():
			if String(event.get("kind", "")) == "card" and bool(event.get("replace", false)):
				pile.append(event["card"])
		piles.append(pile)
	check_eq(dealt[1], dealt[0], "the same stake deals the same five cards after a reload")
	check_eq(dealt[2], dealt[0])
	check_eq((piles[0] as Array).size(), 5)
	check_eq((piles[1] as Array).size(), 3)
	check_ne(piles[1], (piles[0] as Array).slice(0, 3), "holding two cards does not draw the pile seen when holding none")
	check_ne(piles[2], (piles[0] as Array).slice(0, 3), "nor does holding two others")
	check_ne(piles[2], piles[1], "and different holds draw different cards")
	# Pressing the same holds in another order is the same choice.
	luck.set_state(mark)
	var again := _begun(sim, &"video_poker")
	again.take_events()
	again.act(&"hold", {"index": 1})
	again.act(&"hold", {"index": 3})
	again.act(&"hold", {"index": 3})
	again.act(&"hold", {"index": 0})
	again.act(&"draw")
	var repeat: Array = []
	for event: Dictionary in again.take_events():
		if String(event.get("kind", "")) == "card" and bool(event.get("replace", false)):
			repeat.append(event["card"])
	check_eq(repeat, piles[1], "the cards held decide the draw, not the order they were pressed in")


## Whether the first lock of a Vault Circuit round opens when tried `method`.
func _first_lock(sim: Simulation, method: StringName) -> bool:
	var game := _begun(sim, &"vault_circuit")
	game.take_events()
	game.act(method)
	for event: Dictionary in game.take_events():
		if String(event.get("kind", "")) == "lock":
			return bool(event["success"])
	check(false, "the lock was tried")
	return false


func test_a_lock_tried_one_way_says_nothing_about_the_other_way() -> void:
	# One hidden draw behind both methods would mean a lock that Force opens
	# always opens Quietly too (Quiet opens more often).
	var sim := _load(_saved_city(93))
	var luck := _luck(sim)
	var apart := 0
	var quiet_wins := 0
	var force_wins := 0
	const TRIES := 120
	for _i in TRIES:
		var mark := luck.state()
		var quiet := _first_lock(sim, &"quiet")
		luck.set_state(mark)
		check_eq(_first_lock(sim, &"quiet"), quiet, "the same method repeats after a reload")
		luck.set_state(mark)
		var force := _first_lock(sim, &"force")
		quiet_wins += 1 if quiet else 0
		force_wins += 1 if force else 0
		if force and not quiet:
			apart += 1
	check_gt(apart, 0, "Force sometimes opens a lock that Quiet would have tripped")
	check_between(quiet_wins, TRIES * 65 / 100, TRIES * 93 / 100, "Quiet still opens about four locks in five")
	check_between(force_wins, TRIES * 40 / 100, TRIES * 70 / 100, "Force still opens about eleven in twenty")


func test_hitting_does_not_show_what_standing_would_bring() -> void:
	var sim := _load(_saved_city(94))
	var luck := _luck(sim)
	var drew := 0
	var same_draw := 0
	var holes := 0
	var same_hole := 0
	for _i in 80:
		var mark := luck.state()
		var hitter := _begun(sim, &"blackjack")
		if hitter.state != CasinoGame.PLAYING:
			continue
		var opening: Variant = hitter.view_state()["hands"][0]["cards"]
		hitter.act(&"hit")
		var hit_card: Variant = hitter.view_state()["hands"][0]["cards"][2]
		if hitter.state == CasinoGame.PLAYING:
			hitter.act(&"stand")
		var hit_hole: Variant = hitter.view_state()["dealer"]["cards"][1]
		# The reload, then the other choice with the same stake.
		luck.set_state(mark)
		var stander := _begun(sim, &"blackjack")
		check_eq(stander.view_state()["hands"][0]["cards"], opening, "the same stake deals the same hand after a reload")
		stander.act(&"stand")
		var dealer: Array = stander.view_state()["dealer"]["cards"]
		holes += 1
		if dealer[1] == hit_hole:
			same_hole += 1
		if dealer.size() > 2:
			drew += 1
			if dealer[2] == hit_card:
				same_draw += 1
	check_gt(drew, 15, "the dealer drew in enough hands")
	check(same_draw * 2 < drew, "the card a hit brings is not the card the dealer draws after a stand (%d of %d the same)" % [same_draw, drew])
	check_gt(holes, 40)
	check(same_hole * 2 < holes, "the dealer's hole card is not known from playing the hand another way (%d of %d the same)" % [same_hole, holes])


func test_cities_founded_alike_under_other_names_do_not_share_luck() -> void:
	var here := make_simulation(flat_city(FUNDS), 33)
	var there := make_simulation(flat_city(FUNDS), 33)
	_sims.append(here)
	_sims.append(there)
	here.city.name = "Tumbleweed"
	there.city.name = "Sagebrush"
	check_ne(_luck(here).state(), _luck(there).state(), "the same founding seed under another name starts with other luck")
	var twin := make_simulation(flat_city(FUNDS), 33)
	_sims.append(twin)
	twin.city.name = "Tumbleweed"
	check_eq(_luck(twin).state(), _luck(here).state(), "the first luck follows from the seed and the name alone")


# ── The same odds either way ─────────────────────────────────────────────

func _stirring(seed_value: int) -> CasinoRng:
	var rng := CasinoRng.new(seed_value)
	rng.stirs = true
	return rng


func test_a_shoe_on_the_citys_luck_holds_every_card_once_and_draws_nothing_until_dealt() -> void:
	var rng := _stirring(5)
	var before := rng.state()
	var shoe := CasinoDeck.new(2, rng)
	check_eq(rng.state(), before, "filling the shoe draws nothing")
	check_eq(shoe.remaining(), 104)
	var seen := {}
	var order: Array = []
	for _i in 104:
		var c := shoe.draw()
		var name := "%d/%d" % [c["rank"], c["suit"]]
		seen[name] = int(seen.get(name, 0)) + 1
		order.append(name)
	check_eq(shoe.remaining(), 0, "the shoe runs down as it is dealt")
	check_eq(seen.size(), 52, "every card is in it")
	for name: String in seen:
		check_eq(int(seen[name]), 2, "%s is dealt once per deck" % name)
	var sorted := order.duplicate()
	sorted.sort()
	check_ne(order, sorted, "and not in the order the shoe was filled")
	# A card taken back and exchanged leaves the shoe whole.
	var deck := CasinoDeck.new(1, _stirring(6))
	var first := deck.draw()
	var hidden := deck.draw()
	var swapped := deck.exchange(hidden, func(c: Dictionary) -> bool: return int(c["rank"]) != 1)
	check_ne(int(swapped["rank"]), 1, "the exchange keeps to the cards allowed")
	var rest := {"%d/%d" % [first["rank"], first["suit"]]: 1, "%d/%d" % [swapped["rank"], swapped["suit"]]: 1}
	while deck.remaining() > 0:
		var c := deck.draw()
		rest["%d/%d" % [c["rank"], c["suit"]]] = 1
	check_eq(rest.size(), 52, "every card is still dealt exactly once after an exchange")
	# A seeded shoe is shuffled ahead and has nothing to exchange.
	var seeded := CasinoDeck.new(1, CasinoRng.new(7))
	var top := seeded.draw()
	check_eq(seeded.exchange(top, func(_c: Dictionary) -> bool: return true), top, "a seeded shoe hands the card straight back")


func test_a_climb_on_the_citys_luck_burns_out_as_often_as_the_rules_say() -> void:
	const LAUNCHES := 6000
	var by_rule := CasinoParams.TRAJECTORY_EDGE * (1.0 - 1.0 / CasinoParams.TRAJECTORY_FAIL_ONE_IN) / 2.01
	for step: float in [0.0, 0.01, 0.13]:
		var game := ResortThemes.make_game(&"trajectory")
		game.begin(_stirring(8), {"minimum": 100, "maximum": 100000})
		var cashed := 0
		for _i in LAUNCHES:
			if game.state == CasinoGame.SETTLED:
				game.next_round()
			game.place_bet(&"stake", 100)
			if step <= 0.0:
				game.act(&"launch", {"auto": 2.0})
			else:
				game.act(&"launch")
				var m := 1.0
				while game.state == CasinoGame.PLAYING:
					m = minf(m + step, 2.0)
					game.act(&"cash_out" if m >= 2.0 else &"advance", {"multiplier": m})
			var outcome := game.outcome()
			if int(outcome["returned"]) > 0:
				cashed += 1
				check_eq(int(outcome["returned"]), 200, "a cash-out at 2.00x doubles the stake")
			check(float(game.view_state()["burn_out"]) >= 1.0, "the board shows a burn-out after every launch")
			game.take_events()
		var share := float(cashed) / LAUNCHES
		var way := "an automatic cash-out" if step <= 0.0 else "reports %.2f apart" % step
		check_between(share, by_rule - 0.025, by_rule + 0.025,
			"with %s a launch reaches 2.00x about %.3f of the time (%.3f)" % [way, by_rule, share])


func test_a_climb_at_the_table_pays_what_it_shows_and_repeats_after_a_reload() -> void:
	const ORBIT := &"arcology_orbit"
	var bytes := _saved_city(95)
	var runs: Array = []
	for _run in 2:
		var sim := _load(bytes)
		var overlay := CasinoTableOverlay.new()
		root.add_child(overlay)
		overlay.bind_layout(_layout)
		overlay.open(sim, ORBIT, &"trajectory")
		await process_frame
		var seen: Array = []
		for _i in 24:
			if overlay.game.state == CasinoGame.SETTLED:
				overlay.perform_action(&"next")
			overlay.set_auto_target(0.0)
			overlay.press_chip(0)
			var before := sim.city.funds
			check(bool(overlay.perform_action(&"launch")["ok"]), "the launch goes")
			var m := 1.0
			while overlay.game.state == CasinoGame.PLAYING and m < 1.495:
				m += 0.01
				overlay.perform_action(&"advance", {"multiplier": m})
			if overlay.game.state == CasinoGame.PLAYING:
				overlay.perform_action(&"cash_out", {"multiplier": 1.5})
			check_eq(overlay.game.state, CasinoGame.SETTLED, "the launch ends")
			var outcome := overlay.game.outcome()
			check_eq(sim.city.funds, before - int(outcome["staked"]) + int(outcome["returned"]), "the treasury moves by what the table shows")
			var burn := float(overlay.game.view_state()["burn_out"])
			if String(outcome["reaction"]) == "crash":
				check_eq(int(outcome["returned"]), 0)
				check_between(burn, 1.0, 1.5, "a burn-out on the way up is at or below the multiplier reported")
			else:
				check_eq(int(outcome["returned"]), int(outcome["staked"]) * 3 / 2, "a cash-out at 1.50x pays half again")
				check(burn > 1.5, "the board shows a burn-out past the cash-out")
			seen.append([outcome["reaction"], outcome["returned"], burn])
		runs.append(seen)
		overlay.free()
		await process_frame
	check_eq(runs[1], runs[0], "the same climbs repeat after a reload")
	var endings := {}
	for round: Array in runs[0]:
		endings[round[0]] = true
	check(endings.has("crash") and endings.size() >= 2, "some launches burn out and some are cashed out")
