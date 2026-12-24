# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Places city chrome inside the display’s safe bounds, shows it with the
## city and runs the phone Tools drawer.
class_name GameShellLayout
extends Node

## True when the display is classified as a phone (see `DisplayLayout.is_phone`).
var phone_layout := false
## Whether the phone Tools drawer is showing.
var phone_tools_open := false
## Platforms with an on-screen city name use the button to open Rename City.
var city_name_button: Button
var _host: GameHost
var _pending := false
var _rename_in_menu := false


func _init(host: GameHost) -> void:
	_host = host
	name = "ShellLayout"


## Create the menu bar, toolbar, footer, cursor caption and inspector on
## `layer`. The host connects their signals.
func build_chrome(layer: CanvasLayer) -> void:
	var menu_bar := GameMenuBar.new()
	_host.menu_bar = menu_bar
	menu_bar.set_quit_closes_city(not _host.can_quit_application())
	menu_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	menu_bar.offset_bottom = GameMenuBar.BAR_HEIGHT
	layer.add_child(menu_bar)
	menu_bar.minimum_size_changed.connect(schedule)
	city_name_button = UIFactory.make_button("", "Rename city")
	city_name_button.name = "CityName"
	city_name_button.clip_text = true
	city_name_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	city_name_button.pressed.connect(_host.session.prompt_rename)
	city_name_button.hide()
	layer.add_child(city_name_button)
	var toolbar := Toolbar.new()
	_host.toolbar = toolbar
	toolbar.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	toolbar.offset_top = GameMenuBar.BAR_HEIGHT
	toolbar.offset_right = Toolbar.WIDTH
	toolbar.offset_bottom = -StatusBar.BAR_HEIGHT
	layer.add_child(toolbar)
	menu_bar.set_shown(&"city_found", false)
	var status_bar := StatusBar.new()
	_host.status_bar = status_bar
	status_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	status_bar.offset_top = -StatusBar.BAR_HEIGHT
	layer.add_child(status_bar)
	var caption := Label.new()
	_host.cursor_caption_3d = caption
	caption.name = "CursorCaption3D"
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caption.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	caption.add_theme_color_override("font_shadow_color", Color.BLACK)
	caption.add_theme_constant_override("shadow_offset_x", 1)
	caption.add_theme_constant_override("shadow_offset_y", 1)
	caption.hide()
	layer.add_child(caption)
	var query_panel := QueryPanel.new()
	_host.query_panel = query_panel
	query_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	query_panel.offset_left = -(QueryPanel.PANEL_WIDTH + 8)
	query_panel.offset_right = -8
	query_panel.offset_top = GameMenuBar.BAR_HEIGHT + 8
	query_panel.offset_bottom = GameMenuBar.BAR_HEIGHT + 8
	layer.add_child(query_panel)
	query_panel.rows.minimum_size_changed.connect(schedule)
	query_panel.report_requested.connect(func(window_name: String, page: String) -> void: _host.window_manager._open_report(window_name, page))


