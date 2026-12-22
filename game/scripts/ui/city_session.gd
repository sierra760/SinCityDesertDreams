# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Getting a city onto the screen: generating, founding, regenerating,
## loading and importing, and binding the city to the simulation, the views
## and the shell.
##
## A new map first enters the editing stage: the land is shown with only the
## terrain tools, all free, and nothing runs until the player founds the city.
## The simulation is bound to the map during that stage (so the shell, the
## renderer and saving see one city) but held: its speed is pinned to Paused,
## the host refuses to start the clock, and founding sets it up again on the
## finished land with fresh stats, the starting funds and day zero.
class_name CitySession
extends RefCounted

const LoadBudget := preload("res://scripts/view/loading_frame_budget.gd")

enum LoadSource { PERSONAL, BROWSED, INCLUDED }

## Imported and included cities open paused; use the player's real controls.
func paused_hint() -> String:
	var route := "Menu → Speed" if DisplayLayout.is_phone(_host.display_layout.metrics) else "Speed menu"
	# A key is named only where there is a keyboard to press it on.
	if route == "Speed menu" and _host.key_hints_shown(): route += " or " + _host.controls.caption(&"pause")
	return "Paused — choose a speed (%s) to start." % route


## The status line during the editing stage, before the city is founded.
static func editing_message(city_name: String) -> String:
	return "Shape the land, then found %s." % (city_name if not city_name.is_empty() else "the city")

const DAMAGED_CITY_TEXT := "This city file is damaged and couldn't be opened."

var _host: GameHost
var _has_bound_camera := false
## The speed the last loaded save was running at (Paused for an unfounded map).
var loaded_speed: int = GameClock.Speed.PAUSED


func _init(host: GameHost) -> void:
	_host = host


## The same name is used by reports, sharing and future saves. Keep the
## current file and cloud slot: renaming the city does not create a new city.
func prompt_rename() -> void:
	if _host.is_input_blocked() or _host.sim.city == null: return
	var city := _host.sim.city
	var previous_limit := _host.notice_dialog.line_edit.max_length
	# Creation limits new names to 24 characters. Imported/older names can be
	# longer: showing and accepting one must preserve it in full.
	_host.notice_dialog.line_edit.max_length = maxi(24,city.name.length())
	_host.notices.queue("Rename City", "Enter a name for your city:",
		[["Rename", &"submit"], ["Cancel", &"cancel"]],
		_finish_rename.bind(city,previous_limit), true, city.name)
	_host.notice_dialog.line_edit.select_all()


func _finish_rename(choice: StringName, city: City, previous_limit: int) -> void:
	var new_name := _host.notice_dialog.prompt_text()
	_host.notice_dialog.line_edit.max_length = previous_limit
	if choice != &"submit" or _host.sim.city != city: return
	if new_name.is_empty():
		_host.show_message("Enter a city name to rename the city.")
		return
	if new_name != city.name: _host.recall_flow.remember_previous_name(city.name)
	city.name = new_name
	if _host.stage == GameHost.Stage.EDITING:
		_host.editing_params["name"] = new_name
		_host.status_bar.show_editing(new_name)
		_host.status_bar.set_message(editing_message(new_name))
	_host.shell.refresh_city_name()
	_host.window_manager.refresh_open()


## Generate a city from `params` (see `TerrainGenerator`) and show it in
## the editing stage. A pre-generated `prebuilt` city (from the dialog's
## preview) is used as is. Play starts with `found_city`.
func start_new_city(params: Dictionary, prebuilt: City = null) -> City:
	if params.get("source") == "real_world":
		if prebuilt == null:
			return null
		var imported := restore_imported_terrain(params, prebuilt)
		if not imported.ok:
			return null
		prebuilt.mayor = _mayor_credit()
		var imported_settings := params.duplicate(true)
		imported_settings["seed"] = imported.tree_seed
		imported_settings["name"] = prebuilt.name
		if not begin_editing(prebuilt, imported_settings): return null
		_host.save_path = ""
		_host.files.mark_generated()
		if _host.cloud_saves != null: _host.cloud_saves.begin_session()
		return prebuilt
	var seed_value: int = int(params.get("seed", randi()))
	var city := prebuilt
	if city == null:
		city = TerrainGenerator.new().generate(params, SimRng.from_saved_seed(seed_value))
	city.mayor = _mayor_credit()
	var settings := params.duplicate()
	settings["seed"] = seed_value
	settings["name"] = city.name
	if not begin_editing(city, settings): return null
	_host.save_path = ""
	_host.files.mark_generated()
	if _host.cloud_saves != null: _host.cloud_saves.begin_session()
	return city


