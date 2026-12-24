# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
extends "res://tests/exploration/async_test_case.gd"
## The built-in town and city list: what it finds, and how the terrain chooser
## suggests from it as the player types, with and without an online provider.
const Fake := preload("res://tests/real_world/fake_map_backend.gd")
var places: TerrainPlaceList
var dialog: RealWorldTerrainDialog
var maps: RefCounted

func before_all() -> void:
	places = TerrainPlaceList.new()
	places.load_file()

func before_each() -> void:
	if places == null: before_all()
	root.size = Vector2i(1280, 900)
	maps = Fake.new()

func after_each() -> void:
	if is_instance_valid(dialog):
		dialog.close()
		dialog.free()
	dialog = null
	await process_frame

func _open(platform: String, search: Dictionary = {}) -> void:
	dialog = RealWorldTerrainDialog.new()
	dialog.basemap.request_factory = maps.factory
	dialog.basemap.configure_disk("")
	dialog.map_config.request_factory = maps.factory
	dialog.map_config.configure_cache("")
	dialog.place_search.request_factory = maps.factory
	dialog.place_search.platform_name = platform
	root.add_child(dialog)
	var config := TerrainMapConfig.DEFAULT.duplicate(true)
	config.tiles.enabled = false
	if not search.is_empty(): config.search.merge(search, true)
	dialog.apply_map_config(config)
	dialog.open({})

func _type(text: String) -> void:
	dialog.search_field.text = text
	dialog.search_field.text_changed.emit(text)

func _shown() -> Array:
	return dialog.search_results.get_children().map(func(button: Button) -> String: return button.text)

func _searches() -> int:
	return maps.starts.filter(func(item: Dictionary) -> bool: return not item.url.ends_with(".png") and not item.url.ends_with(".json")).size()

func _first(text: String) -> String:
	var found := places.search(text)
	return "" if found.is_empty() else found[0].name

func test_the_list_loads_with_the_worlds_places() -> void:
	check(places.is_loaded())
	check(places.size() > 150000, str(places.size()))

func test_likely_queries_find_the_expected_place_first() -> void:
	var expected := {
		"las": "Las Vegas, Nevada, United States",
		"las veg": "Las Vegas, Nevada, United States",
		"  LAS   vegas ": "Las Vegas, Nevada, United States",
		"vegas": "Las Vegas, Nevada, United States",
		"reno": "Reno, Nevada, United States",
		"paris": "Paris, Île-de-France, France",
		"paris, texas": "Paris, Texas, United States",
		"springfield il": "Springfield, Illinois, United States",
		"Springfield, Illinois": "Springfield, Illinois, United States",
		"portland or": "Portland, Oregon, United States",
		"london uk": "London, England, United Kingdom",
		"new york": "New York City, New York, United States",
		"nyc": "New York City, New York, United States",
		"wien": "Vienna, Austria",
		"東京": "Tokyo, Japan",
		"Москва": "Moscow, Russia",
		"sao pau": "São Paulo, Brazil",
		"São Paulo": "São Paulo, Brazil",
		"zurich": "Zürich, Switzerland",
		"coeur d’alene": "Coeur d'Alene, Idaho, United States",
		"saint louis": "St. Louis, Missouri, United States",
		"singapore": "Singapore",
	}
	for query: String in expected: check_eq(_first(query), expected[query], query)

func test_a_region_code_picks_that_region_first() -> void:
	var expected := {
		"San Francisco, CA": "San Francisco, California, United States",
		"san francisco ca": "San Francisco, California, United States",
		"San Jose, CA": "San Jose, California, United States",
		"San Pedro, CA": "San Pedro, California, United States",
		"Santa Cruz, CA": "Santa Cruz, California, United States",
		"Richmond, CA": "Richmond, California, United States",
		"Wilmington, CA": "Wilmington, California, United States",
		"Jackson, MI": "Jackson, Michigan, United States",
		"jackson mi": "Jackson, Michigan, United States",
		"Augusta, GA": "Augusta, Georgia, United States",
		"Hastings, NE": "Hastings, Nebraska, United States",
		"Washington, D.C.": "Washington, District of Columbia, United States",
		"San Juan, PR": "San Juan, Puerto Rico",
		"Victoria, BC": "Victoria, British Columbia, Canada",
		"Perth, WA": "Perth, Western Australia, Australia",
		# A code no region has in full still narrows by the start of a word.
		"Toronto, ca": "Toronto, Ontario, Canada",
		"Paris, fr": "Paris, Île-de-France, France",
		"Santa Cruz, Bolivia": "Santa Cruz de la Sierra, Santa Cruz Department, Bolivia",
		"Las Vegas, Nevada, United States": "Las Vegas, Nevada, United States",
		"Las Vegas,": "Las Vegas, Nevada, United States",
	}
	for query: String in expected: check_eq(_first(query), expected[query], query)
	var names := places.search("San Francisco, CA").map(func(place: Dictionary) -> String: return place.name)
	check_eq(names.size(), TerrainPlaceList.LIMIT, "other readings fill the list: " + str(names))

