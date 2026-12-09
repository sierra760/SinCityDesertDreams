# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Report and settings windows: each is created on first use, kept for reuse
## and stacked in the order it was opened.
class_name WindowManager
extends RefCounted

const SCRIPTS := {
	"advisors": preload("res://scripts/ui/advisors_window.gd"),
	"budget": preload("res://scripts/ui/budget_window.gd"),
	"tourism": preload("res://scripts/ui/tourism_window.gd"),
	"city_maps": preload("res://scripts/ui/city_maps_window.gd"),
	"graphs": preload("res://scripts/ui/graphs_window.gd"),
	"help": preload("res://scripts/ui/help_window.gd"),
	"industries": preload("res://scripts/ui/industries_window.gd"),
	"privacy": preload("res://scripts/ui/privacy_window.gd"),
	"license": preload("res://scripts/ui/license_window.gd"),
	"neighbors": preload("res://scripts/ui/neighbors_window.gd"),
	"newspaper": preload("res://scripts/ui/newspaper_window.gd"),
	"explore_mods": preload("res://scripts/ui/explore_mods_panel.gd"),
	"options": preload("res://scripts/ui/options_window.gd"),
	"ordinances": preload("res://scripts/ui/ordinances_window.gd"),
	"population": preload("res://scripts/ui/population_window.gd"),
	"vegetation": preload("res://scripts/ui/vegetation_window.gd"),
	"vr_host": preload("res://scripts/ui/vr_host_panel.gd"),
}
## Windows that can open before the city is founded.
const EDITING_WINDOWS: Array[String] = ["options", "help", "license", "privacy", "explore_mods", "vegetation"]

## name -> window, created on first use.
var windows: Dictionary = {}
## Open windows, front-most last.
var open_windows: Array[Control] = []
var _host: GameHost
var _bounds_pending := false


func _init(host: GameHost) -> void:
	_host = host


## Show a window and bring it to the front. Returns null, with a status
## message, when the window does not exist or cannot open yet.
func open(window_name: String) -> Control:
	if window_name == "explore_mods" and not _host.explore_hud.mods_available(): return null
	if _host.is_exploring(): _host.exploration.suspend()
	if _host.stage == GameHost.Stage.EDITING and not EDITING_WINDOWS.has(window_name):
		_host.show_message("%s opens once the city is founded." % String(GameMenuBar.WINDOW_TITLES.get(window_name, window_name.replace("_", " ").capitalize())))
		return null
	var w := window(window_name)
	if w == null:
		_host.status_bar.set_message("The %s window is not available." % window_name.replace("_", " "))
		return null
	if w is ExploreModsPanel:
		_host.mod_registry.service = _host.exploration.mod_service
		w.progress = _host.mod_progress
		w.bind(_host.mod_registry,_host.exploration.mod_service)
	elif w.has_method("bind"):
		w.call("bind", _host.sim)
	if w is OptionsWindow:
		_host.prefs.refresh_options_window(_host.display_layout.metrics)
		(w as OptionsWindow).mods_button.visible = _host.explore_hud.mods_available() if is_instance_valid(_host.explore_hud) else ExploreLuaBridge.supported_platform()
	# Every window refreshes itself in open() (and bind() above already did
	# once); a third refresh here only doubled the cost of opening a report.
	w.call("open")
	_place(w)
	open_windows.erase(w)
	open_windows.append(w)
	var layer := _host.modal_layer if w is ExploreModsPanel else (_host.ui_layer if _host.in_game else _host.modal_layer)
	if w.get_parent() != layer: w.reparent(layer)
	_place(w)
	layer.move_child(w, layer.get_child_count() - 1)
	_fit_window_bounds(w)
	UIFactory.contain_window_focus(w)
	return w


## The named window, created and connected on first use; null for an
## unknown name.
func window(window_name: String) -> Control:
	if windows.has(window_name):
		return windows[window_name]
	if not SCRIPTS.has(window_name):
		return null
	var w: Control = SCRIPTS[window_name].new()
	w.set_meta("nonmodal_window", true)
	w.visible = false
	_host.ui_layer.add_child(w)
	if windows.is_empty():
		var viewport := _host.get_viewport()
		viewport.gui_focus_changed.connect(_on_gui_focus_changed)
		_host.tree_exiting.connect(func() -> void: viewport.gui_focus_changed.disconnect(_on_gui_focus_changed))
		_host.display_layout.metrics_changed.connect(func(_metrics: Dictionary) -> void: _schedule_window_bounds())
		_host.menu_bar.item_rect_changed.connect(_schedule_window_bounds)
		_host.menu_bar.visibility_changed.connect(_schedule_window_bounds)
	_place(w)
	w.connect("closed", _on_window_closed.bind(w))
	if w.has_signal("report_requested"):
		w.connect("report_requested", _open_report)
	if w is OptionsWindow:
		(w as OptionsWindow).option_changed.connect(_host.prefs.set_option)
		(w as OptionsWindow).mods_requested.connect(func() -> void:
			w.close()
			_host.open_explore_mods())
	elif w is OrdinancesWindow:
		(w as OrdinancesWindow).ordinance_changed.connect(func(_key: StringName, _on: bool) -> void: _host.refresh_toolbar())
	elif w is CityMapsWindow:
		(w as CityMapsWindow).bind_presentation(_host.presentation)
	elif w is VegetationWindow:
		(w as VegetationWindow).vegetation_changed.connect(_host.vegetation_changed)
	elif w is HelpWindow:
		(w as HelpWindow).privacy_requested.connect(func() -> void: open("privacy"))
		(w as HelpWindow).sources_dialog.visibility_changed.connect(_host.sync_help_sources_hold)
	_host.shell.register_chrome(w)
	_host.shell.apply_popups(w)
	windows[window_name] = w
	# Registering chrome reapplies the display bounds to existing panels.
	_schedule_window_bounds()
	return w


