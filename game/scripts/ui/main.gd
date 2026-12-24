# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The game host: the title screen and the in-game shell (map, toolbar,
## status bar, menus, minimap). Everything a player does goes through this
## node; the simulation only ever hears from it.
##
## The host owns input, menu dispatch, modal state and the loading screen,
## and wires the pieces together. Its helpers own the rest:
## `GameShellLayout` (the chrome), `CityFileFlow` (dialogs, saving and
## quitting), `CitySession` (new, founded, loaded and imported cities),
## `ConstructionFlow` (building), `ExploreModeSwitch` (entering and leaving
## Explore), `PreferencesController` (options), `WindowManager` (report
## windows) and `NoticeQueue` (notices).
class_name GameHost
extends Node

const Platform := preload("res://scripts/platform/mobile_platform.gd")

## A gaming-resort table was closed (Leave table, Escape or the city closing).
signal casino_closed

## NONE before a city exists, EDITING while the land is shaped, PLAY after founding.
enum Stage { NONE, EDITING, PLAY }

const NO_TOOL := -1
## Visible time for transient feedback, independent of simulation speed.
const MESSAGE_SECONDS := 7.0
## Disasters that travel across the city; the camera follows them by default.
const FOLLOWED_DISASTERS: Array[StringName] = [&"tornado", &"monster", &"hurricane", &"plane_crash", &"microwave"]

@onready var sim: Simulation = $Simulation
var street_names: StreetNamesSession
var street_topology := StreetTopology.new()
var street_naming_service := StreetNamingService.new()
var _sim_process_holds: Dictionary = {}
var _sim_process_before_holds := true
var presentation: CityPresentationController
var display_layout: DisplayLayout
var entity_records: CityEntityRecords
@onready var mini_map: MiniMap = $MiniMap
@onready var ui_layer: CanvasLayer = $UI

var shell: GameShellLayout
var recall_flow: MayoralRecallFlow
var files: CityFileFlow
var session: CitySession
var cloud_saves: CloudSaveSession
var construction: ConstructionFlow
var prefs: PreferencesController
var window_manager: WindowManager
var notices: NoticeQueue
var explore_switch: ExploreModeSwitch
## Hosts this city for a VR headset; created the first time Explore in VR opens.
var companion_link: CompanionLinkHost
var companion_marker: CompanionExplorerMarker

const BanklineOverlay := preload("res://scripts/ui/stadium/bankline_overlay.gd")
const BanklineCourt := preload("res://scripts/exploration/stadium/bankline_court.gd")
const StadiumAudience := preload("res://scripts/exploration/stadium/stadium_audience.gd")
const StadiumAccess := preload("res://scripts/exploration/stadium/stadium_access.gd")

var modal_layer: CanvasLayer
var _bankline: BanklineOverlay
var _bankline_court: BanklineCourt
var _bankline_lot: Node3D
var _bankline_chrome_visible := true
var _bankline_walker_visual: Node3D
var _bankline_anchor := Vector2i(-1, -1)
var loading_screen: GameLoadingScreen
var city_view_3d: CityView3D
var mod_progress := ExploreModProgress.new()
var mod_registry := ExploreModRegistry.new()
var exploration: CityExplorationController
var explore_hud: ExploreHUD
var cursor_caption_3d: Label
## True while the camera follows a moving disaster; panning the map lets go.
var follow_disaster := false
## Tests may supply a separate preference file without changing city saves.
var preferences_path := ViewPreferences.PATH
var builder: Builder
var toolbar: Toolbar
var status_bar: StatusBar
var menu_bar: GameMenuBar
var share_dialog: ShareCityDialog
var title_screen: TitleScreen
var new_city_dialog: NewCityDialog
var load_dialog: LoadDialog
var save_dialog: SaveDialog
var notice_dialog: NoticeDialog
var choice_dialog: ConstructionChoiceDialog
var query_panel: QueryPanel
## First steps for a newly founded city, in the corner of the map.
var getting_started: GettingStarted
## The gaming-resort table, created the first time one opens.
var casino_overlay: CasinoTableOverlay
## Music, interface sounds and effects.
var audio: GameAudio
var _casino_hid_hud := false
## The VR Explore companion when this run is one (see VrCompanion); null otherwise.
var companion: VrCompanion
var _mod_dialogue: ConstructionChoiceDialog

## The selected tool, or NO_TOOL.
var tool := NO_TOOL
var in_game := false
var stage := Stage.NONE
## The terrain tools of the editing stage; null once the city is founded.
var terrain_editor: TerrainEditor
## Settings of the map being shaped (see `TerrainGenerator`), kept for
## Regenerate, for founding and for unfounded saves.
var editing_params: Dictionary = {}
## File the current city was loaded from or last saved to.
var save_path := ""
var preferences: Dictionary = {}
var controls := ControlBindings.new()
## Windows created so far, by name.
var windows: Dictionary:
	get: return window_manager.windows

## Open modal dialogs; the city is paused while this is above zero.
var modal_depth := 0
## Speed to restore when the last modal closes.
## Frame cap while a desktop window is in the background.
const BACKGROUND_MAX_FPS := 15
## Menu choices that wait for the January budget review to be finished.
const REVIEW_HELD_ACTIONS: Array[StringName] = [&"city_new", &"city_load", &"city_import", &"city_share",
	&"explore", &"street_names", &"cheats", &"disaster", &"go_to_emergency", &"next_damage_site"]
const REVIEW_HELD_MESSAGE := "Finish the budget review first: choose Done in the Budget window."
## Shown when a city speed key is pressed in Explore, where the city waits.
const EXPLORE_HELD_MESSAGE := "The city waits while you explore. Its clock resumes when you return to Build."
var speed_before_modal: int = GameClock.Speed.SLOW
## The speed Pause returns to: the last speed the city actually ran at.
var _last_running_speed: int = GameClock.Speed.SLOW
## Time left before the status message reverts; zero keeps it up.
var message_seconds_left := 0.0
var _tool_before_bulldoze := NO_TOOL
var _temporary_bulldoze := false
var _drag_active := false
var _query_hover := Vector2i(-1, -1)
var _query_hover_suppressed := false
var _active_drag_from := Vector2i(-1, -1)
var _active_drag_to := Vector2i(-1, -1)
var _last_click_button := MOUSE_BUTTON_LEFT
var _query_refresh_pending := false
var _damage_street_city: City
var _damage_street_rect := Rect2i()
## A batched day changed data grids; refresh their presentation once per batch.
var _day_presentation_pending := false
var _previous_auto_accept_quit := true
var _application_suspended := false
## False until the title is up; a city file asked for earlier waits here.
var _title_ready := false
## Platform readings for the incoming-city check; tests inject folders here.
var incoming_environment: Dictionary = {}
var _startup_city_path := ""
## False while another application has focus (minimized or behind another window).
var _cloud_foreground_requested := false
var _window_in_foreground := true
var _background_save_error: Error = OK
## True while the January budget review holds the city.
var _review_open := false
## True once the player presses with the mouse or a finger; Tab returns to
## keyboard navigation. Decides whether the city's own controls keep focus.
var _pointer_navigation := false
## The mouse buttons and fingers that are down now. A control keeps the focus
## it took until they lift: a button that loses focus mid-press drops the click.
var _mouse_held := false
var _touches_held: Dictionary = {}
const GamepadNavigation := preload("res://scripts/ui/gamepad_navigation.gd")
var _gamepad_navigation: GamepadNavigation


func _init() -> void:
	recall_flow = MayoralRecallFlow.new(self)
	session = CitySession.new(self)
	construction = ConstructionFlow.new(self)
	prefs = PreferencesController.new(self)
	window_manager = WindowManager.new(self)
	notices = NoticeQueue.new(self)
	explore_switch = ExploreModeSwitch.new(self)


func _ready() -> void:
	# Windows borderless fullscreen keeps a 1-pixel frame in the clear color,
	# and a resize can briefly show it; match the shell backdrop, not stock gray.
	RenderingServer.set_default_clear_color(UITheme.BACKDROP)
	UITheme.ensure_font_fallbacks()
	IOSGestureScroll.install_tree(self)
	shell = GameShellLayout.new(self)
	add_child(shell)
	# A test may supply its own file flow before the host enters the tree.
	if files == null: files = CityFileFlow.new(self)
	add_child(files)
	if cloud_saves == null:
		var library := CloudSaveStore.new("user://cloud-saves")
		library.open_library("")
		var service := CloudSaveCoordinator.new(library, AppleCloudPlatform.new())
		cloud_saves = CloudSaveSession.new(self, service, library)
	_previous_auto_accept_quit = get_tree().auto_accept_quit
	get_tree().auto_accept_quit = false
	get_window().close_requested.connect(files.quit_game)
	# The Mac build's project name avoids the colon its app file cannot hold,
	# so the window is titled with the game's name here.
	get_window().title = "Sin City: Desert Dreams"
	# A companion launched beside another copy of the game keeps its own settings.
	if XrSession.is_companion(): preferences_path = XrSession.user_arg("--vr-prefs=", preferences_path)
	preferences = Platform.read_view_preferences(preferences_path)
	MeasurementUnits.current = preferences["measurement_system"]
	controls.configure(preferences.get("control_bindings",{}))
	display_layout = DisplayLayout.new()
	add_child(display_layout)
	display_layout.bind(get_window())
	display_layout.restore_window(preferences)
	city_view_3d = CityView3D.new()
	city_view_3d.controls = controls
	city_view_3d.name = "CityView3D"
	add_child(city_view_3d)
	city_view_3d.bind_display_layout(display_layout)
	city_view_3d.bind_analytics(CityOverlay3D.new(), CityUnderground3D.new())
	city_view_3d.input_blocked = is_camera_input_blocked
	city_view_3d.touch_input_blocked = is_touch_camera_input_blocked
	presentation = CityPresentationController.new()
	presentation.name = "Presentation"
	presentation.view = city_view_3d
	presentation.input_blocked = is_input_blocked
	presentation.set_touch_ui_ownership_checker(touch_ui_owned)
	presentation.drag_cancelled.connect(cancel_map_gesture)
	add_child(presentation)
	entity_records = CityEntityRecords.new()
	entity_records.simulation = sim
	modal_layer = CanvasLayer.new()
	modal_layer.name = "Modal"
	modal_layer.layer = 20
	add_child(modal_layer)
	var loading_layer := CanvasLayer.new()
	loading_layer.name = "Loading"
	loading_layer.layer = 30
	add_child(loading_layer)
	loading_screen = GameLoadingScreen.new()
	loading_layer.add_child(loading_screen)
	_build_chrome()
	_build_dialogs()
	street_names = StreetNamesSession.new()
	add_child(street_names)
	street_names.bind(self,street_naming_service,street_topology)
	street_naming_service.changed.connect(_on_station_names_changed)
	_connect_simulation()
	_connect_presentation()
	prefs.apply()
	files.connect_cloud_library()
	explore_hud = ExploreHUD.new()
	explore_hud.controls = controls
	explore_hud.layer = 8
	explore_hud.sensitivity = preferences["explore_sensitivity"]
	explore_hud.invert_y = preferences["explore_invert_y"]
	add_child(explore_hud)
	explore_hud.bind_layout(display_layout)
	explore_hud.chrome_changed.connect(shell.schedule)
	explore_hud.settings_requested.connect(func() -> void:
		var options := window_manager.open("options") as OptionsWindow
		if options != null: options.tabs.current_tab = 1)
	exploration = CityExplorationController.new()
	exploration.mod_progress = mod_progress
	mod_registry.set_preferences(preferences.get("explore_enabled_mods",[]))
	mod_registry.scan("res://explore_mods")
	exploration.mod_packs = mod_registry.active_packs()
	mod_registry.changed.connect(_mods_changed)
	explore_hud.mods_requested.connect(open_explore_mods)
	exploration.controls = controls
	exploration.set_pedestrian_character(preferences["explore_character"])
	add_child(exploration)
	exploration.bind(city_view_3d,explore_hud,sim)
	add_child(preload("res://scripts/platform/low_memory_guard.gd").new(self))
	explore_hud.navigation.bind(exploration,mini_map)
	explore_hud.navigation.map_visible = bool(preferences.get("minimap",true))
	exploration.set_touch_controls_enabled(Platform.uses_touch())
	exploration.touch_controls_changed.connect(func(_on: bool) -> void:
		if is_instance_valid(shell) and is_exploring(): shell.update_minimap_visibility())
	exploration.input_blocked = is_explore_input_blocked
	exploration.mod_dialogue_presenter = open_mod_dialogue
	exploration.mod_dialogue_dismisser = close_mod_dialogue
	exploration.release_ui_focus = display_layout.release_city_focus
	exploration.return_requested.connect(explore_switch.leave)
	exploration.casino_table_requested.connect(_on_casino_table_requested)
	exploration.stadium_available = func() -> bool: return not is_companion_session()
	exploration.stadium_requested = _open_bankline
	exploration.active_changed.connect(_on_bankline_explore_changed)
	audio = GameAudio.new()
	audio.name = "Audio"
	add_child(audio)
	audio.apply_preferences(preferences)
	audio.bind(self)
	city_view_3d.feedback.plane_impacted.connect(func() -> void: audio.play(&"explosion"))
	exploration.audio = audio
	menu_bar.popup_opened.connect(exploration.suspend)
	get_window().focus_exited.connect(exploration.suspend)
	get_window().focus_exited.connect(restore_temporary_bulldoze)
	get_window().focus_exited.connect(cancel_map_gesture)
	menu_bar.popup_opened.connect(restore_temporary_bulldoze)
	mini_map.input_blocked = is_minimap_input_blocked
	display_layout.metrics_changed.connect(shell.apply_metrics)
	status_bar.resized.connect(shell.schedule)
	status_bar.minimum_size_changed.connect(shell.schedule)
	menu_bar.resized.connect(shell.schedule)
	shell.register_chrome(ui_layer)
	shell.register_chrome(modal_layer)
	shell.apply_popups(ui_layer)
	shell.apply_popups(modal_layer)
	shell.apply_metrics(display_layout.metrics)
	var pointer_layer := CanvasLayer.new()
	pointer_layer.layer = 31
	add_child(pointer_layer)
	_gamepad_navigation = GamepadNavigation.new()
	_gamepad_navigation.host = self
	pointer_layer.add_child(_gamepad_navigation)
	get_viewport().gui_focus_changed.connect(_on_gui_focus_changed)
	if XrSession.is_companion(): start_companion()
	else: _show_title()
	_open_startup_city.call_deferred()