## Reflow the chrome for new display metrics (size, scale, safe area or
## keyboard) and remember the window settings they carry.
func apply_metrics(metrics: Dictionary) -> void:
	if is_instance_valid(_host.presentation): _host.cancel_map_gesture()
	if _host.is_exploring(): _host.exploration.suspend()
	if _host.toolbar == null or metrics.is_empty():
		return
	var bounds: Rect2 = metrics["logical_rect"]
	phone_layout = DisplayLayout.is_phone(metrics)
	phone_tools_open = false
	_rename_in_menu = metrics.get("platform_name", "") == "iOS"
	_host.menu_bar.set_shown(&"city_rename", _rename_in_menu)
	_host.menu_bar.set_phone_layout(phone_layout)
	_host.toolbar.set_touch_layout(bool(metrics.get("mobile", false)) or MobilePlatform.uses_touch())
	for control: Control in _host.menu_bar.phone_controls():
		# A rotation can move a Menu button without resizing it. Re-measure
		# after its container settles, rather than using the old position.
		if not control.item_rect_changed.is_connected(schedule): control.item_rect_changed.connect(schedule)
	_host.status_bar.set_device_layout(phone_layout,bool(metrics["mobile"]))
	if _host.status_bar.touch_speed != null:
		_host.display_layout.register_popup(_host.status_bar.touch_speed.get_popup())
	update_phone_tools()
	_host.title_screen.apply_layout(bounds)
	_host.toolbar.apply_layout(bool(metrics["compact"]))
	_host.toolbar.offset_right = _host.toolbar.custom_minimum_size.x
	var full: Rect2 = metrics["full_logical_rect"]
	var short_phone := phone_layout and full.size.x > full.size.y
	_host.new_city_dialog.apply_layout(bool(metrics["compact"]), short_phone)
	_host.load_dialog.set_short_phone(short_phone)
	_host.status_bar.apply_layout(bounds.size.x)
	update_minimap_visibility()
	schedule()
	var display := _host.display_layout
	_host.prefs.defer("ui_scale", display.ui_scale)
	_host.prefs.defer("fullscreen", display.fullscreen)
	_host.prefs.defer("windowed_size", display.windowed_size)
	_host.prefs.defer("maximized", display.maximized)
	_host.prefs.refresh_options_window(metrics)
	apply_popups(_host.menu_bar)
	_host.sync_3d_cursor()


## Measure the chrome once its sizes have settled, at the end of the frame.
func schedule() -> void:
	if _pending:
		return
	_pending = true
	_measure.call_deferred()