## Show a map in the editing stage: terrain tools only, free, clock stopped.
func begin_editing(city: City, settings: Dictionary) -> bool:
	if settings.get("source") == "real_world":
		settings = settings.duplicate(true)
		var imported := restore_imported_terrain(settings, city)
		if imported.ok:
			settings["seed"] = imported.tree_seed
		# Optional origin failure cannot damage the loaded terrain or baseline.
		city.terrain_origin = RealWorldManifest.sanitize_origin(settings.get("terrain_origin"))
		settings["terrain_origin"] = city.terrain_origin.duplicate(true)
	var had_surface := city.terrain_surface != null
	var stats := CityStats.new()
	for key in ["disasters_enabled", "auto_budget"]:
		if settings.get(key) is bool: stats.set(key, settings[key])
	if not begin_city(city, {}, _simulation_seed(settings), stats): return false
	var host := _host
	host.stage = GameHost.Stage.EDITING
	host.refresh_street_menus()
	host.editing_params = settings
	host.terrain_editor = TerrainEditor.new(city)
	if not had_surface:
		host.city_view_3d.queue_refresh()
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.speed_before_modal = GameClock.Speed.PAUSED
	if host.presentation.is_underground():
		host.presentation.set_view_mode(CityPresentationController.ViewMode.SURFACE)
	host.toolbar.set_stage(Toolbar.Stage.EDITING)
	host.shell.update_phone_tools()
	host.refresh_toolbar()
	host.menu_bar.set_shown(&"city_found", true)
	host.select_tool(GameHost.NO_TOOL)
	host.status_bar.show_editing(city.name)
	host.status_bar.set_message("Drag to pan. Open Tools to shape the land and found your city." if host.shell.phone_layout else editing_message(city.name))
	return true


## Found the city on the shaped land: fix the founding year and difficulty
## from the settings, open the treasury at the difficulty's starting funds
## and set the simulation up on day zero. The clock stays paused, so the
## player can build before time runs; resuming starts it at the speed chosen
## for the city (Slow unless the settings name another). Returns false outside
## the editing stage.
func found_city() -> bool:
	var sim := _host.sim
	if _host.stage != GameHost.Stage.EDITING or sim.city == null:
		return false
	var city := sim.city
	var settings := _host.editing_params
	if settings.has("founded_year"):
		city.founded_year = int(settings["founded_year"])
	if settings.has("difficulty"):
		city.difficulty = clampi(int(settings["difficulty"]), City.Difficulty.EASY, City.Difficulty.HARD)
	city.day = 0
	city.funds = int(City.STARTING_FUNDS[city.difficulty])
	var speed := clampi(int(settings.get("speed", GameClock.Speed.SLOW)), GameClock.Speed.SLOW, GameClock.Speed.FASTEST)
	# Fresh stats for day zero, keeping the Disasters and Auto budget choices
	# the player made while shaping the land. Neither draws a random number.
	var stats := CityStats.new()
	var options := _city_options()
	if not options.is_empty():
		stats.disasters_enabled = bool(options["disasters_enabled"])
		stats.auto_budget = bool(options["auto_budget"])
	if not begin_city(city, {}, _simulation_seed(settings), stats): return false
	_host.speed_before_modal = GameClock.Speed.PAUSED
	_host._last_running_speed = speed
	_host.show_message("Welcome to %s, founded %d. The city is paused; build first, then start the clock." % [city.name, city.founded_year])
	_host.getting_started.begin()
	return true