func _build_chrome() -> void:
	shell.build_chrome(ui_layer)
	status_bar.controls = controls
	menu_bar.action_requested.connect(_on_menu_action)
	menu_bar.tools_requested.connect(func() -> void: shell.set_phone_tools_open(not shell.phone_tools_open))
	menu_bar.inspect_requested.connect(func() -> void:
		if stage == Stage.PLAY: select_tool(Tools.Kind.QUERY))
	toolbar.tool_selected.connect(select_tool)
	toolbar.found_requested.connect(func() -> void: run_loading("Founding city…","Preparing your city for play.",session.found_city))
	toolbar.regenerate_requested.connect(func() -> void: files.request_city_action(&"regenerate"))
	status_bar.emergency_requested.connect(go_to_emergency)
	status_bar.pause_requested.connect(toggle_pause)
	status_bar.speed_requested.connect(_request_speed)
	status_bar.set_gamepad_hints(InputDevice.is_gamepad())
	query_panel.demolish_requested.connect(construction._on_demolish_requested)
	query_panel.rename_requested.connect(construction.prompt_rename)
	query_panel.sign_edit_requested.connect(construction.prompt_sign)
	query_panel.closed.connect(sync_query_feedback)
	getting_started = GettingStarted.new()
	ui_layer.add_child(getting_started)
	getting_started.bind(self)


func _build_dialogs() -> void:
	title_screen = TitleScreen.new()
	title_screen.quit_button.visible = can_quit_application()
	title_screen.continue_requested.connect(files.continue_city)
	title_screen.new_city_requested.connect(func() -> void: files.request_city_action(&"new"))
	title_screen.load_requested.connect(func() -> void: files.request_city_action(&"load"))
	title_screen.import_requested.connect(func() -> void: files.request_city_action(&"import"))
	title_screen.quit_requested.connect(files.quit_game)
	title_screen.settings_requested.connect(func() -> void: window_manager.open("options"))
	title_screen.privacy_requested.connect(func() -> void: window_manager.open("privacy"))
	title_screen.license_requested.connect(func() -> void: window_manager.open("license"))
	title_screen.help_requested.connect(func() -> void: window_manager.open("help"))
	title_screen.shortcuts_blocked = func() -> bool: return modal_depth > 0 or files.picker_modal or loading_screen.visible
	modal_layer.add_child(title_screen)
	new_city_dialog = NewCityDialog.new()
	new_city_dialog.run_loading = run_loading
	new_city_dialog.started.connect(func(params: Dictionary, city: City) -> void: session.start_new_city(params, city))
	new_city_dialog.closed.connect(pop_modal)
	modal_layer.add_child(new_city_dialog)
	load_dialog = LoadDialog.new()
	load_dialog.load_requested.connect(files.load_selected_path)
	load_dialog.bundled_city_requested.connect(func(path: String) -> void: run_loading("Opening included city…",path.get_file().get_basename(),session.load_during_loading.bind(path, CitySession.LoadSource.INCLUDED)))
	load_dialog.share_requested.connect(files.request_city_share)
	load_dialog.delete_requested.connect(files.request_save_deletion)
	load_dialog.closed.connect(pop_modal)
	load_dialog.browse_requested.connect(files.open_native_load_dialog)
	modal_layer.add_child(load_dialog)
	share_dialog = ShareCityDialog.new()
	share_dialog.closed.connect(func() -> void:
		pop_modal()
		files.restore_share_browser())
	modal_layer.add_child(share_dialog)
	save_dialog = SaveDialog.new()
	save_dialog.save_requested.connect(files._on_save_name_submitted)
	save_dialog.closed.connect(files._on_save_dialog_closed)
	modal_layer.add_child(save_dialog)
	notice_dialog = NoticeDialog.new()
	notice_dialog.closed.connect(notices._on_notice_closed)
	modal_layer.add_child(notice_dialog)
	choice_dialog = ConstructionChoiceDialog.new()
	choice_dialog.chosen.connect(construction._on_choice_made)
	choice_dialog.cancelled.connect(construction._on_choice_cancelled)
	modal_layer.add_child(choice_dialog)


func _connect_simulation() -> void:
	sim.map_changed.connect(_on_city_map_changed)
	city_view_3d.live_refreshing.connect(func(running: bool) -> void:
		if running: acquire_sim_process_hold(&"damage_view")
		else: release_sim_process_hold(&"damage_view"))
	sim.day_advanced.connect(_on_day_advanced)
	sim.days_batch_finished.connect(_on_days_batch_finished)
	sim.year_ended.connect(func(_y: int) -> void: refresh_toolbar())
	sim.funds_changed.connect(func(funds: int) -> void: status_bar.set_funds(funds))
	sim.population_changed.connect(func(p: int) -> void: status_bar.set_population(p))
	sim.tourists_changed.connect(func(t: int) -> void: status_bar.set_tourists(t))
	sim.speed_changed.connect(_on_speed_changed)
	sim.budget_review_due.connect(_on_budget_review_due)
	sim.notice_raised.connect(notices.raise)
	sim.disaster_started.connect(_on_disaster_started)
	sim.earthquake_shake_changed.connect(city_view_3d.set_earthquake_shake)
	sim.disaster_ended.connect(func(_k: StringName) -> void: refresh_toolbar())


func _on_city_map_changed(rect: Rect2i) -> void:
	presentation.invalidate_livestock_source()
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	var moving := city_view_3d.feedback != null and city_view_3d.feedback.moving_incident_point().is_finite()
	var live_damage: bool = moving or (disasters != null and disasters.active().get("kind", "") == "tornado")
	if sim.batching and live_damage and not presentation.is_underground() and city_view_3d.overlay_kind() == &"":
		if _damage_street_city != sim.city:
			_damage_street_city = sim.city
			_damage_street_rect = Rect2i()
		_damage_street_rect = _damage_street_rect.merge(rect) if _damage_street_rect.has_area() else rect
		city_view_3d.queue_live_refresh(_reconcile_damage_streets)
	else:
		city_view_3d.finish_live_refresh()
		_reconcile_changed_streets(rect)
		city_view_3d.queue_refresh(sim.batching)
	mini_map.generate_image()
	_query_refresh_pending = true


func _reconcile_damage_streets(budget: StreetTopology.LoadBudget) -> void:
	var current := _damage_street_city != null and _damage_street_city == sim.city
	var rect := _damage_street_rect
	_damage_street_city = null
	_damage_street_rect = Rect2i()
	if not current or not street_topology.is_bound_to(sim.city): return
	if budget != null:
		await street_naming_service.reconcile_during_refresh(budget)
		street_names.structural_changed()
	else: _reconcile_changed_streets(rect)


func _reconcile_changed_streets(rect: Rect2i) -> void:
	if street_topology.is_bound_to(sim.city):
		street_naming_service.reconcile(rect)
		street_names.structural_changed()


func _connect_presentation() -> void:
	city_view_3d.view_changed.connect(_on_3d_view_changed)
	city_view_3d.camera_moved_by_player.connect(_on_player_moved_camera)
	presentation.preview.footprint_changed.connect(sync_3d_cursor)
	presentation.tile_clicked.connect(_on_tile_clicked)
	presentation.tile_hovered.connect(_on_tile_hovered)
	presentation.drag_started.connect(_on_drag_started)
	presentation.drag_updated.connect(_on_drag_updated)
	presentation.drag_ended.connect(_on_drag_ended)
	presentation.overlay_changed.connect(func(kind: StringName) -> void:
		menu_bar.set_checked(&"overlay", true, kind)
		prefs.set_value("overlay", String(kind)))
	presentation.view_mode_changed.connect(func(mode: int) -> void:
		menu_bar.set_checked(&"underground", mode == CityPresentationController.ViewMode.UNDERGROUND)
		query_panel.underground_view = mode == CityPresentationController.ViewMode.UNDERGROUND
		if query_panel.is_open() and sim.city != null: query_panel.show_tile(sim.city, sim, query_panel.tile))


# ── VR companion ─────────────────────────────────────────────────────────

## Run as the VR Explore companion: a lobby instead of the title screen, and
## no Build interface, simulation clock or saving. `link` replaces the
## network client and `options` the headset camera, QR reader and launch
## arguments (tests use stand-ins).
func start_companion(link: Node = null, options: Dictionary = {}) -> VrCompanion:
	if companion != null: return companion
	companion = VrCompanion.new(self)
	add_child(companion)
	companion.start(link, options)
	return companion


func is_companion_session() -> bool:
	return companion != null


func _show_title() -> void:
	DisplayServer.screen_set_keep_on(false)
	explore_switch.dispose()
	files.refresh_continue_offer()
	title_screen.open()
	shell.set_chrome_visible(false)


## Open a city file handed to the game from outside (the system's "open
## with", or a file named when the game was started). A `.sc2d` city opens as
## Load City → Browse opens it and a classic `.sc2` city is imported. An open
## city with unsaved changes is offered a save first, and a file that cannot
## be opened says why in the usual dialog. A request made before the title is
## ready, or while a dialog or loading screen is up, waits for it.
func open_external_city(path: String) -> void:
	if not _title_ready or not is_instance_valid(files):
		_startup_city_path = path
		return
	files.open_external(path)