func _measure() -> void:
	_pending = false
	if not is_inside_tree() or not is_instance_valid(_host) or not _host.is_inside_tree():
		return
	var menu_bar := _host.menu_bar
	var status_bar := _host.status_bar
	var toolbar := _host.toolbar
	var query_panel := _host.query_panel
	var metrics := _host.display_layout.metrics
	var bounds := _host.display_layout.logical_rect()
	var full: Rect2 = metrics.get("full_logical_rect",bounds)
	var mobile_explore := bool(metrics.get("mobile",false)) and _host.is_exploring()
	var map_open := mobile_explore and _host.explore_hud.navigation.expanded
	var immersive := mobile_explore and (map_open or not _host.exploration.is_suspended())
	# A paused phone Explore keeps the floating city Menu (save, speed,
	# reports) but not the footer: the pause panel, map and Explore settings
	# need that height far more on a landscape phone. Build restores it.
	var phone_explore := phone_layout and _host.is_exploring()
	menu_bar.visible = not immersive
	status_bar.visible = _host.in_game and not phone_explore and not immersive
	var menu_rect := menu_bar.apply_display_layout(metrics)
	menu_bar.offset_left = menu_rect.position.x
	menu_bar.offset_right = menu_rect.end.x-full.size.x
	menu_bar.offset_top = menu_rect.position.y
	menu_bar.offset_bottom = menu_rect.end.y
	var menu_inset := maxf(0.0,menu_rect.end.y-bounds.position.y)
	var top_inset := _place_top_controls(bounds,menu_rect,immersive,map_open)
	menu_inset = maxf(menu_inset,top_inset)
	var bottom_inset := 0.0 if not status_bar.visible else status_bar.size.y
	status_bar.offset_left = bounds.position.x
	status_bar.offset_right = bounds.end.x - full.size.x
	status_bar.apply_phone_height_limit(maxf(109.0,bounds.size.y-menu_inset-200.0))
	# Anchored size includes the previous safe/keyboard inset. Always measure
	# content so dismissing a keyboard or wrapped row restores natural height.
	var footer_height := maxf(StatusBar.BAR_HEIGHT,status_bar.get_combined_minimum_size().y)
	status_bar.offset_top = bounds.end.y - full.size.y - footer_height
	status_bar.offset_bottom = bounds.end.y - full.size.y
	# The footer's face reaches the mobile display edge; its text, buttons and
	# hit rectangle keep the safe/keyboard bounds used by the rest of the UI.
	var footer_edge_fill := Vector3.ZERO
	if bool(metrics.get("mobile",false)):
		var keyboard := float(metrics.get("keyboard_height_px",0)) / float(metrics.get("scale",1.0))
		footer_edge_fill = Vector3(bounds.position.x-full.position.x,full.end.x-bounds.end.x,maxf(0.0,full.end.y-keyboard-bounds.end.y))
	status_bar.set_bottom_edge_fill(footer_edge_fill)
	toolbar.offset_left = bounds.position.x
	toolbar.offset_right = bounds.position.x + toolbar.custom_minimum_size.x
	toolbar.offset_top = bounds.position.y + menu_inset
	toolbar.offset_bottom = bounds.end.y - full.size.y - status_bar.size.y
	if is_instance_valid(_host.explore_hud):
		_host.explore_hud.city_name_height = GameMenuBar.BAR_HEIGHT+8.0 if phone_layout and immersive and city_name_button.visible else 0.0
		_host.explore_hud.set_chrome_insets(top_inset,bottom_inset)
	update_explore_camera_chrome()
	_host.mini_map.apply_layout(bounds, menu_inset, status_bar.size.y, toolbar.size.x if toolbar.visible else 0.0)
	if _host.city_view_3d != null and _host.city_view_3d.underground_legend != null:
		var legend := _host.city_view_3d.underground_legend
		var left := toolbar.custom_minimum_size.x if toolbar.visible else 0.0
		var width := minf(340.0,maxf(44.0,bounds.size.x-left-16.0))
		legend.custom_minimum_size = Vector2(width,0)
		legend.size = Vector2(width,0)
		legend.position = bounds.position + Vector2(left+8,menu_inset+8)
		_host.city_view_3d.overlay_legend.map_limit = bounds.end - Vector2(8,status_bar.size.y + 60.0)
	query_panel.offset_right = bounds.end.x - full.size.x - 8
	query_panel.set_meta("display_usable_rect",bounds)
	var compact_inspector := phone_layout and bounds.size.x >= 560 and bounds.size.y < 500
	query_panel.set_compact_header(compact_inspector)
	query_panel.offset_left = query_panel.offset_right - minf(640 if compact_inspector else QueryPanel.PANEL_WIDTH,maxf(44,bounds.size.x - 16))
	query_panel.offset_top = bounds.position.y + menu_inset + 8
	# The inspector is as tall as its rows, so no half row shows above its
	# buttons; it scrolls only when they need more than the room above the footer.
	var natural := query_panel.content_height()
	query_panel.offset_bottom = minf(bounds.end.y - status_bar.size.y - 8, query_panel.offset_top + ceilf(natural))
	_host.presentation.refresh_query_pointer_hover()
	if _host.street_names != null: _host.street_names.refresh_layout()


## Refresh only the identity and its layout; no city geometry needs rebuilding.
func refresh_city_name() -> void:
	var city := _host.sim.city
	city_name_button.text = city.name if city != null else ""
	city_name_button.tooltip_text = "%s — tap to rename city" % city_name_button.text
	schedule()