## Roll a fresh map with the same settings and a new seed (or the one
## given). Only in the editing stage; returns the new city or null.
func regenerate(seed_value: int = -1) -> City:
	if _host.stage != GameHost.Stage.EDITING:
		return null
	var current := _host.sim.city
	var editing_params := _host.editing_params
	var options := _city_options()
	if editing_params.get("source") == "real_world":
		var imported := restore_imported_terrain(editing_params, current)
		if not imported.ok:
			_host.toolbar.set_imported_terrain_reset(false, imported.error)
			_host.show_message(imported.error)
			return null
		var city: City = imported.city
		# Reset restores terrain only; keep the current name, dates and mayor.
		city.name = current.name
		city.difficulty = current.difficulty
		city.founded_year = current.founded_year
		city.mayor = current.mayor
		city.terrain_origin = current.terrain_origin
		city.vegetation = current.vegetation.duplicate(true)
		var settings := editing_params.duplicate(true)
		settings["seed"] = imported.tree_seed
		settings["name"] = city.name
		settings["difficulty"] = city.difficulty
		settings["founded_year"] = city.founded_year
		settings["terrain_origin"] = city.terrain_origin.duplicate(true)
		if not begin_editing(city, settings): return null
		_restore_city_options(options)
		_host.files.mark_generated()
		if _host.cloud_saves != null: _host.cloud_saves.begin_session()
		_host.show_message("Imported terrain restored for %s." % city.name)
		return city
	if seed_value < 0:
		seed_value = randi() % 1000000000
	var settings := editing_params.duplicate()
	settings["seed"] = seed_value
	var city := TerrainGenerator.new().generate(settings, SimRng.new(seed_value))
	city.mayor = current.mayor
	# Vegetation zones the player chose stay with the city on new land.
	city.vegetation = current.vegetation.duplicate(true)
	if not begin_editing(city, settings): return null
	_restore_city_options(options)
	_host.files.mark_generated()
	if _host.cloud_saves != null: _host.cloud_saves.begin_session()
	_host.show_message("New land for %s." % city.name)
	return city


## Legacy unfounded saves omit both choices and use the ordinary city defaults.
## Keep those defaults sparse so toggling back also restores the save baseline.
func save_generator() -> Dictionary:
	if _host.stage != GameHost.Stage.EDITING: return {}
	var generator := _host.editing_params.duplicate()
	generator.erase("disasters_enabled")
	generator.erase("auto_budget")
	if not _host.sim.stats.disasters_enabled: generator["disasters_enabled"] = false
	if _host.sim.stats.auto_budget: generator["auto_budget"] = true
	return generator


## The Disasters and Auto budget choices, kept while the land is reshaped.
func _city_options() -> Dictionary:
	var stats := _host.sim.stats
	if stats == null: return {}
	return {"disasters_enabled": stats.disasters_enabled, "auto_budget": stats.auto_budget}


func _restore_city_options(options: Dictionary) -> void:
	if options.is_empty() or _host.sim.stats == null: return
	_host.sim.stats.disasters_enabled = bool(options["disasters_enabled"])
	_host.sim.stats.auto_budget = bool(options["auto_budget"])
	_host.menu_bar.set_checked(&"disasters_enabled", _host.sim.stats.disasters_enabled)
	_host.menu_bar.set_checked(&"auto_budget", _host.sim.stats.auto_budget)


## Verify the imported-terrain baseline stored in `settings` and rebuild a city
## from it, before any city, settings or random state changes. The result's
## tree seed comes from the binary baseline, not the JSON settings number.
static func restore_imported_terrain(settings: Dictionary, city: City) -> Dictionary:
	var invalid := {"ok": false, "error": "Reset imported terrain is unavailable: the saved baseline is damaged."}
	var version: Variant = settings.get("baseline_version")
	if typeof(version) not in [TYPE_INT, TYPE_FLOAT] or version != 1:
		return invalid
	var encoded: Variant = settings.get("baseline_base64")
	var digest: Variant = settings.get("baseline_sha256")
	if not encoded is String or encoded.length() != ((RealWorldManifest.BASELINE_SIZE + 2) / 3) * 4 or not digest is String or digest.length() != 64:
		return invalid
	var body := Marshalls.base64_to_raw(encoded)
	if body.size() != RealWorldManifest.BASELINE_SIZE or RealWorldManifest.sha256(body).hex_encode() != digest:
		return invalid
	var metadata := {"name": city.name, "difficulty": city.difficulty, "founded_year": city.founded_year}
	var restored := RealWorldManifest.restore_baseline(body, metadata, settings.get("terrain_origin", {}))
	return restored if restored.ok else invalid