## Once the title is up: open the city file asked for before then, or the
## first one named on the command line.
func _open_startup_city() -> void:
	_title_ready = true
	var path := _startup_city_path
	_startup_city_path = ""
	if path.is_empty(): path = startup_city_argument(OS.get_cmdline_args())
	if not path.is_empty() and not is_companion_session(): files.open_external(path)
	else: _open_incoming_city()


## iOS leaves a city sent from AirDrop, Mail or "Open in" in the app's Inbox.
## Arrivals move beside the player's cities; the first one opens when the
## title is showing, and otherwise waits in the Load City list. Other systems
## have no such folder, so this does nothing there.
func _open_incoming_city() -> void:
	if not _title_ready or is_companion_session(): return
	var incoming := Platform.take_incoming_cities(incoming_environment)
	refresh_received_classic_count()
	if not incoming.is_empty() and title_screen.visible and not in_game:
		open_external_city(incoming[0])
	elif in_game:
		var classic_count := 0
		for path in incoming:
			if path.get_extension().to_lower() == "sc2": classic_count += 1
		if classic_count > 0:
			show_message("%d classic %s received. Open Import Classic City to choose what to import." % [classic_count, "city" if classic_count == 1 else "cities"])


func refresh_received_classic_count() -> void:
	title_screen.set_received_classic_count(Platform.received_classic_cities(incoming_environment).size())


## The first argument that names an existing `.sc2d` or `.sc2` file, or "".
static func startup_city_argument(arguments: PackedStringArray) -> String:
	for argument in arguments:
		if argument.begins_with("-") or argument.contains("://"): continue
		if argument.get_extension().to_lower() in [SaveFormat.EXTENSION, "sc2"] and FileAccess.file_exists(argument): return argument
	return ""


# ── Entry points ─────────────────────────────────────────────────────────
# Tests and tools drive the game through these; the helpers do the work.

func start_new_city(params: Dictionary, prebuilt: City = null) -> City:
	return session.start_new_city(params, prebuilt)


func found_city() -> bool:
	return session.found_city()


## Bring back the list of first steps for a young city, as Help offers.
func show_getting_started() -> void:
	if not getting_started.offer(): show_message("The getting-started list is for a newly founded city.")


func regenerate(seed_value: int = -1) -> City:
	return session.regenerate(seed_value)


func load_city(path: String) -> bool:
	if not session.load_city(path): return false
	files.adopt_autosave(path)
	return true


func import_city(path: String) -> bool:
	return session.import_city(path)


## Bind an already loaded or generated city and enter play (see `CitySession.begin_city`).
func begin_city(city: City, snapshot: Dictionary, seed_value: int, stats: CityStats, topology: StreetTopology = null) -> bool:
	return session.begin_city(city, snapshot, seed_value, stats, topology)


func save_city() -> Error:
	return files.save_city()


func open_new_city_dialog() -> void:
	files.open_new_city_dialog()


func handle_drag(from: Vector2i, to: Vector2i) -> Dictionary:
	return construction.handle_drag(from, to)


func set_option(key: StringName, value: Variant) -> void:
	prefs.set_option(key, value)


func open_window(window_name: String) -> Control:
	return window_manager.open(window_name)


func enter_explore() -> bool:
	return explore_switch.enter()


func return_to_build() -> void:
	explore_switch.leave()


# ── Loading and the application lifecycle ───────────────────────────────

## Run `work` behind the loading screen, including operations that yield
## between slices. Hold simulation processing without changing saved speed.
func run_loading(title: String, detail: String, work: Callable, mode := CityPreviewArt.Mode.BUILD) -> Variant:
	if loading_screen.visible or not work.is_valid(): return null
	sim.finish_pending_day()
	city_view_3d.finish_live_refresh()
	var focused := get_viewport().gui_get_focus_owner()
	var focus: WeakRef = weakref(focused) if focused != null else null
	acquire_sim_process_hold(&"loading")
	var explore_processing := is_instance_valid(exploration) and exploration.is_physics_processing()
	var was_exploring := is_exploring()
	interrupt_map_input()
	if is_instance_valid(exploration): exploration.set_physics_process(false)
	loading_screen.open(title, detail, mode)
	city_view_3d.set_loading_cover(true)
	await loading_screen.presented_frame()
	var result: Variant = await work.call()
	await city_view_3d.finish_loading_refresh(loading_screen.set_phase)
	# Explore normally captures the pointer immediately. Keep the loading
	# surface in control until its final covered frame has been presented.
	if is_exploring(): Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	city_view_3d.set_loading_cover(false)
	await loading_screen.presented_frame()
	var restore_focus := get_viewport().gui_get_focus_owner() == loading_screen or get_viewport().gui_get_focus_owner() == null
	loading_screen.close()
	release_sim_process_hold(&"loading")
	if is_instance_valid(exploration): exploration.set_physics_process(explore_processing)
	if is_exploring() and not was_exploring and not exploration.is_suspended() and not is_input_blocked():
		exploration.resume()
	elif not is_exploring() and restore_focus and not notice_dialog.is_open() and not choice_dialog.is_open():
		var previous := focus.get_ref() as Control if focus != null else null
		if is_instance_valid(previous) and previous.is_visible_in_tree(): previous.grab_focus()
	# A notice opened by the work, or a covered form that stayed open, gets
	# its keyboard owner back even if loading consumed input after it opened.
	for modal: Control in [notice_dialog,choice_dialog,new_city_dialog,load_dialog,save_dialog]:
		if modal.is_visible_in_tree():
			UIFactory.contain_modal_focus(modal)
			break
	return result


## Current-city committed progress; saving never dispatches script callbacks.
func explore_progress_snapshot() -> Dictionary:
	return mod_progress.snapshot()


## True while the January backup is the autosave being written; a fast
## clock's January copies are spaced by CityFileFlow.write_autosave.
var _january_autosave := false


## Write an autosave of the open city, or of the land still being shaped,
## to the next of its rotating copies. The January backup and the timed
## autosave both come here; the named save is never touched.
func autosave() -> Error:
	if is_companion_session(): return ERR_UNAVAILABLE
	if sim.is_mayor_dismissed(): return ERR_UNAVAILABLE
	if not in_game or stage == Stage.NONE:
		return ERR_UNAVAILABLE
	sim.finish_pending_day()
	city_view_3d.finish_live_refresh()
	return files.write_autosave(_january_autosave)


## iOS returns to the title when the player closes a city.
func can_quit_application() -> bool:
	return application_can_quit(OS.get_name())


static func application_can_quit(os_name: String) -> bool:
	return Platform.can_quit_application({"os_name": os_name})


## Save a recovery copy while a mobile OS still allows background execution.
## Named and annual saves, and the unsaved-changes state, are left untouched.
##
## `resolve_round` is false for a brief loss of focus (Control Center, a
## banner, an iPad window switch): a casino round in play is held as it is.
## Only a real move to the background, where the process may be ended, plays
## the round out; that call may follow a focus loss that already suspended.
func suspend_for_background(recovery_path: String = "", resolve_round: bool = true) -> Error:
	if is_companion_session(): return ERR_UNAVAILABLE
	if sim.is_mayor_dismissed(): return ERR_UNAVAILABLE
	if _help_sources_open(): (windows.help as HelpWindow).sources_dialog.close()
	if is_instance_valid(new_city_dialog) and new_city_dialog.is_open(): new_city_dialog.cancel_online_work()
	var round_in_play := is_casino_open() and casino_overlay.round_in_progress()
	if _application_suspended and _background_save_error == OK and not (resolve_round and round_in_play): return OK
	_application_suspended = true
	if is_instance_valid(_bankline): _bankline.set_held(true)
	# A round in play is played out as it stands (not refunded, so leaving
	# the app never undoes a bad hand) and the table closes; the recovery
	# copy written on the way to the background never holds a stake.
	if round_in_play:
		if resolve_round: casino_overlay.resolve_round_now()
		else: casino_overlay.set_round_held(true)
	acquire_sim_process_hold(&"background")
	interrupt_map_input()
	speed_before_modal = GameClock.Speed.PAUSED
	if not is_instance_valid(sim) or sim.city == null or stage == Stage.NONE:
		_background_save_error = ERR_UNAVAILABLE
		return _background_save_error
	sim.set_speed(GameClock.Speed.PAUSED)
	sim.finish_pending_day()
	city_view_3d.finish_live_refresh()
	var path := CityFileFlow.application_recovery_path() if recovery_path.is_empty() else recovery_path
	# A copy another city left there, never opened since, joins that city's
	# autosaves before this city's copy takes its place.
	# One that stays because this city's copy goes elsewhere is left alone.
	var stays := cloud_saves != null and cloud_saves.keeps_recovery_file(path)
	var preservation := files.preserve_unclaimed_recovery(path) if is_instance_valid(files) and not stays else OK
	if preservation != OK:
		_background_save_error = preservation
		return preservation
	var fallback := CityFileFlow.application_recovery_fallback_path()
	var owns_fallback := is_instance_valid(files) and files.holds_recovery_copy(sim.city, fallback)
	if cloud_saves != null and cloud_saves.prepare_application_recovery(path) != OK:
		# If optional identity metadata cannot be invalidated, retain the old
		# authenticated copy and put latest playable progress in a bounded file.
		path = fallback
		preservation = files.preserve_unclaimed_recovery(path) if is_instance_valid(files) else OK
		if preservation != OK:
			_background_save_error = preservation
			return preservation
	_background_save_error = SaveFormat.save(path, sim.city, {}, SaveFormat.STAGE_EDITING, session.save_generator(), explore_progress_snapshot()) if stage == Stage.EDITING else SaveFormat.save(path, sim.city, sim.snapshot(), SaveFormat.STAGE_PLAY, {}, explore_progress_snapshot())
	if _background_save_error == OK and is_instance_valid(files) and CityFileFlow.is_application_recovery_path(path):
		files.note_recovery_copy(sim.city, path)
	var cloud_error: Error = cloud_saves.capture_background(path if _background_save_error == OK else "") if cloud_saves != null else OK
	if _background_save_error == OK and cloud_error == OK and is_instance_valid(files) and CityFileFlow.is_tracked_application_recovery_path(path):
		if owns_fallback or files.preserve_unclaimed_recovery(fallback, false) == OK:
			files.retire_fallback_recovery()
	return _background_save_error


func _refresh_foreground_cloud() -> void:
	# Focus-in and resumed can describe one return, even before _process runs.
	# Background notifications reset this latch, so long suspension never relies
	# on a stale scheduler timestamp to recognize a genuinely new return.
	if cloud_saves == null or _cloud_foreground_requested: return
	_cloud_foreground_requested = true
	cloud_saves.coordinator.refresh(&"foreground")