## Fit the active tool and any visible name button between the menu controls.
## Return the space reserved above the city controls and report windows.
func _place_top_controls(bounds: Rect2, menu_rect: Rect2, immersive: bool, map_open: bool) -> float:
	city_name_button.visible = _host.in_game and not _host.title_screen.visible and not map_open and not _rename_in_menu
	var inset := 0.0 if immersive else maxf(0.0,menu_rect.end.y-bounds.position.y)
	var selection := _host.toolbar.touch_selection
	var floating_tool := phone_layout and selection.is_visible_in_tree() and selection.get_parent() == _host.ui_layer
	if not city_name_button.visible and not floating_tool: return inset
	var margin := 8.0
	var width := 0.0
	if city_name_button.visible:
		var font := city_name_button.get_theme_font("font")
		var text_width := font.get_string_size(city_name_button.text,HORIZONTAL_ALIGNMENT_LEFT,-1,UITheme.FONT_BODY).x
		width = minf(clampf(text_width+32.0,120.0,280.0),maxf(44.0,bounds.size.x-margin*2))
	if immersive:
		# Beside Explore's Map/Menu, above only its walking summary. Keep the
		# full safe area for the thumb controls and expanded map.
		if phone_layout:
			city_name_button.position = bounds.position+Vector2(margin,margin)
			city_name_button.size = Vector2(minf(width,maxf(44.0,bounds.size.x-172.0)),GameMenuBar.BAR_HEIGHT)
		else:
			# On tablets with a name button, keep it above the live
			# map, leaving the 330-point actor card at the opposite edge.
			var menu_width := _host.explore_hud.touch_controls.control_rect(&"menu").size.x
			var right := bounds.end.x - menu_width - 2.0 * margin
			width = clampf(right - bounds.position.x - 330.0 - 2.0 * margin, 44.0, width)
			city_name_button.position = Vector2(right-width,bounds.position.y+margin)
			city_name_button.size = Vector2(width,GameMenuBar.BAR_HEIGHT)
		return 0.0
	var row_left := bounds.position.x+_host.menu_bar.get_minimum_size().x+margin
	var row_right := bounds.end.x-margin
	var row_y := menu_rect.position.y
	var tool_width := 0.0
	if floating_tool:
		var label := _host.toolbar.touch_tool_name
		var name_width := label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_BODY).x
		tool_width = clampf(name_width + _host.toolbar.done_button.get_combined_minimum_size().x + 24, 96, 220)
	var fits := not phone_layout and row_right-row_left >= minf(width,120.0)
	var name_space := 84.0 + margin if city_name_button.visible else 0.0
	if phone_layout and not immersive:
		var controls := _host.menu_bar.phone_controls().filter(func(c: Control) -> bool: return c.is_visible_in_tree())
		if not controls.is_empty():
			row_left = (controls[controls.size()-2] as Control).get_global_rect().end.x+margin if controls.size() >= 2 else bounds.position.x+margin
			row_right = (controls.back() as Control).get_global_rect().position.x-margin
			row_y = (controls.back() as Control).get_global_rect().position.y
			var room := row_right - row_left
			# A selected tool and a clipped city name can share the safe row.
			# The tool name may shorten; its price and Done never do.
			var minimum_width := name_space + maxf(92.0, selection.get_combined_minimum_size().x) if floating_tool else 120.0
			fits = room >= minimum_width
	if not fits:
		row_left = bounds.position.x + margin
		row_right = bounds.end.x - margin
		row_y = bounds.position.y + inset + margin
		inset += GameMenuBar.BAR_HEIGHT + margin
	if floating_tool:
		tool_width = minf(tool_width, row_right - row_left - name_space)
		selection.size = Vector2(tool_width, GameMenuBar.BAR_HEIGHT)
		if not city_name_button.visible:
			selection.position = Vector2(row_left, row_y)
			return inset
		width = minf(width, row_right - row_left - tool_width - margin)
		selection.position = Vector2(row_right - width - margin - tool_width, row_y)
	else:
		width = minf(width, row_right - row_left)
	city_name_button.position = Vector2(row_right - width, row_y)
	city_name_button.size = Vector2(width,GameMenuBar.BAR_HEIGHT)
	return inset


## Open or close the phone Tools drawer. Ignored outside the phone layout.
func set_phone_tools_open(on: bool) -> void:
	if not phone_layout: return
	_host.cancel_map_gesture()
	phone_tools_open = on and _host.in_game and not _host.is_exploring() and not _host.is_input_blocked()
	if phone_tools_open: _host.query_panel.close()
	update_phone_tools()
	if not phone_tools_open: _host.display_layout.release_city_focus()
	schedule()