## Restore only committed data after the old city has been disposed.
func _restore_mod_progress(result: Dictionary) -> void:
	_host.mod_progress.restore(result.get("explore_mods", {}))
	var messages: Array = result.get("mod_notices", [])
	if not messages.is_empty():
		_host.notices.show("Explore Progress", "\n".join(messages))


## Load a native save. Returns false (and shows why) when the file is bad.
## An unfounded map returns to the editing stage.
func load_city(path: String, personal: bool = true) -> bool:
	return _apply_loaded_city(path, personal, SaveFormat.load(path))


## Keep the current city while reading and validating the selected save.
## A cloud caller can revalidate access after the decode has yielded.
func load_during_loading(path: String, source: LoadSource = LoadSource.PERSONAL, authorized: Callable = Callable()) -> bool:
	var budget := LoadBudget.new(_host.get_tree(), _host.loading_screen.set_phase)
	var result := await SaveFormat.load_during_loading(path, budget)
	var personal := source == LoadSource.PERSONAL or (source == LoadSource.BROWSED and _personal_browse(path))
	if result.ok:
		await budget.stage("Restoring the city simulation")
		await budget.next_frame()
	if authorized.is_valid() and not authorized.call(): return false
	if source == LoadSource.INCLUDED: loaded_speed = GameClock.Speed.PAUSED
	if not _apply_loaded_city(path, personal, result): return false
	if source == LoadSource.INCLUDED: _finish_included_city()
	if source == LoadSource.BROWSED and not personal: _finish_browsed_city()
	return true


func _apply_loaded_city(path: String, personal: bool, result: Dictionary) -> bool:
	var topology: StreetTopology = result.get("topology", null)
	if not bool(result["ok"]):
		_host.notices.show("Cannot Load", "%s couldn't be opened. %s" % [path.get_file(), String(result["error"])])
		return false
	var manual_path := "" if CityFileFlow.is_managed_recovery_path(path) else path
	var city: City = result["city"]
	if String(result["stage"]) == SaveFormat.STAGE_EDITING:
		var settings: Dictionary = result["generator"]
		settings["name"] = city.name
		if not begin_editing(city, settings): return false
		_restore_mod_progress(result)
		_host.files.bind_manual_revision(manual_path, String(result.get("source_sha256", "")))
		_host.files.mark_saved()
		if personal and _host.cloud_saves != null: _host.cloud_saves.begin_session(path)
		if CityFileFlow.is_application_recovery_path(path): _host.files.note_recovery_copy(city, path, true)
		if _keep_unsaved_recovery(path, city):
			_host.show_message("Recovered the unfounded map %s. Save it to keep it." % city.name)
			return true
		_host.show_message("Loaded the unfounded map %s." % city.name)
		return true
	var snapshot: Dictionary = result["snapshot"]
	if not begin_city(city, snapshot, -1, null, topology): return false
	_restore_mod_progress(result)
	var sim := _host.sim
	_host.files.bind_manual_revision(manual_path, String(result.get("source_sha256", "")))
	_host.files.mark_saved()
	if personal and _host.cloud_saves != null: _host.cloud_saves.begin_session(path)
	if CityFileFlow.is_application_recovery_path(path): _host.files.note_recovery_copy(sim.city, path, true)
	var recovered := _keep_unsaved_recovery(path, sim.city)
	loaded_speed = sim.speed
	if sim.budget_review_pending and not sim.stats.auto_budget:
		# Saved during the January review: reopen it, or time never resumes.
		# Closing it continues at the saved speed, as finishing it would have.
		_host.speed_before_modal = sim.speed
		_host.show_message("Loaded %s." % city.name)
		_host.present_budget_review()
		return true
	# With automatic budgeting there is no review to reopen (the yearly backup
	# is written at that moment): the year settles and the city opens paused.
	if sim.budget_review_pending: sim.finish_budget_review()
	# Saved cities open paused like imported and included ones. Restoring the
	# snapshot already reported its running speed, so P resumes that speed.
	sim.set_speed(GameClock.Speed.PAUSED)
	_host.speed_before_modal = GameClock.Speed.PAUSED
	_host.show_message(("Recovered %s. Save it to keep it. %s" if recovered else "Loaded %s. %s") % [city.name, paused_hint()])
	return true