func resume_from_background() -> void:
	_refresh_foreground_cloud()
	if is_instance_valid(new_city_dialog) and new_city_dialog.is_open(): new_city_dialog.resume_online_work()
	if not _application_suspended: return
	_application_suspended = false
	if is_instance_valid(_bankline): _bankline.set_held(false)
	if is_instance_valid(casino_overlay): casino_overlay.set_round_held(false)
	release_sim_process_hold(&"background")
	cancel_map_gesture()
	speed_before_modal = GameClock.Speed.PAUSED
	if is_instance_valid(sim): sim.set_speed(GameClock.Speed.PAUSED)
	# A casino round the app played out on the way to the background.
	var casino_note := casino_overlay.take_background_summary() if is_instance_valid(casino_overlay) else ""
	if _background_save_error != OK and _background_save_error != ERR_UNAVAILABLE:
		notices.show("Recovery Backup Failed", "The recovery copy could not be written while the app was in the background. Your saved cities are unchanged. Save the city before leaving the app.")
		if not casino_note.is_empty(): show_message(casino_note)
	elif is_instance_valid(sim) and sim.city != null and stage == Stage.PLAY:
		show_message(("%s " % casino_note if not casino_note.is_empty() else "") + "Paused while you were away. Choose a speed to continue.")
	# The app came back, so the recovery copy written on the way out is not
	# needed, unless it is the only copy of a recovered city never saved by name.
	if _background_save_error == OK and is_instance_valid(files) and not files.keeps_recovery_until_saved(sim.city): files.discard_recovery_copy()
	_background_save_error = OK


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED]: _cloud_foreground_requested = false
	if what in [NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_RESUMED]:
		_refresh_foreground_cloud()
		_open_incoming_city.call_deferred()
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		prefs.flush()
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		# project.godot sets quit_on_go_back=false, so Android Back arrives here.
		if is_instance_valid(files): go_back()
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_window_in_foreground = what == NOTIFICATION_APPLICATION_FOCUS_IN
		if is_instance_valid(sim): sync_keep_screen_on()
	if not Platform.is_mobile():
		if cloud_saves != null and what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED]: cloud_saves.capture_background()
		# Switching to another window keeps terrain downloads going; only an
		# OS-level pause stops them. A hidden or background window renders
		# slowly to spare the laptop battery; the simulation clock uses delta.
		if is_instance_valid(new_city_dialog) and new_city_dialog.is_open():
			if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
				new_city_dialog.terrain_dialog.extent_map.cancel_gesture()
			elif what == NOTIFICATION_APPLICATION_PAUSED:
				new_city_dialog.cancel_online_work()
			elif what == NOTIFICATION_APPLICATION_RESUMED:
				new_city_dialog.resume_online_work()
		if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
			Engine.max_fps = BACKGROUND_MAX_FPS
			if bool(preferences.get("pause_in_background", true)):
				if is_instance_valid(sim): acquire_sim_process_hold(&"desktop_background")
				# Music and loops pause with the city instead of playing over other apps.
				if is_instance_valid(audio): audio.set_background(true)
		elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
			Engine.max_fps = 0
			if is_instance_valid(sim): release_sim_process_hold(&"desktop_background")
			if is_instance_valid(audio): audio.set_background(false)
		return
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if is_instance_valid(presentation): suspend_for_background("", what == NOTIFICATION_APPLICATION_PAUSED)
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		if is_instance_valid(presentation): resume_from_background()


## Android Back closes the front-most thing as Escape does (a notice, dialog,
## window, the phone Tools drawer, the Explore menu, the tool). Exploring with
## nothing open, it opens the Explore menu. With nothing left to close it
## leaves through the normal quit path, which offers to save the city first.
func go_back() -> void:
	if loading_screen.visible: return
	if _back_has_target(): escape(true)
	else: files.quit_game()


## True when Escape would close or cancel something rather than do nothing.
func _back_has_target() -> bool:
	return share_dialog.is_open() or is_casino_open() or notice_dialog.is_open() or choice_dialog.is_open() \
		or new_city_dialog.is_open() or load_dialog.is_open() or save_dialog.is_open() or _help_sources_open() \
		or window_manager.front() != null or _drag_active or query_panel.is_open() \
		or (shell.phone_layout and shell.phone_tools_open) or is_exploring() \
		or street_names.is_active() or tool != NO_TOOL


## Keep the display awake only while a city's clock runs in the focused
## window. A background, minimized or suspended game lets the display sleep.
func keep_screen_on_wanted(speed: int = -1) -> bool:
	var running := (sim.speed if speed < 0 else speed) != GameClock.Speed.PAUSED
	return running and in_game and _window_in_foreground and not _application_suspended


func sync_keep_screen_on(speed: int = -1) -> void:
	DisplayServer.screen_set_keep_on(keep_screen_on_wanted(speed))


# ── Tools and the inspector ──────────────────────────────────────────────

## Make `new_tool` the active tool (NO_TOOL for none). A whole-map tool
## (the sea level) is applied once instead and the current tool stays.
func select_tool(new_tool: int, preserve_gesture: bool = false) -> void:
	if street_names != null and street_names.is_active(): return
	if is_exploring(): return
	if new_tool != NO_TOOL and Tools.is_immediate(new_tool):
		if construction != null: construction.apply_immediate(new_tool)
		return
	if shell.phone_layout and shell.phone_tools_open and not preserve_gesture:
		shell.set_phone_tools_open(false)
	if not preserve_gesture:
		drop_temporary_bulldoze()
		cancel_map_gesture()
	tool = new_tool
	presentation.set_tool_input(tool)
	presentation.pick_purpose = 1 if tool == Tools.Kind.QUERY or tool == Tools.Kind.BULLDOZE else 0
	toolbar.set_active(tool)
	shell.update_phone_tools()
	shell.schedule()
	status_bar.set_tool_text(Tools.display_name(tool) if tool != NO_TOOL else "none")
	if status_bar.message_label.text in Toolbar.DISPATCH_HINTS.values(): status_bar.set_message("")
	presentation.preview.clear()
	if in_game and not preserve_gesture:
		presentation.select_tool(tool)
		if presentation.is_underground():
			status_bar.set_message("Underground · pipes and subway")
		# A finger never sees the button's tooltip, so its advice is said here.
		if Tools.is_dispatch_tool(tool):
			show_message(Toolbar.DISPATCH_HINTS[tool])
	if preserve_gesture and _drag_active:
		construction.preview_drag(_active_drag_from, _active_drag_to)
	if tool != Tools.Kind.QUERY: _query_hover = Vector2i(-1, -1)
	presentation.refresh_query_pointer_hover()
	sync_query_feedback()


func open_query(at: Vector2i) -> void:
	if stage != Stage.PLAY or sim.city == null:
		return
	sim.finish_pending_day()
	query_panel.show_tile(sim.city, sim, at)
	sync_query_feedback()


## Station renames apply only to the city currently shown.
func _on_station_names_changed(revision: int, affected: Dictionary) -> void:
	if sim.city == null or city_view_3d.city != sim.city: return
	var anchors: Array[Vector2i] = []
	for anchor: Vector2i in affected.get("station_anchors",[]): anchors.append(anchor)
	if anchors.is_empty(): return
	city_view_3d.buildings.refresh_station_names(anchors)
	if query_panel.is_open(): query_panel.show_tile(sim.city,sim,query_panel.tile)
	if is_instance_valid(exploration):
		var transit := exploration.transit_service as ExploreTransitService
		if is_instance_valid(transit) and transit.network != null and transit.network.city == sim.city:
			transit.refresh_names(revision)
			explore_hud.set_transit_status(transit.status())


## A status message that stays readable at every simulation speed.
func show_message(text: String) -> void:
	status_bar.set_message(text)
	message_seconds_left = MESSAGE_SECONDS


## True where a keyboard is in use: a desktop, or a phone or tablet with one
## attached. Captions and hints name keys only then.
func key_hints_shown() -> bool:
	var environment: Dictionary = menu_bar.key_hint_environment if is_instance_valid(menu_bar) else {}
	return not Platform.uses_touch(environment) or Platform.has_keyboard(environment)


## Bring the toolbar, emergency action and street menus up to date with the city.
func refresh_toolbar() -> void:
	refresh_street_menus()
	# A keyboard can be attached or removed while the app runs.
	var key_hints := key_hints_shown()
	toolbar.set_key_hints(key_hints)
	status_bar.set_key_hints(key_hints)
	if sim.city == null:
		return
	if stage == Stage.EDITING and editing_params.get("source") == "real_world":
		var imported := CitySession.restore_imported_terrain(editing_params, sim.city)
		toolbar.set_imported_terrain_reset(imported.ok, imported.error)
	else:
		toolbar.set_procedural_regeneration()
	toolbar.refresh(sim.city, sim.stats, sim.get_system(&"disasters"), sim.get_system(&"rewards"))
	if Tools.is_dispatch_tool(tool) and toolbar.is_locked(tool):
		# The emergency is over (or its last station is gone): crews can no
		# longer be sent, so the tool goes back to Inspect.
		var reason := String(toolbar.lock_reasons.get(tool, ""))
		select_tool(Tools.Kind.QUERY)
		if stage == Stage.PLAY:
			show_message("The emergency is over; crews stood down." if reason == Builder.REASON_NO_EMERGENCY else ConstructionFlow.sentence(reason))
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	var available := stage == Stage.PLAY and disasters != null and disasters.emergency_target().x >= 0
	status_bar.set_emergency_available(available)
	menu_bar.set_enabled(&"go_to_emergency", available)
	DisasterDamageReview.sync(self)


# ── Map input ────────────────────────────────────────────────────────────

func _on_tile_clicked(at: Vector2i, button: int) -> void:
	_last_click_button = button
	if is_exploring() or is_input_blocked():
		return
	if stage != Stage.PLAY:
		return
	if button == MOUSE_BUTTON_RIGHT:
		open_query(at)
	elif tool == Tools.Kind.QUERY:
		open_query(at)
	elif tool == Tools.Kind.SIGN:
		construction.prompt_sign(at)


func _on_tile_hovered(at: Vector2i) -> void:
	_query_hover = at if tool == Tools.Kind.QUERY and not is_exploring() and not is_input_blocked() else Vector2i(-1, -1)
	sync_query_feedback()
	if is_exploring() or is_input_blocked() or _drag_active:
		return
	if at.x < 0 or tool == NO_TOOL or tool == Tools.Kind.QUERY or tool == Tools.Kind.SIGN:
		presentation.preview.clear()
		return
	construction.preview_drag(at, at)


func _on_drag_started(from: Vector2i, to: Vector2i) -> void:
	_drag_active = false
	if is_exploring() or is_input_blocked() or _last_click_button == MOUSE_BUTTON_RIGHT:
		return
	if tool == NO_TOOL or tool == Tools.Kind.QUERY or tool == Tools.Kind.SIGN:
		return
	_drag_active = true
	construction.begin_drag(from)
	_active_drag_from = from
	_active_drag_to = to
	construction.preview_drag(from, to)


func _on_drag_updated(from: Vector2i, to: Vector2i) -> void:
	if is_exploring(): return
	if _drag_active:
		_active_drag_from = from
		_active_drag_to = to
		construction.preview_drag(from, to)


func _on_drag_ended(from: Vector2i, to: Vector2i) -> void:
	if is_exploring():
		cancel_map_gesture()
		return
	if not _drag_active:
		return
	_drag_active = false
	presentation.preview.clear()
	if not is_input_blocked():
		construction.handle_drag(from, to)


## Stop whatever the player was doing on the map: a held temporary
## Bulldoze, a drag or pan in progress, and Explore movement.
func interrupt_map_input() -> void:
	restore_temporary_bulldoze()
	cancel_map_gesture()
	if is_exploring(): exploration.suspend()


## Drop any drag, pan, preview or hover in progress on the map.
func cancel_map_gesture() -> void:
	if construction != null: construction.end_drag()
	_query_hover = Vector2i(-1, -1)
	sync_query_feedback()
	_drag_active = false
	_active_drag_from = Vector2i(-1, -1)
	_active_drag_to = Vector2i(-1, -1)
	presentation.cancel_drag()
	presentation.preview.clear()
	if city_view_3d != null:
		city_view_3d.cancel_pan()
		city_view_3d.clear_cursor()
	if cursor_caption_3d != null:
		cursor_caption_3d.hide()


# ── Keyboard ─────────────────────────────────────────────────────────────