func test_text_on_its_way_to_a_longer_name_is_not_a_region_code() -> void:
	var expected := {
		"san jo": "San Jose, California, United States",
		"port mo": "Port Moresby, National Capital, Papua New Guinea",
		"fort la": "Fort Lauderdale, Florida, United States",
		"west co": "West Covina, California, United States",
		"north la": "North Las Vegas, Nevada, United States",
		"la ca": "La Carlota, Western Visayas, Philippines",
	}
	for query: String in expected: check_eq(_first(query), expected[query], query)

func test_us_cities_typed_with_their_state_come_first() -> void:
	var missed: Array[String] = []
	var asked := 0
	for id in places.size():
		if places._populations[id] < 20000: break
		var region := places._region_lines[places._regions[id]].split("\t")
		if region[1] != "United States": continue
		var code := ""
		for word in region[2].split(" ", false):
			if word.length() == 2 and word != "us": code = word.to_upper()
		var query := places.label(id).get_slice(", ", 0) + ", " + code
		var found := places.search(query)
		asked += 1
		if found.is_empty() or absf(found[0].latitude - places._latitudes[id] / 1000.0) > 0.0001 \
				or absf(found[0].longitude - places._longitudes[id] / 1000.0) > 0.0001: missed.append(query)
	check(asked > 2500, str(asked))
	# Two pairs share a name and state, and one entry's name is damaged.
	check(missed.size() <= 3, str(missed))

func test_a_finished_word_counts_for_more_than_the_start_of_one() -> void:
	var names := places.search("san").map(func(place: Dictionary) -> String: return place.name)
	check("San Diego, California, United States" in names, str(names))
	check(_first("lake").begins_with("Lake "), "Lake Charles comes before Lakewood")

func test_results_have_positions_no_repeats_and_a_limit() -> void:
	var vegas: Dictionary = places.search("las vegas nv")[0]
	check(absf(vegas.latitude - 36.17) < 0.05 and absf(vegas.longitude + 115.14) < 0.05, str(vegas))
	for query: String in ["sa", "san pedro", "springfield", "new", "la"]:
		var names := places.search(query).map(func(place: Dictionary) -> String: return place.name)
		check_eq(names.size(), TerrainPlaceList.LIMIT, query)
		for name: String in names: check_eq(names.count(name), 1, name)
	for query: String in ["", " ", "l", "xyzzyq", "...", "paris xyzzyq", "´"]: check(places.search(query).is_empty(), query)

func test_every_sampled_name_finds_itself() -> void:
	# The game folds typed text and the build tool folded the list; a name that
	# they fold differently could never be found.
	var missed: Array[String] = []
	for id in range(0, places.size(), 41):
		var name: String = places.label(id).get_slice(", ", 0)
		var key := places.fold(name)
		if key.length() < 2 or key.length() > 60: continue
		var line := places._lower_bound(key)
		if TerrainPlaceList._line(places._keys, places._key_blocks, line) != key: missed.append(name)
	check(missed.is_empty(), str(missed.slice(0, 10)))

func test_a_lookup_is_quick_enough_for_every_key_press() -> void:
	var slowest := 0
	for query: String in ["sa", "la", "ma", "san", "saint", "new york ny", "san francisco, ca", "san jose ca"]:
		var start := Time.get_ticks_usec()
		places.search(query)
		slowest = maxi(slowest, Time.get_ticks_usec() - start)
	check(slowest < 50000, "%d µs" % slowest)

func test_a_missing_or_damaged_file_finds_nothing() -> void:
	var list := TerrainPlaceList.new()
	check(not list.load_file("res://data/none.bin") and list.search("reno").is_empty())
	var path := "user://places-damaged.bin"
	var good := FileAccess.get_file_as_bytes(TerrainPlaceList.PATH)
	for bytes: PackedByteArray in [PackedByteArray(), good.slice(0, 12), "SCDDPLC2".to_ascii_buffer() + good.slice(8)]:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_buffer(bytes)
		file.close()
		check(not list.load_file(path) and list.search("reno").is_empty())
	DirAccess.remove_absolute(path)