## A city recovered from the copy written when the app left the foreground,
## and never saved under a name, has only that copy on disk. It stays unsaved
## (leaving it asks first) and its copy is kept until the city is saved.
func _keep_unsaved_recovery(path: String, city: City) -> bool:
	if not CityFileFlow.is_application_recovery_path(path) or not _host.save_path.is_empty(): return false
	_host.files.forget_saved()
	_host.files.keep_recovery_until_saved(city)
	return true


## Open a city file the player picked from outside the game's saved cities.
## It opens as that city, unchanged, but the picked file is not its save
## destination: the first Save asks for a name and writes into the game's own
## saved cities, where Load City lists it. A file picked from the saved cities
## folder itself opens as an ordinary load.
func open_browsed_city(path: String) -> bool:
	if _personal_browse(path): return load_city(path)
	if not load_city(path, false): return false
	_finish_browsed_city()
	return true


static func _personal_browse(path: String) -> bool:
	return CloudSaveStore.personal_path(path) or CityFileFlow.is_managed_recovery_path(path)


func _finish_browsed_city() -> void:
	var sim := _host.sim
	_host.save_path = ""
	if _host.cloud_saves != null: _host.cloud_saves.begin_session()
	var note := "Opened %s. Save it to keep it with your saved cities." % sim.city.name
	_host.show_message(note if _host.stage == GameHost.Stage.EDITING or _host.modal_depth > 0 else "%s %s" % [note, paused_hint()])


## Open an included city: a fully imported native save shipped with the game.
## Like a fresh import it is credited to the player, opens paused and needs a
## new personal save; the packaged file is never a save destination.
func open_included_city(path: String) -> bool:
	loaded_speed = GameClock.Speed.PAUSED
	if not load_city(path, false): return false
	_finish_included_city()
	return true


func _finish_included_city() -> void:
	var sim := _host.sim
	_host.save_path = ""
	sim.city.mayor = _mayor_credit()
	_host.files.forget_saved()
	if _host.cloud_saves != null: _host.cloud_saves.begin_session()
	var resume_speed := loaded_speed if loaded_speed != GameClock.Speed.PAUSED else GameClock.Speed.SLOW
	if _host.modal_depth > 0:
		# A saved January review is open; it already holds the city paused.
		_host.speed_before_modal = GameClock.Speed.PAUSED
	else:
		sim.set_speed(GameClock.Speed.PAUSED)
		_host.speed_before_modal = resume_speed
	_host.show_message("Opened %s. %s" % [sim.city.name, paused_hint()])


## Import a classic `.sc2` city; its tax rates go into the stats.
func import_city(path: String) -> bool:
	var result := Sc2Import.load(path)
	if not bool(result["ok"]):
		_host.notices.show("Cannot Import", "%s couldn't be imported. %s" % [path.get_file(), String(result["error"])])
		return false
	var city: City = result["city"]
	city.mayor = _mayor_credit()
	var stats := CityStats.new()
	var taxes: Dictionary = result.get("tax_rates", {})
	stats.tax_residential = int(taxes.get("residential", stats.tax_residential))
	stats.tax_commercial = int(taxes.get("commercial", stats.tax_commercial))
	stats.tax_industrial = int(taxes.get("industrial", stats.tax_industrial))
	if not begin_city(city, {}, -1, stats): return false
	_host.save_path = ""
	_host.sim.set_speed(GameClock.Speed.PAUSED)
	_host.speed_before_modal = GameClock.Speed.SLOW
	if _host.cloud_saves != null: _host.cloud_saves.begin_session()
	var warnings: Array = result.get("warnings", [])
	# Import details stay out of the status line; say only that defaults filled gaps.
	_host.show_message("Imported %s. %s" % [city.name, paused_hint()] if warnings.is_empty() else "Imported %s. Some city details were missing and use defaults. %s" % [city.name, paused_hint()])
	return true