## Release cleanup must run before focused controls can consume the key-up.
func _input(event: InputEvent) -> void:
	# Hints follow the device in use: keys, touch or a controller's buttons.
	if InputDevice.note(event): status_bar.set_gamepad_hints(InputDevice.is_gamepad())
	if is_instance_valid(_gamepad_navigation) and _gamepad_navigation.handle_event(event):
		get_viewport().set_input_as_handled()
		return
	if windows.has("options") and (windows.options as OptionsWindow).capture_event(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_C \
			and (event.ctrl_pressed or event.meta_pressed) and event.alt_pressed and event.shift_pressed \
			and not _is_text_field(get_viewport().gui_get_focus_owner()):
		# Windows reports AltGr as Ctrl+Alt, so a text field keeps the chord
		# (AltGr+Shift+C types a letter on some layouts) and an unopened dialog
		# leaves the key for whoever else wants it.
		if open_cheat_dialog():
			get_viewport().set_input_as_handled()
		return
	if _is_mac_fullscreen_chord(event):
		if not loading_screen.visible: prefs.set_option(&"fullscreen", not display_layout.fullscreen)
		get_viewport().set_input_as_handled()
		return
	# An editing text field would swallow the first Escape (it only stops
	# editing), leaving its dialog open; the dialog closes on the first press.
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE \
			and _dialog_text_field_focused():
		escape()
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(_bankline):
		# A finger can enter the stadium before it lifts. Retire that contact
		# in Explore so its touch controls are ready as soon as the match ends.
		if event is InputEventScreenTouch and (not event.pressed or event.canceled):
			_note_navigation_input(event)
			exploration.handle_event(event, true)
		elif event is InputEventMouseButton and event.device == InputEvent.DEVICE_ID_EMULATION and not event.pressed:
			_note_navigation_input(event)
		return
	_note_navigation_input(event)
	if is_instance_valid(exploration): exploration.note_pointer_event(event)
	if is_exploring() and event is InputEventKey and not is_input_blocked() and window_manager.front() == null and _navigation_shortcut_available() and exploration.handle_navigation_key(event):
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(exploration) and event is InputEventKey and not event.pressed:
		exploration.handle_event(event)
	if is_instance_valid(exploration):
		if event is InputEventScreenTouch or event is InputEventScreenDrag:
			if is_input_blocked() and is_exploring(): exploration.suspend()
			if exploration.handle_event(event,touch_ui_owned(event.position)):
				get_viewport().set_input_as_handled()
		elif event.device == InputEvent.DEVICE_ID_EMULATION and is_exploring() and (event is InputEventMouseMotion or event is InputEventMouseButton):
			if not touch_ui_owned(event.position) and exploration.handle_event(event):
				get_viewport().set_input_as_handled()
	if event is InputEventKey and not event.pressed and controls.matches(event,&"bulldoze"):
		restore_temporary_bulldoze(true)


## Remember whether the player is pointing or navigating with the keyboard.
func _note_navigation_input(event: InputEvent) -> void:
	var was_held := _pointer_held()
	if event is InputEventScreenTouch:
		if event.pressed:
			_pointer_navigation = true
			_touches_held[event.index] = true
		else:
			_touches_held.erase(event.index)
	elif event is InputEventMouse:
		_mouse_held = (event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE)) != 0
		if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			_pointer_navigation = true
			_mouse_held = true
	elif event is InputEventKey and event.pressed and (event.is_action(&"ui_focus_next") or event.is_action(&"ui_focus_prev")):
		_pointer_navigation = false
	# The press is over: the control it landed on has acted and can let go.
	if was_held and not _pointer_held(): _release_pointer_focus.call_deferred()


func _pointer_held() -> bool:
	return _mouse_held or not _touches_held.is_empty()


## Tab with nothing focused starts keyboard navigation at the tools.
func _begin_keyboard_navigation() -> bool:
	if not in_game or is_exploring() or is_input_blocked() or get_viewport().gui_get_focus_owner() != null: return false
	return toolbar.focus_tools()


## True for the city's own controls: the toolbar, footer, menu bar, city name,
## inspector and getting-started list. Windows, dialogs and text fields are
## not among them.
func _is_city_chrome(control: Control) -> bool:
	if control == null or _is_text_field(control): return false
	for owner: Control in [toolbar, status_bar, menu_bar, query_panel, shell.city_name_button, toolbar.touch_selection, getting_started]:
		if is_instance_valid(owner) and (owner == control or owner.is_ancestor_of(control)): return true
	return false


## A press with the mouse or a finger leaves the keyboard with the city, so
## its keys (pause, rotate, zoom, pan) keep working: one of the city's own
## controls that takes focus while the player is pointing gives it up again
## once the press is over. It keeps focus while the button or finger is down,
## because a button that loses focus mid-press never reports the click. Focus
## reached with Tab stays for keyboard navigation.
func _on_gui_focus_changed(control: Control) -> void:
	if _pointer_navigation and not _pointer_held() and _is_city_chrome(control):
		_release_pointer_focus.call_deferred()


func _release_pointer_focus() -> void:
	if not _pointer_navigation or _pointer_held() or not is_inside_tree(): return
	var control := get_viewport().gui_get_focus_owner()
	if _is_city_chrome(control): control.release_focus()


## Map controls retain their close shortcut; other focused controls own typing.
func _navigation_shortcut_available() -> bool:
	if display_layout != null and display_layout.blocks_city_touch(): return false
	var focus := get_viewport().gui_get_focus_owner()
	return focus == null or explore_hud.navigation.is_ancestor_of(focus)


## True while a text field inside an open modal dialog has keyboard focus.
func _dialog_text_field_focused() -> bool:
	var focused := get_viewport().gui_get_focus_owner()
	if not focused is LineEdit: return false
	for dialog: Control in [notice_dialog, save_dialog, new_city_dialog, load_dialog, share_dialog]:
		if is_instance_valid(dialog) and dialog.visible and dialog.is_ancestor_of(focused): return true
	return false


## macOS keeps F11 for Show Desktop; Ctrl+Cmd+F is the Mac fullscreen chord.
func _is_mac_fullscreen_chord(event: InputEvent) -> bool:
	if OS.get_name() != "macOS" or not event is InputEventKey: return false
	var key := event as InputEventKey
	return key.pressed and not key.echo and key.keycode == KEY_F and key.ctrl_pressed and key.meta_pressed \
		and not key.alt_pressed and not key.shift_pressed


## Return from a held temporary Bulldoze to the tool under it.
func restore_temporary_bulldoze(preserve_gesture: bool = false) -> void:
	if not _temporary_bulldoze: return
	var previous := _tool_before_bulldoze
	drop_temporary_bulldoze()
	select_tool(previous, preserve_gesture)


## Forget a temporary Bulldoze without returning to the tool under it.
func drop_temporary_bulldoze() -> void:
	_temporary_bulldoze = false
	_tool_before_bulldoze = NO_TOOL


## The tool the player chose: the one under a temporary Bulldoze, if any.
func chosen_tool() -> int:
	return _tool_before_bulldoze if _temporary_bulldoze else tool


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if key.echo:
		return
	if is_instance_valid(_bankline):
		if key.pressed and key.keycode == KEY_ESCAPE:
			escape()
			get_viewport().set_input_as_handled()
		return
	if is_exploring():
		# Text and modal owners must suspend before a shortcut can queue input.
		if is_explore_input_blocked(): exploration.suspend()
		if exploration.handle_event(event):
			get_viewport().set_input_as_handled()
			return
	if not key.pressed:
		if controls.matches(key,&"bulldoze"):
			restore_temporary_bulldoze(true)
		return
	# Preserve Shift+plus while leaving application/OS chords to their owners.
	if key.ctrl_pressed or key.meta_pressed or key.alt_pressed:
		return
	if key.keycode == KEY_ESCAPE:
		escape()
		get_viewport().set_input_as_handled()
		return
	if (key.is_action(&"ui_focus_next") or key.is_action(&"ui_focus_prev")) and _begin_keyboard_navigation():
		get_viewport().set_input_as_handled()
		return
	if is_camera_input_blocked():
		return
	if controls.matches(key,&"fullscreen"):
		prefs.set_option(&"fullscreen", not display_layout.fullscreen)
		get_viewport().set_input_as_handled()
		return
	if controls.matches(key,&"night_mode"):
		prefs.set_option(&"night_mode", not city_view_3d.is_night_mode())
		get_viewport().set_input_as_handled()
		return
	if stage != Stage.PLAY:
		return
	if is_exploring() and (controls.matches(key,&"pause") or controls.matches(key,&"faster") or controls.matches(key,&"slower")):
		# Explore holds the city: its speed keys change nothing, and say so.
		show_message(EXPLORE_HELD_MESSAGE)
		get_viewport().set_input_as_handled()
		return
	if controls.matches(key,&"pause"): sim.set_speed(_last_running_speed if sim.speed == GameClock.Speed.PAUSED else GameClock.Speed.PAUSED)
	elif controls.matches(key,&"faster"): sim.set_speed(sim.speed + 1)
	elif controls.matches(key,&"slower"): sim.set_speed(sim.speed - 1)
	elif controls.matches(key,&"underground"): toggle_underground()
	elif controls.matches(key,&"query"): select_tool(Tools.Kind.QUERY)
	elif controls.matches(key,&"bulldoze"):
		if tool != Tools.Kind.BULLDOZE:
			_tool_before_bulldoze = tool
			_temporary_bulldoze = true
			select_tool(Tools.Kind.BULLDOZE, true)
	else: return
	get_viewport().set_input_as_handled()


## Pause the city, or resume it at the speed it last ran at, as the pause
## key does. The footer's speed control and a controller's Start button land
## here; they act through the Speed menu's own path, so the January review
## and Explore answer them the same way.
func toggle_pause() -> void:
	_request_speed(_last_running_speed if sim.speed == GameClock.Speed.PAUSED else GameClock.Speed.PAUSED)


## One speed slower or faster, for a controller's triggers.
func step_speed(change: int) -> void:
	_request_speed(sim.speed + change)


func _request_speed(speed: int) -> void:
	if not in_game or stage == Stage.NONE or (is_input_blocked() and not _review_alone_holds_input()): return
	if is_exploring():
		show_message(EXPLORE_HELD_MESSAGE)
		return
	_on_menu_action(&"speed", speed)


## Escape: close the front-most thing, otherwise drop the tool. Android Back
## (`from_back`) does the same, except that while a street name is being
## typed it cancels that edit (Escape leaves typing to the text field).
func escape(from_back: bool = false) -> void:
	if files.picker_modal: return # The system picker handles Cancel.
	if share_dialog.is_open():
		share_dialog.close()
		return
	if loading_screen.visible: return
	if is_instance_valid(_bankline) and not notice_dialog.is_open():
		_bankline.close()
		return
	if is_casino_open() and not notice_dialog.is_open():
		casino_overlay.request_leave()
		return
	if notice_dialog.is_open():
		notice_dialog.dismiss()
	elif choice_dialog.is_open():
		choice_dialog.cancel()
	elif new_city_dialog.is_open() and new_city_dialog.terrain_dialog.sources_dialog.visible:
		# Only the credits close; the chooser and its download keep going.
		new_city_dialog.terrain_dialog.sources_dialog.close()
	elif new_city_dialog.is_open():
		if new_city_dialog.terrain_dialog.visible: new_city_dialog.terrain_dialog.close()
		else: new_city_dialog.close()
	elif load_dialog.is_open():
		load_dialog.close()
	elif save_dialog.is_open():
		save_dialog.close()
	elif _help_sources_open():
		(windows.help as HelpWindow).sources_dialog.close()
	elif window_manager.front() != null:
		window_manager.front().call("close")
	elif _drag_active:
		cancel_map_gesture()
	elif query_panel.is_open():
		query_panel.close()
	elif shell.phone_layout and shell.phone_tools_open:
		shell.set_phone_tools_open(false)
	elif is_exploring():
		if explore_hud.navigation.expanded: exploration.toggle_navigation()
		elif exploration.is_suspended(): exploration.resume()
		else: exploration.pause()
	elif street_names.is_active():
		if not street_names.panel.name_edit.has_focus(): street_names.leave()
		elif from_back: street_names.cancel_edit()
	elif tool != NO_TOOL:
		select_tool(NO_TOOL)
	elif display_layout.fullscreen:
		prefs.set_option(&"fullscreen", false)