## True when a host shows `w`. The host then decides what Escape closes, front
## to back (a dialog, Help or Settings before the report behind it), so the
## window leaves the key to it. A window shown on its own answers Escape itself.
static func host_owns_escape(w: Control) -> bool:
	return bool(w.get_meta("nonmodal_window", false))


## Report links reuse existing windows and preserve Budget's annual-review hold.
func _open_report(window_name: String, page: String) -> void:
	var target := open(window_name)
	if target == null: return
	if target.has_method("select_page") and not page.is_empty(): target.call("select_page", page)
	if target is OrdinancesWindow and not page.is_empty(): target.call("select_group", page)


func _schedule_window_bounds() -> void:
	if _bounds_pending: return
	_bounds_pending = true
	_fit_all_window_bounds.call_deferred()

func _fit_all_window_bounds() -> void:
	_bounds_pending = false
	for w: Control in windows.values():
		if is_instance_valid(w): _fit_window_bounds(w)

## The menu rule draws over windows on the city UI layer. Keep those panels,
## including dialogs nested in Help, in the usable area below the menu.
func _fit_window_bounds(w: Control) -> void:
	var bounds := _host.display_layout.logical_rect()
	if w.get_parent() == _host.ui_layer and _host.menu_bar.is_visible_in_tree():
		var top := maxf(bounds.position.y, _host.menu_bar.get_global_rect().end.y)
		bounds = Rect2(Vector2(bounds.position.x, top), Vector2(bounds.size.x, maxf(0.0, bounds.end.y - top)))
	for panel: PanelContainer in w.find_children("*", "PanelContainer", true, false):
		if panel is UIFactory.ResponsivePanel:
			panel.set_meta("display_usable_rect", bounds)
			panel._schedule_fit()


## Give a window the whole layer when it asked for full-rect anchors (its
## own centred panel then lands mid-screen), or centre it when it has no
## anchors of its own. Windows that placed themselves explicitly are left alone.
static func _place(w: Control) -> void:
	if w.anchor_right >= 1.0 and w.anchor_bottom >= 1.0 and w.anchor_left <= 0.0 and w.anchor_top <= 0.0:
		w.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	elif w.anchor_left == 0.0 and w.anchor_top == 0.0 and w.anchor_right == 0.0 and w.anchor_bottom == 0.0 \
			and w.offset_left == 0.0 and w.offset_top == 0.0:
		w.size = w.get_combined_minimum_size()
		w.set_anchors_and_offsets_preset(Control.PRESET_CENTER)


func _on_window_closed(w: Control) -> void:
	open_windows.erase(w)
	_host.prefs.flush()
	if _host.title_screen.visible and open_windows.is_empty() and _host.get_viewport().gui_get_focus_owner() == null:
		_host.title_screen.new_button.grab_focus()


## Clicking an exposed control in an older report selects that window for
## subsequent keyboard navigation, just as opening it from the menu does.
func _on_gui_focus_changed(control: Control) -> void:
	# The annual Budget review also holds modal_depth, but its reports remain
	# interactive. Actual dialogs retain priority through their focus guard.
	if control == null or _host.loading_screen.visible: return
	for w: Control in open_windows:
		if not w.is_visible_in_tree() or not w.is_ancestor_of(control): continue
		if w != front():
			open_windows.erase(w)
			open_windows.append(w)
			w.get_parent().move_child(w, w.get_parent().get_child_count() - 1)
			UIFactory.contain_window_focus(w)
		return


func close_all() -> void:
	for w: Control in open_windows.duplicate():
		w.call("close")
	open_windows.clear()


func is_open(window_name: String) -> bool:
	return windows.has(window_name) and open_windows.has(windows[window_name])


## The front-most open window, or null.
func front() -> Control:
	return open_windows.back() if not open_windows.is_empty() else null


## The on-screen rectangle of a window's visible panel. Windows that ask for
## the whole layer are transparent roots that ignore the pointer; their framed
## panel is what the player sees and touches.
static func panel_rect(w: Control) -> Rect2:
	if w.mouse_filter != Control.MOUSE_FILTER_IGNORE: return w.get_global_rect()
	var panel := w.get("_root") as Control
	if panel != null and panel.is_visible_in_tree(): return panel.get_global_rect()
	var rect := Rect2()
	for child in w.get_children():
		var control := child as Control
		if control == null or not control.is_visible_in_tree() or control.mouse_filter == Control.MOUSE_FILTER_IGNORE: continue
		rect = control.get_global_rect() if rect.size == Vector2.ZERO else rect.merge(control.get_global_rect())
	return rect


## True when a point lies on the visible panel of an open window.
func owns_point(point: Vector2) -> bool:
	for w: Control in open_windows:
		if w.is_visible_in_tree() and panel_rect(w).has_point(point): return true
	return false


## Point every created window at the simulation of a newly bound city.
func bind_all(sim: Simulation) -> void:
	for w: Control in windows.values():
		if w is ExploreModsPanel:
			w.progress = _host.mod_progress
			w.bind(_host.mod_registry,null)
		elif w.has_method("bind"):
			w.call("bind", sim)


## Redraw the open windows after a change they were not told about.
func refresh_open() -> void:
	for w: Control in open_windows:
		if w.has_method("refresh"): w.call("refresh")