## Bind `city` to the simulation (restoring `snapshot` when given), the
## builder, street names, the views and the shell, and enter play. Anything
## still open from the previous city is closed first.
func begin_city(city: City, snapshot: Dictionary, seed_value: int, stats: CityStats, topology: StreetTopology = null) -> bool:
	var host := _host
	var sim := host.sim
	# A snapshot the simulation would refuse is turned away before the open
	# city is closed, rather than leaving a frozen city with no message.
	if not snapshot.is_empty() and (SaveFormat.validate_snapshot(snapshot) != "" or TourismSaveCodec.problem(snapshot, city) != ""):
		host.notices.show("Cannot Load", DAMAGED_CITY_TEXT + (" Your current city is still open." if host.in_game else ""))
		return false
	if sim.city != city and not host.files.finish_cloud_session(): return false
	host.street_names.leave()
	host.recall_flow.reset()
	host.files.reset()
	host.message_seconds_left = 0.0
	host.explore_switch.dispose()
	host.mod_progress.restore({})
	host.cancel_map_gesture()
	host.window_manager.close_all()
	host.query_panel.close()
	host.notices.clear_pending()
	host.notice_dialog.dismiss()
	host.choice_dialog.cancel()
	sim.set_speed(GameClock.Speed.PAUSED)
	host.restore_sim_processing()
	sim.setup(city, seed_value, stats, snapshot)
	if not snapshot.is_empty() and sim.restore(snapshot) != OK:
		# Refused after setting up: the previous city is already closed. Return
		# to the title with the reason rather than show a city that never runs.
		host.in_game = false
		host.stage = GameHost.Stage.NONE
		host._show_title()
		host.notices.show("Cannot Load", DAMAGED_CITY_TEXT)
		return false
	host.builder = Builder.new(city, sim.stats, sim)
	if topology != null: host.street_topology.adopt(topology, city)
	else: host.street_topology.rebuild(city)
	host.street_naming_service.set_station_allocator(StationNameResolver.reconcile)
	host.street_naming_service.bind_city(city,host.street_topology)
	var view := host.city_view_3d
	var saved_view := host.preferences.duplicate()
	if host.loading_screen.visible: view.defer_refresh_for_loading()
	host.presentation.bind_city(city)
	view.bind_street_names(host.street_topology,host.street_naming_service)
	host.mini_map.bind(city, view)
	if not _has_bound_camera:
		var focus: Vector3 = saved_view.get("center_3d", Vector3(64, 0, 64))
		var cell := Vector2i(clampi(int(focus.x), 0, City.WIDTH - 1), clampi(int(focus.z), 0, City.HEIGHT - 1))
		focus.y = CityGeometry3D.surface_height(city, cell)
		view.set_camera_state(focus, int(saved_view.get("rotation_3d", 0)), float(saved_view.get("size_3d", 72.0)))
		_has_bound_camera = true
	host.mini_map.generate_image()
	host.window_manager.bind_all(sim)
	host.in_game = true
	host.stage = GameHost.Stage.PLAY
	host.terrain_editor = null
	host.editing_params = {}
	host.toolbar.set_stage(Toolbar.Stage.PLAY)
	host.menu_bar.set_shown(&"city_found", false)
	host.title_screen.close()
	host.shell.set_chrome_visible(true)
	host.select_tool(GameHost.NO_TOOL if host.toolbar.touch_layout else Tools.Kind.QUERY)
	host.sync_status_speed()
	host.status_bar.refresh(sim)
	host.refresh_toolbar()
	host.menu_bar.set_checked(&"speed", true, sim.speed)
	host.menu_bar.set_checked(&"disasters_enabled", sim.stats.disasters_enabled)
	host.menu_bar.set_checked(&"auto_budget", sim.stats.auto_budget)
	host.menu_bar.set_checked(&"underground", host.presentation.is_underground())
	view.set_active(true)
	# Saves reopen in Build, outside the casino. Finish any saved visit there
	# so a load cannot erase its loss by starting a fresh entry baseline.
	if not snapshot.is_empty(): sim.casino_end_visit()
	return true


## Only an absent seed asks the simulation to pick a random one. Explicit
## seeds (including signed terrain seeds) use the non-negative range.
static func _simulation_seed(settings: Dictionary) -> int:
	if not settings.has("seed"):
		return -1
	return int(settings["seed"]) & 0x7fffffffffffffff


## The player's mayor name as credited on a new or imported city.
func _mayor_credit() -> String:
	return ViewPreferences.mayor_credit(_host.preferences.get("mayor_name", ""))