func toggle_underground() -> void:
	if street_names.is_active(): return
	if is_exploring(): return
	presentation.set_view_mode(CityPresentationController.ViewMode.SURFACE if presentation.is_underground() else CityPresentationController.ViewMode.UNDERGROUND)


# ── Menus ────────────────────────────────────────────────────────────────

func _on_menu_action(action: StringName, value: Variant) -> void:
	if is_companion_session(): return
	if in_game and sim.is_mayor_dismissed(): return
	if loading_screen.visible: return
	var view_action := action in [&"zoom_in", &"zoom_out", &"zoom", &"rotate", &"recenter", &"underground", &"overlay"]
	# The January review keeps its reports, saving and Settings; anything that
	# needs the map or another city says why it waits instead of doing nothing.
	var review := _review_alone_holds_input()
	if review and (view_action or action in REVIEW_HELD_ACTIONS):
		show_message(REVIEW_HELD_MESSAGE)
		if not view_action: return
	if view_action and (is_exploring() or is_input_blocked() or WindowDrag.is_dragging()):
		menu_bar.set_checked(&"zoom", true, city_view_3d.zoom_level())
		menu_bar.set_checked(&"underground", presentation.is_underground())
		menu_bar.set_checked(&"overlay", true, presentation.get_overlay())
		return
	if street_names.is_active() and action in [&"underground",&"overlay",&"explore"]: return
	# Keyboard accelerators reach the menu even while a dialog has the input.
	if action in [&"city_new",&"city_load",&"city_save",&"city_save_as",&"options"] and ((is_input_blocked() and not review) or WindowDrag.is_dragging()): return
	if not view_action or action in [&"overlay", &"underground"]:
		sim.finish_pending_day()
	match action:
		&"street_names": street_names.enter()
		&"vegetation": window_manager.open("vegetation")
		&"explore": explore_switch.request()
		&"explore_vr": open_vr_host_panel()
		&"city_new": files.request_city_action(&"new")
		&"city_found": run_loading("Founding city…","Preparing your city for play.",session.found_city)
		&"city_load": files.request_city_action(&"load")
		&"city_save": files.save_from_menu()
		&"city_save_as": files.open_save_dialog()
		&"city_rename": session.prompt_rename()
		&"city_share": files.request_city_share()
		&"city_import": files.request_city_action(&"import")
		&"city_quit": files.quit_game()
		&"speed":
			if stage == Stage.EDITING:
				show_message("Found the city to start the clock.")
			else:
				var chosen := clampi(int(value), GameClock.Speed.PAUSED, GameClock.Speed.FASTEST)
				# A speed chosen during the January review, Pause included, is the
				# speed the city has when the review closes.
				if _review_open: speed_before_modal = chosen
				sim.set_speed(chosen)
				if is_exploring():
					show_message("The city waits while you explore. %s applies when you return to Build." % String(GameClock.SPEED_NAMES.get(chosen, "That speed")))
		&"zoom_in": city_view_3d.zoom_in()
		&"zoom_out": city_view_3d.zoom_out()
		&"zoom": city_view_3d.set_zoom_level(int(value))
		&"rotate": city_view_3d.cycle_rotation()
		&"recenter": city_view_3d.recenter()
		&"underground":
			presentation.set_view_mode(CityPresentationController.ViewMode.UNDERGROUND if bool(value) else CityPresentationController.ViewMode.SURFACE)
		&"overlay":
			presentation.set_overlay(StringName(String(value)))
		&"labels", &"button_labels", &"vehicles", &"minimap", &"disasters_enabled", &"auto_budget", &"night_mode":
			prefs.set_option(action, bool(value))
		&"window": window_manager.open(String(value))
		&"disaster": request_disaster(StringName(String(value)))
		&"go_to_emergency": go_to_emergency()
		&"next_damage_site": DisasterDamageReview.show_next(self)
		&"options": window_manager.open("options")
		&"help": window_manager.open("help")
		&"getting_started": show_getting_started()
		&"cheats": open_cheat_dialog()
		&"privacy": window_manager.open("privacy")
		&"about": open_about()


## The city's vegetation zones changed: redraw its trees and any open
## description of a tree tile.
func vegetation_changed() -> void:
	city_view_3d.queue_refresh()
	if query_panel.is_open(): query_panel.refresh(sim.city, sim)


func open_about() -> void:
	var version := String(ProjectSettings.get_setting("application/config/version", "Development"))
	var body := "Version %s\n\n" % version
	body += "Developed by Sierra Burkhart (sierra760)\n© 2026 Bristlecone Artists LLC\n\n"
	body += "A desert city builder. Lay out zones, wire them up, keep the water flowing and the books balanced.\n\n"
	body += "Project-authored code: GNU General Public License, version 3 or later (GPL-3.0-or-later), with an additional permission for Apple's App Store. Free software; no warranty.\n\n"
	body += "Art, models and included cities: Creative Commons Attribution-NonCommercial-ShareAlike 4.0 (CC-BY-NC-SA-4.0). %s\n\n" % LicenseWindow.PUBLISHER_RIGHTS
	body += "Source code for this version: %s\n\n" % LicenseWindow.source_url(version)
	body += "Fonts and third-party components retain their separate terms and notices. Read License for the full code license."
	notices.queue("About Sin City: Desert Dreams", body,
		[["Done", &"ok"], ["Read License", &"license"]], _on_about_closed)


func _on_about_closed(choice: StringName) -> void:
	if choice == &"license":
		window_manager.open("license")


## Secret codes are entered explicitly so text never doubles as map/actor input.
## The notice queue handles pausing, touch focus, cancelling and restoring speed.
func open_cheat_dialog() -> bool:
	if stage != Stage.PLAY or is_input_blocked() or WindowDrag.is_dragging(): return false
	var lines := preload("res://scripts/content/cheat_lines.gd")
	notices.queue("Secret Municipal Paperwork", lines.PROMPT,
		[["Submit", &"submit"], ["Never mind", &"cancel"]], _on_cheat_submitted, true)
	return true


static func _is_text_field(control: Control) -> bool:
	return control is LineEdit or control is TextEdit


func _on_cheat_submitted(choice: StringName) -> void:
	if choice != &"submit" or stage != Stage.PLAY: return
	sim.finish_pending_day()
	city_view_3d.finish_live_refresh()
	var result := sim.redeem_cheat(notice_dialog.prompt_text())
	status_bar.refresh(sim)
	refresh_toolbar()
	window_manager.refresh_open()
	_query_refresh_pending = true
	notices.show(String(result["title"]), String(result["body"]))


## Reveal the current emergency in Build, preserving the clock and selected tool.
func go_to_emergency() -> void:
	if stage != Stage.PLAY or is_input_blocked(): return
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	if disasters == null: return
	var point := disasters.emergency_target()
	if point.x < 0:
		refresh_toolbar()
		return
	if is_exploring(): explore_switch.leave()
	cancel_map_gesture()
	presentation.set_view_mode(CityPresentationController.ViewMode.SURFACE)
	presentation.set_overlay(&"")
	city_view_3d.set_center_cell(point)
	# Going back to a moving disaster picks up following it again.
	follow_disaster = StringName(String(disasters.active().get("kind", ""))) in FOLLOWED_DISASTERS


func request_disaster(kind: StringName) -> bool:
	if stage != Stage.PLAY:
		return false
	sim.finish_pending_day()
	city_view_3d.finish_live_refresh()
	var ok := sim.request_disaster(kind)
	if not ok:
		var message := "%s can't start right now." % DisasterParams.display_name(kind)
		var disasters := sim.get_system(&"disasters")
		if disasters != null and disasters.has_method("unavailable_reason"):
			var reason := String(disasters.call("unavailable_reason", sim.city, kind))
			if not reason.is_empty(): message += " " + reason
		show_message(message)
	return ok


# ── Gaming resorts ───────────────────────────────────────────────────────

## Sit down at a gaming-resort table: pauses the city behind the table and
## suspends Explore until the player leaves. Refused (false) before founding,
## while another dialog holds input, or for an unknown resort or game; a
## treasury below the table minimum is refused with a notice. `rng` seeds
## the table (tests); null draws a fresh seed.
func open_casino_table(resort: StringName, game: StringName, rng: CasinoRng = null) -> bool:
	if stage != Stage.PLAY or sim.city == null or is_input_blocked() or WindowDrag.is_dragging():
		return false
	if not ResortThemes.has(resort):
		notices.show("Table Closed", CasinoLines.UNKNOWN_RESORT)
		return false
	if not ResortThemes.offers(resort, game):
		notices.show(ResortThemes.resort_name(resort), CasinoLines.UNKNOWN_GAME)
		return false
	var check := sim.casino().can_play(resort, sim.city.funds)
	if not bool(check["ok"]):
		notices.show(ResortThemes.resort_name(resort), String(check["reason"]))
		return false
	if casino_overlay == null:
		casino_overlay = CasinoTableOverlay.new()
		modal_layer.add_child(casino_overlay)
		casino_overlay.bind_layout(display_layout)
		casino_overlay.closed.connect(_on_casino_closed)
		casino_overlay.round_settled.connect(func(_resort: StringName, _game: StringName, _outcome: Dictionary) -> void: _refresh_after_casino())
		if audio != null: audio.bind_casino(casino_overlay)
	if not is_exploring() or exploration.resort_service == null or not exploration.resort_service.is_inside() or sim.casino().recall.visit_resort != resort:
		sim.casino_begin_visit(resort)
	push_modal()
	modal_layer.move_child(casino_overlay, modal_layer.get_child_count() - 1)
	casino_overlay.open(sim, resort, game, rng)
	return true


## True while a gaming-resort table is open.
func is_casino_open() -> bool:
	return is_instance_valid(casino_overlay) and casino_overlay.is_open()


## Close an open table at once (the city is closing or being replaced);
## a round in play has its stake refunded.
func force_close_casino() -> void:
	if is_casino_open(): casino_overlay.force_close()
	if is_instance_valid(companion_link): companion_link.city_closing()


func _on_casino_closed() -> void:
	if not is_exploring() or exploration.resort_service == null or not exploration.resort_service.is_inside():
		sim.casino_end_visit()
	pop_modal()
	if is_instance_valid(exploration): exploration.release_casino_table_view()
	# Resume Explore now, when nothing else holds input, so the HUD comes
	# back without flashing its paused panel until the next physics tick.
	# The controller's own check keeps a manual pause and an open window.
	if is_exploring() and exploration.is_suspended(): exploration.resume_if_unblocked()
	if _casino_hid_hud:
		_casino_hid_hud = false
		if is_instance_valid(explore_hud): explore_hud.visible = is_exploring()
	_refresh_after_casino()
	casino_closed.emit()


## A seat on a resort floor in Explore: open its table, hold the seated
## camera view and hide the Explore HUD (its paused panel) behind the table.
## Explore suspends while the table holds input and resumes after it closes.
func _on_casino_table_requested(resort: StringName, game: StringName, table: Dictionary) -> void:
	if is_companion_session():
		companion.decline_casino_table()
		return
	if not open_casino_table(resort, game):
		exploration.release_casino_table_view()
		return
	exploration.hold_casino_table_view(table)
	if is_instance_valid(explore_hud) and explore_hud.visible:
		explore_hud.visible = false
		_casino_hid_hud = true


func _refresh_after_casino() -> void:
	if sim.city == null: return
	status_bar.refresh(sim)
	refresh_toolbar()
	window_manager.refresh_open()
	_query_refresh_pending = true


# ── Modal state ──────────────────────────────────────────────────────────

