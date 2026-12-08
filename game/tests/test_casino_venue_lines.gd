# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Several resorts share a dealer's voice. Whatever a dealer says at one
## venue, the welcome included, never names another venue or its floor.
extends "res://tests/exploration/async_test_case.gd"

var layout: DisplayLayout
var overlay: CasinoTableOverlay


func before_each() -> void:
	CasinoTableOverlay.animation_scale = 0.0
	layout = DisplayLayout.new()
	root.add_child(layout)
	layout.bind(root)
	overlay = CasinoTableOverlay.new()
	root.add_child(overlay)
	overlay.bind_layout(layout)


func after_each() -> void:
	overlay.free()
	layout.free()
	CasinoTableOverlay.animation_scale = 1.0
	await process_frame


## The words that name a venue: its name, its floor, and each capitalized
## word of its name of five letters or more (the Comstock, the Junction).
func _marks(venue: StringName) -> Array[String]:
	var out: Array[String] = []
	var title := ResortThemes.resort_name(venue).trim_prefix("The ")
	out.append(title)
	out.append(ResortThemes.floor_name(venue).trim_prefix("The "))
	for word: String in title.split(" "):
		if word.length() >= 5 and word != title:
			out.append(word)
	return out


## The other venue `text` names, or "" when it names none. Names and floors
## match in any case. A single word matches as written and only inside a
## sentence, where its capital marks a name: "silver" the metal is not
## Silver Junction, and "Orbit decayed" opens a sentence about an orbit.
func _names_another(text: String, venue: StringName) -> String:
	var own := _marks(venue)
	for other: StringName in ResortThemes.venues():
		if other == venue:
			continue
		var marks := _marks(other)
		for index in marks.size():
			var mark := marks[index]
			if mark in own:
				continue
			var found := text.containsn(mark) if index < 2 else _has_word(text, mark)
			if found:
				return "%s (%s)" % [ResortThemes.resort_name(other), mark]
	return ""


func _has_word(text: String, word: String) -> bool:
	var pattern := RegEx.new()
	pattern.compile("[a-z,;:] " + word + "\\b")
	return pattern.search(text) != null


func test_no_line_at_any_venue_names_another_venue() -> void:
	var venues := ResortThemes.venues()
	check_eq(venues.size(), 15, "fourteen resorts and the corner store")
	for venue: StringName in venues:
		var voice := ResortThemes.voice(venue)
		check(voice != &"", "%s has a dealer" % venue)
		for event: StringName in CasinoLines.EVENTS:
			for text: String in CasinoLines.lines(voice, event):
				var named := _names_another(text, venue)
				check(named.is_empty(), "at %s the %s says \"%s\", naming %s" % [ResortThemes.resort_name(venue), voice, text, named])


## The first round a mayor ever plays is welcomed by name, at every venue:
## the dealer names the house the mayor is standing in and no other.
func test_the_welcome_names_the_venue_the_mayor_is_in() -> void:
	for venue: StringName in ResortThemes.venues():
		var sim := make_simulation(flat_city(10000000), 7)
		sim.set_speed(GameClock.Speed.PAUSED)
		check(not sim.casino().has_debuted(), "fixture: a mayor new to the tables")
		overlay.open(sim, venue, &"slots", CasinoRng.new(3))
		overlay.press_chip(0)
		overlay.perform_action(overlay.game.commit_action())
		for frame in 4:
			await process_frame
		check_eq(overlay.game.state, CasinoGame.SETTLED, "fixture: one spin at %s" % venue)
		var said := overlay.patter_label.text
		var title := ResortThemes.resort_name(venue)
		var named := _names_another(said, venue)
		check(named.is_empty(), "at %s the welcome is \"%s\", naming %s" % [title, said, named])
		var own := false
		for mark: String in _marks(venue).slice(0, 2):
			own = own or said.containsn(mark)
		check(own, "at %s the welcome names the house or its floor: \"%s\"" % [title, said])
		overlay.perform_action(&"next")
		overlay.force_close()
		sim.free()
		await process_frame