func test_typing_suggests_on_every_platform_without_a_request() -> void:
	for platform: String in ["iOS", "macOS", "Windows", "Linux", "Android"]:
		_open(platform)
		check(dialog.search_field.editable, platform)
		_type("H")
		check(_shown().is_empty(), "one letter is too little")
		_type("Henderson n")
		check_eq(_shown().front(), "Henderson, Nevada, United States", platform)
		check(dialog.search_status.text.contains("GeoNames (CC BY 4.0)"), "the credit shows with the suggestions")
		await create_timer(0.05).timeout
		check_eq(_searches(), 0, "typing sends nothing on " + platform)
		(dialog.search_results.get_child(0) as Button).pressed.emit()
		check(absf(dialog.extent_map.selection.latitude - 36.04) < 0.05, str(dialog.extent_map.selection))
		check(_shown().is_empty() and dialog.search_status.text.contains("Henderson"))
		await after_each()

func test_return_on_ios_uses_the_list_and_sends_nothing() -> void:
	_open("iOS")
	dialog.search_field.text = "Boulder City"
	dialog.search_field.text_submitted.emit(dialog.search_field.text)
	check_eq(_shown(), ["Boulder City, Nevada, United States"])
	check(dialog.search_status.text.begins_with("Choose a place"), dialog.search_status.text)
	dialog.search_field.text = "xyzzyq"
	dialog.search_place()
	check(_shown().is_empty() and dialog.search_status.text.contains("type coordinates"), dialog.search_status.text)
	check_eq(_searches(), 0)

func test_desktop_search_still_goes_online_and_falls_back_to_the_list() -> void:
	_open("macOS")
	var now := [100000]
	dialog.place_search.set_clock(func() -> int: return now[0])
	_type("Lake Mead")
	check(dialog.search_status.text.contains("Press Search") or not _shown().is_empty(), dialog.search_status.text)
	maps.search_json = '[{"lat":"36.2","lon":"-114.4","display_name":"Lake Mead, Nevada, United States"}]'
	dialog.search_place()
	check_eq(_searches(), 1)
	maps.serve()
	await process_frame
	check_eq(_shown(), ["Lake Mead, Nevada, United States"])
	maps.codes["nominatim"] = 503
	now[0] += 5000
	dialog.search_field.text = "Reno"
	dialog.search_place()
	maps.serve()
	await process_frame
	check_eq(_shown().front(), "Reno, Nevada, United States", "the list answers when the service cannot")
	check(dialog.search_status.text.contains("Search unavailable"), dialog.search_status.text)

func test_an_online_suggestion_provider_replaces_the_list_answer() -> void:
	_open("iOS", {"url": "https://places.example.org/v1/places?q={query}", "format": "geojson", "min_interval_ms": 0, "autocomplete": true, "debounce_ms": 200, "attribution": "Places © Example"})
	maps.search_json = '{"features":[{"geometry":{"type":"Point","coordinates":[-114.74,36.02]},"properties":{"formatted":"Hoover Dam"}}]}'
	_type("Hoover")
	var local := _shown()
	check(not local.is_empty(), "built-in suggestions are immediate")
	await create_timer(0.35).timeout
	check_eq(_shown(), local, "they stay while the provider answers")
	maps.serve()
	await process_frame
	check_eq(_shown(), ["Hoover Dam"])
	check_eq(dialog.search_status.text, "Places © Example")

func test_without_a_readable_list_ios_search_turns_off_cleanly() -> void:
	_open("iOS")
	dialog._release_place_list()
	dialog.place_list_path = "res://data/none.bin"
	_type("Reno")
	check(_shown().is_empty() and not dialog.search_field.editable)

func test_down_moves_from_the_field_to_the_first_suggestion() -> void:
	_open("macOS")
	for frame in 4: await process_frame
	dialog.search_field.grab_focus()
	_type("Reno")
	for frame in 4: await process_frame
	check(dialog.search_field.has_focus(), "typing keeps the field")
	var event := InputEventAction.new()
	event.action = "ui_down"
	event.pressed = true
	root.push_input(event)
	await process_frame
	check_eq(root.gui_get_focus_owner(), dialog.search_results.get_child(0))