func update_phone_tools() -> void:
	var building := _host.in_game and not _host.is_exploring()
	var toolbar := _host.toolbar
	toolbar.visible = building and (not phone_layout or phone_tools_open)
	var selection := toolbar.touch_selection
	var floating := phone_layout and building and not phone_tools_open and toolbar.active_tool >= 0
	var parent := _host.ui_layer as Node if floating else toolbar.selected_label.get_parent()
	if selection.get_parent() != parent:
		selection.reparent(parent, false)
		parent.move_child(selection, city_name_button.get_index() + 1 if floating else toolbar.selected_label.get_index() + 1)
	selection.visible = building and toolbar.touch_layout and toolbar.active_tool >= 0
	_host.menu_bar.set_phone_build_available(building,phone_tools_open,_host.stage == GameHost.Stage.PLAY,toolbar.active_tool >= 0)


## Keep the Explore camera's framing clear of the menu bar and footer.
func update_explore_camera_chrome() -> void:
	var exploration := _host.exploration
	if not is_instance_valid(exploration) or not is_instance_valid(exploration.camera_rig):
		return
	var view := _host.city_view_3d
	var scale := float(view.viewport.size.y) / maxf(view.container.size.y,1.0)
	var bounds := _host.display_layout.logical_rect()
	var full: Rect2 = _host.display_layout.metrics.get("full_logical_rect",bounds)
	var top := maxf(bounds.position.y,_host.menu_bar.get_global_rect().end.y) if _host.menu_bar.visible else bounds.position.y
	if city_name_button.visible and _host.menu_bar.visible:
		top = maxf(top,city_name_button.get_global_rect().end.y)
	exploration.camera_rig.set_chrome_insets(top * scale,(full.size.y - bounds.end.y + (0.0 if not _host.status_bar.visible else _host.status_bar.size.y)) * scale)


## Register every window panel under `node` with the display layout, once.
func register_chrome(node: Node) -> void:
	if node is Control and node.has_meta("window_chrome") and not node.has_meta("display_registered"):
		var chrome: Dictionary = node.get_meta("window_chrome")
		_host.display_layout.register_window(chrome, node.get_meta("preferred_size", (node as Control).size.max((node as Control).get_combined_minimum_size())))
		node.set_meta("display_registered", true)
	for child in node.get_children():
		register_chrome(child)


## Register every popup window under `node` with the display layout.
func apply_popups(node: Node) -> void:
	if node is Window:
		_host.display_layout.register_popup(node)
	if node is OptionButton:
		_host.display_layout.register_popup(node.get_popup())
	for child in node.get_children(true):
		apply_popups(child)


## Show the city chrome while a city is open; hide it for the title screen.
func set_chrome_visible(on: bool) -> void:
	var menu_bar := _host.menu_bar
	refresh_city_name()
	city_name_button.visible = on and not _rename_in_menu
	menu_bar.set_enabled(&"city_rename", on)
	_host.refresh_street_menus()
	phone_tools_open = false
	update_phone_tools()
	menu_bar.set_enabled(&"city_share",on)
	menu_bar.set_enabled(&"city_quit", on or _host.can_quit_application())
	if not on: _host.toolbar.hide()
	menu_bar.set_enabled(&"explore",on and _host.stage == GameHost.Stage.PLAY and not _host.is_exploring())
	_host.status_bar.visible = on
	update_minimap_visibility(on)
	if not on:
		_host.query_panel.close()


func update_minimap_visibility(on: bool = true) -> void:
	# Touch actions and the compact Explore panel reserve this corner. Keep
	# the preference so roomy layouts and returning to Build can restore it.
	var exploration := _host.exploration
	if is_instance_valid(_host.explore_hud) and is_instance_valid(_host.explore_hud.navigation):
		_host.explore_hud.navigation.map_visible = bool(_host.preferences.get("minimap",true))
		_host.explore_hud.navigation._refresh_visibility()
	var reserved: bool = phone_layout or (_host.is_exploring() and (exploration.touch_controls_enabled() or bool(_host.display_layout.metrics.get("compact",false))))
	_host.mini_map.visible = on and _host.in_game and bool(_host.preferences.get("minimap",true)) and not reserved and not _host.is_exploring()