func _open_bankline(anchor: Vector2i) -> bool:
	if not is_exploring() or is_companion_session() or is_input_blocked() or WindowDrag.is_dragging(): return false
	if not StadiumAccess.exists(sim.city, anchor): return false
	_bankline_lot = city_view_3d.buildings.stadium_lot_at(anchor)
	if not is_instance_valid(_bankline_lot): return false
	_bankline = BanklineOverlay.new()
	_bankline.name = "Bankline"
	_bankline_anchor = anchor
	var gamepad := exploration.using_walking_gamepad()
	push_modal()
	exploration.suspend()
	explore_hud.hide()
	_bankline_chrome_visible = ui_layer.visible
	ui_layer.hide()
	modal_layer.add_child(_bankline)
	_bankline.closed.connect(_on_bankline_closed)
	_bankline_court = BanklineCourt.new()
	_bankline_court.name = "BanklineCourt"
	city_view_3d.world.add_child(_bankline_court)
	var field: Transform3D = _bankline_lot.get_meta("authored_transform")
	var stadium_pose := city_view_3d.buildings.global_transform * field
	field.basis *= Basis(Vector3.UP, BanklineCourt.skyline_yaw(sim.city, anchor, city_view_3d.catalog))
	_bankline_court.global_transform = city_view_3d.buildings.global_transform * field
	# The camera is inside the stadium's own occluder shell. Keep that shell
	# from hiding either the stands or the active playing surface.
	city_view_3d.set_explore_indoors(true)
	_bankline_court.build(exploration.pedestrian_character, city_view_3d.exploration_camera())
	var audience := StadiumAudience.new()
	audience.name = "Spectators"
	_bankline_court.add_child(audience)
	audience.build(stadium_pose, anchor)
	var avatar := (exploration.pedestrian as ExplorePedestrian).visual_node()
	if is_instance_valid(avatar) and avatar.visible:
		_bankline_walker_visual = avatar
		avatar.hide()
	_bankline.open(display_layout, _bankline_court, exploration.touch_controls_enabled(), gamepad, audio)
	return true


func _on_bankline_closed() -> void:
	_bankline = null
	_bankline_anchor = Vector2i(-1, -1)
	_bankline_lot = null
	if is_instance_valid(_bankline_walker_visual): _bankline_walker_visual.show()
	_bankline_walker_visual = null
	if is_instance_valid(_bankline_court):
		city_view_3d.world.remove_child(_bankline_court)
		_bankline_court.queue_free()
		_bankline_court = null
	city_view_3d.set_explore_indoors(false)
	ui_layer.visible = _bankline_chrome_visible
	pop_modal()
	if is_exploring():
		city_view_3d.exploration_camera().make_current()
		explore_hud.show()
		exploration.resume()


func _on_bankline_explore_changed(on: bool) -> void:
	if not on and is_instance_valid(_bankline): _bankline.close()


## True while Help's full-screen terrain sources view is open. Ordinary Help
## stays nonmodal; only this view blocks input and holds the simulation.
func _help_sources_open() -> bool:
	return windows.has("help") and is_instance_valid(windows.help) and (windows.help as HelpWindow).sources_dialog.is_visible_in_tree()


## Hold the simulation while Help's terrain sources view is open.
func sync_help_sources_hold() -> void:
	if _help_sources_open():
		if _sim_process_holds.has(&"help_terrain_sources"): return
		interrupt_map_input()
		acquire_sim_process_hold(&"help_terrain_sources")
	else:
		release_sim_process_hold(&"help_terrain_sources")


func is_input_blocked() -> bool:
	return modal_depth > 0 or _dialog_holds_input()


## Everything that holds input apart from the count of open modals.
func _dialog_holds_input() -> bool:
	return sim.is_mayor_dismissed() or is_casino_open() or _help_sources_open() or _application_suspended or loading_screen.visible or not in_game or title_screen.visible or share_dialog.is_open() or notice_dialog.is_open() \
		or choice_dialog.is_open() or new_city_dialog.is_open() or load_dialog.is_open() or save_dialog.is_open() \
		or files.picker_modal


## True while the January review is the only thing holding the city. Its
## window is an ordinary report: saving, Settings and Help stay available
## beside it, and a dialog opened on top blocks them as usual.
func _review_alone_holds_input() -> bool:
	return _review_open and modal_depth == 1 and not _dialog_holds_input()


## Contact ownership is determined from geometry, not the single emulated
## mouse pointer: every touch beginning on chrome stays with that GUI owner.
func touch_ui_owned(point: Vector2) -> bool:
	if is_input_blocked() or display_layout.blocks_city_touch(): return true
	if not display_layout.logical_rect().has_point(point): return true
	if menu_bar.owns_point(point): return true
	if shell.city_name_button.is_visible_in_tree() and shell.city_name_button.get_global_rect().has_point(point): return true
	for control: Control in [status_bar,toolbar,toolbar.touch_selection,query_panel,getting_started]:
		if control.is_visible_in_tree() and control.get_global_rect().has_point(point): return true
	if is_exploring() and explore_hud.navigation.owns_touch(point): return true
	if mini_map.visible and mini_map.frame_rect().has_point(point): return true
	if street_names != null and street_names.is_active() and street_names.panel.get_global_rect().has_point(point): return true
	return window_manager.owns_point(point)


## Open a modal: interrupts map input and pauses the city on the first one.
func push_modal() -> void:
	sim.finish_pending_day()
	if shell.phone_layout: shell.set_phone_tools_open(false)
	interrupt_map_input()
	if modal_depth == 0 and in_game:
		speed_before_modal = sim.speed
		sim.set_speed(GameClock.Speed.PAUSED)
	modal_depth += 1


## Close a modal; the last one restores `speed_before_modal`.
func pop_modal() -> void:
	if modal_depth <= 0:
		return
	modal_depth -= 1
	if modal_depth == 0 and in_game:
		sim.set_speed(speed_before_modal)


func _on_speed_changed(speed: int) -> void:
	if _application_suspended and speed != GameClock.Speed.PAUSED:
		sim.set_speed(GameClock.Speed.PAUSED)
		return
	sync_status_speed()
	menu_bar.set_checked(&"speed", true, speed)
	# Let the display sleep while the city is paused; keep it awake while time runs.
	sync_keep_screen_on(speed)
	if speed != GameClock.Speed.PAUSED:
		_last_running_speed = speed
	if modal_depth > 0 and speed != GameClock.Speed.PAUSED:
		speed_before_modal = speed


## The footer shows the city paused while Explore holds it; a speed chosen
## meanwhile is kept and takes effect on return to Build.
func sync_status_speed() -> void:
	status_bar.set_city_held(is_exploring())
	status_bar.set_speed(sim.speed)


## Named holds that stop simulation processing until every holder releases.
## Speed and modal pauses are handled separately by the clock.
func acquire_sim_process_hold(owner: StringName) -> void:
	if _sim_process_holds.has(owner): return
	if owner != &"damage_view": sim.finish_pending_day()
	if _sim_process_holds.is_empty(): _sim_process_before_holds = sim.is_processing()
	_sim_process_holds[owner] = true
	sim.set_process(false)


func release_sim_process_hold(owner: StringName) -> void:
	if not _sim_process_holds.has(owner): return
	_sim_process_holds.erase(owner)
	if _sim_process_holds.is_empty(): sim.set_process(_sim_process_before_holds)


## A newly bound city's clock runs once every hold is released, whatever the
## city before it left behind.
func restore_sim_processing() -> void:
	_sim_process_before_holds = true
	if _sim_process_holds.is_empty(): sim.set_process(true)


# ── Time ─────────────────────────────────────────────────────────────────

func _on_day_advanced(_year: int, _month: int, _day: int) -> void:
	recall_flow.sync()
	# Several days can run in one frame; present only the last of them.
	if sim.batching:
		_day_presentation_pending = true
		return
	_present_day()


func _on_days_batch_finished() -> void:
	if not _day_presentation_pending: return
	_day_presentation_pending = false
	_present_day()


func _present_day() -> void:
	# Daily simulation also changes data grids and utility flags without
	# touching geometry. Refresh their cached presentation afterwards.
	city_view_3d.refresh_analytics()
	if not city_view_3d.has_live_refresh():
		city_view_3d.feedback.sync_power()
	status_bar.refresh(sim)
	refresh_toolbar()
	_query_refresh_pending = true


func _on_budget_review_due(_year: int) -> void:
	if sim.is_mayor_dismissed(): return
	_january_autosave = true
	var error := autosave()
	_january_autosave = false
	if error != OK: files.report_autosave_failure(true)
	present_budget_review()


## Open the January budget review; the city stays paused until it closes.
## With automatic budgeting the review settles at once.
func present_budget_review() -> void:
	if sim.stats.auto_budget:
		sim.finish_budget_review()
		return
	push_modal()
	_review_open = true
	var w := window_manager.window("budget")
	(w as BudgetWindow).begin_review()
	window_manager.open("budget")
	if not w.is_connected("closed", _finish_budget_review):
		w.connect("closed", _finish_budget_review, CONNECT_ONE_SHOT)


func _finish_budget_review() -> void:
	_review_open = false
	sim.finish_budget_review()
	pop_modal()
	status_bar.refresh(sim)


func _on_disaster_started(kind: StringName, center: Vector2i) -> void:
	if center.x >= 0 and in_game and not is_exploring():
		follow_disaster = kind in FOLLOWED_DISASTERS
		# A moving disaster may start away from where it is headed: open on it.
		var disasters := sim.get_system(&"disasters") as DisasterSystem
		var live := disasters.emergency_target() if follow_disaster and disasters != null else Vector2i(-1, -1)
		if kind == &"plane_crash" and live.x >= 0 and city_view_3d.feedback != null:
			city_view_3d.feedback.begin_crash_plane(Vector2(live), center)
		city_view_3d.set_center_cell(live if live.x >= 0 else center)
	refresh_toolbar()
	if in_game and stage == Stage.PLAY:
		toolbar.reveal_emergency()


## Keep a moving disaster in view until it is gone or the player pans away.
func _follow_disaster_camera(delta: float) -> void:
	if not follow_disaster:
		return
	if is_exploring() or stage != Stage.PLAY:
		return
	var point := city_view_3d.feedback.moving_incident_point() if city_view_3d.feedback != null else Vector3.INF
	if point.is_finite():
		city_view_3d.follow_point(point, CityDisasterVisual3D.motion_frame_delta(delta))
		return
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	if disasters == null or not disasters.is_emergency():
		follow_disaster = false


func _on_player_moved_camera() -> void:
	follow_disaster = false


# ── Input blocking ───────────────────────────────────────────────────────

func is_camera_input_blocked() -> bool:
	return is_input_blocked() or (display_layout != null and display_layout.blocks_city_keyboard())


func is_touch_camera_input_blocked() -> bool:
	return is_input_blocked() or (display_layout != null and display_layout.blocks_city_touch())


func is_explore_input_blocked() -> bool:
	if is_instance_valid(exploration) and exploration.touch_controls_enabled():
		return is_touch_camera_input_blocked()
	return is_camera_input_blocked()


## True while the player is walking, driving or flying in Explore.
func is_exploring() -> bool:
	return is_instance_valid(exploration) and exploration.is_active()


func is_minimap_input_blocked() -> bool:
	return is_exploring() or is_input_blocked()


## Enable Street Names and Explore in a founded city outside Explore;
## Explore also stays off while streets are being named. The clock, reports,
## disasters and secret codes wait for founding, so their items are greyed
## out instead of accepting a choice that cannot apply yet.
func refresh_street_menus() -> void:
	var naming := street_names != null and street_names.is_active()
	var founded := in_game and stage == Stage.PLAY
	menu_bar.set_enabled(&"street_names",founded and not is_exploring())
	menu_bar.set_enabled(&"vegetation",in_game and not is_exploring())
	menu_bar.set_enabled(&"explore",founded and not is_exploring() and not naming)
	menu_bar.set_enabled(&"explore_vr",founded)
	for speed: int in GameClock.Speed.values(): menu_bar.set_enabled(&"speed",founded,speed)
	for window_name: String in GameMenuBar.WINDOW_NAMES: menu_bar.set_enabled(&"window",founded,window_name)
	for kind: StringName in DisasterParams.KINDS: menu_bar.set_enabled(&"disaster",founded,kind)
	menu_bar.set_enabled(&"cheats",founded)


# ── 3D view feedback ─────────────────────────────────────────────────────

func _on_3d_view_changed() -> void:
	presentation.refresh_query_pointer_hover()
	if is_exploring() or city_view_3d.city == null:
		return
	prefs.defer("size_3d", city_view_3d.camera_size)
	prefs.defer("rotation_3d", city_view_3d.quarter_turn)
	prefs.defer("center_3d", city_view_3d.center)
	if city_view_3d.active:
		menu_bar.set_checked(&"zoom", true, city_view_3d.zoom_level())
		mini_map.generate_image()
		sync_3d_cursor()


## The inspector owns selection; transient pointer feedback has its own lifetime.
func sync_query_feedback() -> void:
	if city_view_3d == null or city_view_3d.query_feedback == null: return
	var selected := query_panel.tile if query_panel != null and query_panel.is_open() else Vector2i(-1, -1)
	if is_exploring() or not city_view_3d.active:
		city_view_3d.query_feedback.clear()
		return
	city_view_3d.query_feedback.show_tiles(sim.city,_query_hover,selected,city_view_3d.geometry_revision())


## Show the construction preview and its caption in the 3D view.
func sync_3d_cursor() -> void:
	if city_view_3d == null or cursor_caption_3d == null:
		return
	var preview := presentation.preview
	if is_exploring() or not city_view_3d.active or not preview.is_showing() or is_input_blocked():
		city_view_3d.clear_cursor()
		cursor_caption_3d.hide()
		return
	city_view_3d.show_cells(preview.tiles, preview.ok)
	cursor_caption_3d.text = preview.caption
	cursor_caption_3d.modulate = CursorPreviewState.CAPTION_OK if preview.ok else CursorPreviewState.CAPTION_BLOCKED
	# A finger covers what is beside it: its caption stands clear above it, on
	# a face of its own. A mouse pointer keeps the caption at its corner.
	var finger := presentation.touch_drag_point()
	var touch := finger.is_finite()
	if touch != cursor_caption_3d.has_theme_stylebox_override("normal"):
		if touch: cursor_caption_3d.add_theme_stylebox_override("normal", UITheme.caption_stylebox())
		else: cursor_caption_3d.remove_theme_stylebox_override("normal")
	var last: Vector2i = preview.tiles.back()
	var point := city_view_3d.project_cell(last) if sim.city.in_bounds(last.x, last.y) else get_viewport().get_mouse_position()
	var bounds := display_layout.logical_rect()
	var width := minf(520.0, bounds.size.x - 16.0)
	var natural := cursor_caption_3d.get_theme_font("font").get_string_size(preview.caption, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_SMALL).x
	cursor_caption_3d.size = Vector2(minf(width, natural + 8.0 + cursor_caption_3d.get_theme_stylebox("normal").get_minimum_size().x), 0)
	cursor_caption_3d.size.y = minf(bounds.size.y - 16.0, cursor_caption_3d.get_minimum_size().y)
	var caption_rect := DisplayLayout.clamp_caption_rect(Rect2(point + Vector2(14, 20), cursor_caption_3d.size), bounds)
	if touch:
		var city_top := menu_bar.get_global_rect().end.y if menu_bar.is_visible_in_tree() else bounds.position.y
		caption_rect = DisplayLayout.touch_caption_rect(finger, cursor_caption_3d.size, bounds.grow_side(SIDE_TOP, minf(0.0, bounds.position.y - city_top)))
	cursor_caption_3d.position = caption_rect.position
	cursor_caption_3d.visible = not preview.caption.is_empty()


func _process(delta: float) -> void:
	if is_instance_valid(_bankline) and (not StadiumAccess.exists(sim.city, _bankline_anchor)
			or not is_instance_valid(_bankline_lot) or _bankline_lot.get_parent() != city_view_3d.buildings):
		_bankline.close()
	recall_flow.sync()
	if loading_screen != null and loading_screen.visible:
		# Revocation must advance during presented-frame waits; periodic
		# checkpoint time and all ordinary host work remain paused below.
		if cloud_saves != null: cloud_saves.coordinator.advance(Time.get_ticks_msec())
		return
	var day_in_progress := sim.day_in_progress()
	if not day_in_progress:
		if cloud_saves != null: cloud_saves.tick(delta)
		files.resume_waiting_quit()
		files.advance_autosave()
	if message_seconds_left > 0.0:
		message_seconds_left = maxf(0.0, message_seconds_left - maxf(delta, 0.0))
		if message_seconds_left == 0.0:
			status_bar.set_message(CitySession.editing_message(sim.city.name if sim.city != null else "") if stage == Stage.EDITING else ("Underground · pipes and subway" if presentation.is_underground() else ""))
	if _query_refresh_pending and not day_in_progress:
		_query_refresh_pending = false
		if query_panel.is_open(): query_panel.refresh(sim.city, sim)
	prefs.advance(delta)
	if city_view_3d == null or not city_view_3d.active:
		return
	if is_exploring() or is_input_blocked() or (not presentation.has_query_touch() and get_viewport().gui_get_hovered_control() != null):
		_query_hover = Vector2i(-1, -1)
		_query_hover_suppressed = true
		city_view_3d.clear_cursor()
		cursor_caption_3d.hide()
	else:
		if _query_hover_suppressed:
			_query_hover_suppressed = false
			presentation.refresh_query_pointer_hover()
		sync_3d_cursor()
	sync_query_feedback()
	var agriculture := sim.get_system(&"agriculture") as AgricultureSystem
	var player_world := Vector3.INF
	if is_exploring() and is_instance_valid(exploration.occupied): player_world = exploration.occupied.global_position
	if not day_in_progress:
		presentation.sync_livestock(delta,agriculture,livestock_paused(),player_world)
	presentation.sync_zoo(delta,livestock_paused(),player_world)
	# Explore holds the city, so its records (crews, aircraft, incidents) stay
	# where the last simulated day left them while Explore's own traffic moves
	# on Explore's clock.
	# A geometry refresh holds city writes. Its already-published incidents
	# still move while the roads and buildings are being rebuilt.
	var damage_view_only := _sim_process_before_holds and _sim_process_holds.size() == 1 and _sim_process_holds.has(&"damage_view")
	var city_held := sim.speed == GameClock.Speed.PAUSED or sim.budget_review_pending \
		or (not sim.is_processing() and not damage_view_only) or is_exploring()
	presentation.sync_actors(delta, entity_records.gather(), sim.get_system(&"transport"),
		city_held, bool(preferences.get("vehicles", true)),
		sim.seconds_per_day(), livestock_paused() if is_exploring() else city_held,
		GameClock.seconds_per_day(sim.speed, true), day_in_progress or city_view_3d.has_live_refresh())
	_follow_disaster_camera(delta)


## Write the preferences to their file.
func save_preferences() -> void:
	ViewPreferences.write(preferences, preferences_path)


func _exit_tree() -> void:
	if cloud_saves != null: cloud_saves.shutdown()
	if get_viewport().gui_focus_changed.is_connected(_on_gui_focus_changed): get_viewport().gui_focus_changed.disconnect(_on_gui_focus_changed)
	if get_window().close_requested.is_connected(files.quit_game): get_window().close_requested.disconnect(files.quit_game)
	get_tree().auto_accept_quit = _previous_auto_accept_quit
	explore_switch.dispose()
	prefs.flush()

## Outdoor dialogue uses the same host pause and input boundary as other modals.
func open_mod_dialogue(data: Dictionary) -> bool:
	if not is_exploring() or is_input_blocked(): return false
	if _mod_dialogue == null:
		_mod_dialogue = ConstructionChoiceDialog.new()
		_mod_dialogue.name = "ExploreDialogue"
		modal_layer.add_child(_mod_dialogue)
		_mod_dialogue.chosen.connect(func(key: StringName) -> void:
			if exploration.mod_service != null: exploration.mod_service.api.interactions.choose(String(key)))
		_mod_dialogue.cancelled.connect(func() -> void:
			if exploration.mod_service != null: exploration.mod_service.api.interactions.choose(""))
	push_modal()
	_mod_dialogue.open(String(data.speaker),String(data.text),data.choices,0,"Choose","Close")
	_mod_dialogue.price_label.hide()
	for i in _mod_dialogue.option_buttons.size(): _mod_dialogue.option_buttons[i].text = String(data.choices[i].label)
	_mod_dialogue.panel.custom_minimum_size.x = 0
	_mod_dialogue.panel.size.x = minf(400,get_viewport().get_visible_rect().size.x-16)
	exploration.suspend()
	return true

func close_mod_dialogue() -> void:
	if _mod_dialogue == null: return
	_mod_dialogue.hide()
	pop_modal()
	exploration.resume_if_unblocked()


func open_explore_mods() -> void:
	if not explore_hud.mods_available(): return
	if is_exploring(): exploration._suspend(true)
	window_manager.open("explore_mods")

func _mods_changed() -> void:
	exploration.mod_packs = mod_registry.active_packs()
	if exploration.mod_service != null: exploration.mod_service.configure_packs(exploration.mod_packs)
	prefs.set_value("explore_enabled_mods",mod_registry.enabled_ids())


## The VR headset link for this city, created on first use with the minimap
## marker that shows where the headset explores.
func companion_host() -> CompanionLinkHost:
	if not is_instance_valid(companion_link):
		companion_link = CompanionLinkHost.new()
		companion_link.name = "CompanionLink"
		add_child(companion_link)
		companion_link.join_requested.connect(_on_vr_join_requested)
		companion_link.join_request_ended.connect(_on_vr_join_request_ended)
		companion_marker = CompanionExplorerMarker.new()
		companion_marker.name = "CompanionExplorerMarker"
		companion_marker.view = city_view_3d
		companion_marker.link = companion_link
		add_child(companion_marker)
	return companion_link


const VR_REQUEST_TITLE := "Headset Wants to Join"


## A headset asks to join while the Explore in VR window is closed: ask here.
func _on_vr_join_requested(info: Dictionary) -> void:
	var panel := window_manager.windows.get("vr_host") as VrHostPanel
	if panel != null and panel.visible: return
	var id := int(info.get("id", 0))
	notices.queue(VR_REQUEST_TITLE, VrHostPanel.request_text(info),
		[["Allow", &"allow"], ["Deny", &"deny"]], _answer_vr_join_notice.bind(id), false, "", true)


## Answer the request the notice asked about, if it is still the one waiting.
func _answer_vr_join_notice(choice: StringName, id: int) -> void:
	if is_instance_valid(companion_link) and int(companion_link.pending_request().get("id", -1)) == id:
		companion_link.answer_join_request(choice == &"allow")


## The request was answered elsewhere, timed out or withdrawn: drop its notice.
func _on_vr_join_request_ended() -> void:
	notices.remove_queued(VR_REQUEST_TITLE)
	if notice_dialog.is_open() and notice_dialog.title_label.text == VR_REQUEST_TITLE:
		notice_dialog.dismiss(&"deny")


## View → Explore in VR…: the panel that hosts this city for a headset.
func open_vr_host_panel() -> VrHostPanel:
	if not CompanionLinkHost.supported(): return null
	if stage != Stage.PLAY:
		show_message("Found the city first, then explore it in VR.")
		return null
	var link := companion_host()
	var panel := window_manager.open("vr_host") as VrHostPanel
	if panel != null: panel.bind_link(link, self)
	return panel


## Explore owns an active world clock even while construction is paused.
func livestock_paused() -> bool:
	if is_exploring():
		return exploration.is_suspended() or is_explore_input_blocked() or is_casino_open()
	return sim.speed == GameClock.Speed.PAUSED or is_input_blocked()
