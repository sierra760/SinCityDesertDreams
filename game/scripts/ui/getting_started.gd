# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A short list of first steps for a newly founded city, shown in the corner
## of the map above the footer. Each step ticks itself when the city shows it
## done. The list only reads the city: it never changes it or the clock.
class_name GettingStarted
extends PanelContainer

enum Step { PLANT, PUMP, CONNECT, ROAD, ZONE, POWER_ZONES, CLOCK }

## A city up to this old can still bring the list back from Help.
const YOUNG_DAYS := 5 * GameClock.DAYS_PER_YEAR
## A list with every step ticked stays on screen this many seconds, so the
## last tick and the closing line can be read, then puts itself away.
const FINISHED_SECONDS := 30.0
const PREFERENCE := "getting_started"
const WIDTH := 320.0
## The least height worth keeping the list open for.
const OPEN_HEIGHT := 170.0
const MARGIN := 8.0
## The tool group that holds each step's tool is named in brackets.
const STEP_TEXT: Array[String] = [
	"Build a power plant (Power).",
	"Build a water pump (Utilities).",
	"Join them with a power line. Pipes, laid in the Underground view, carry the pump's water.",
	"Lay a road (Transportation).",
	"Zone land for homes, shops and industry within three tiles of the road (Zones).",
	"Run a power line to every zoned area. Roads carry no power.",
	"",
]
const ALL_DONE_TEXT := "A working start. Zoned land with power and a road fills in by itself; the R / C / I / A bars in the footer show what the city wants next."

var collapsed := false
var title_label: Label
var collapse_button: Button
var close_button: Button
var never_check: CheckBox
var _host: GameHost
var _city: City
var _shown := false
var _done := PackedByteArray([0, 0, 0, 0, 0, 0, 0])
var _pumps := PackedInt32Array()
## The month the zones' power was last looked at.
var _power_month := -1
var _dirty := Rect2i()
var _finished_left := FINISHED_SECONDS
var _body: VBoxContainer
var _scroll: ScrollContainer
var _ticks: Array[Tick] = []
var _lines: Array[Label] = []
var _finish_label: Label
var _placed: Array = []
## The map keys on screen when the list last made room for them.
var _keys_shown: Array[StringName] = []
var _compact_button := false
var _panel_style := UITheme.window_stylebox()
var _button_only_style := StyleBoxEmpty.new()
var _clock_inputs: Array = []
var _menu_offered := false


## A small box that fills with a check mark once its step is done.
class Tick:
	extends Control
	var done := false:
		set(value):
			if done == value: return
			done = value
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(16, 18)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var box := Rect2(1, 3, 13, 13)
		draw_rect(box, UITheme.FIELD_FACE)
		draw_rect(box, UITheme.MONEY_POSITIVE if done else UITheme.BEVEL_DARK, false, 1.5)
		if done:
			draw_polyline(PackedVector2Array([Vector2(4, 10), Vector2(7, 13), Vector2(12, 6)]), UITheme.MONEY_POSITIVE, 2.0)


func _init() -> void:
	name = "GettingStarted"
	theme = UITheme.control_theme()
	add_theme_stylebox_override("panel", _panel_style)
	# Presses on the list stay with it and never reach the map beneath.
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	hide()


func _build() -> void:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	add_child(column)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	column.add_child(header)
	title_label = UIFactory.make_heading("Getting started", UITheme.FONT_BODY)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.clip_text = true
	header.add_child(title_label)
	collapse_button = UIFactory.make_button("Hide", "Fold the list down to its title")
	collapse_button.name = "Collapse"
	collapse_button.pressed.connect(func() -> void: set_collapsed(not collapsed))
	header.add_child(collapse_button)
	close_button = UIFactory.make_button("Close", "Close the list. Help brings it back while the city is young.")
	close_button.name = "Close"
	close_button.pressed.connect(dismiss)
	header.add_child(close_button)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 4)
	_scroll.add_child(_body)
	for step: int in Step.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		_body.add_child(row)
		var tick := Tick.new()
		row.add_child(tick)
		_ticks.append(tick)
		var line := UIFactory.make_label(STEP_TEXT[step], UITheme.FONT_SMALL)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(line)
		_lines.append(line)
	_finish_label = UIFactory.make_label(ALL_DONE_TEXT, UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	_finish_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_finish_label.hide()
	_body.add_child(_finish_label)
	never_check = CheckBox.new()
	never_check.name = "NeverForNewCities"
	never_check.theme = UITheme.control_theme()
	never_check.text = "Don't show this for new cities"
	never_check.custom_minimum_size.y = 44
	never_check.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	never_check.toggled.connect(_on_never_toggled)
	_body.add_child(never_check)


## Attach to the game: the list reads the host's city, clock and layout.
func bind(host: GameHost) -> void:
	_host = host
	host.sim.map_changed.connect(_on_map_changed)
	host.toolbar.tool_selected.connect(_on_tool_selected)
	host.menu_bar.set_enabled(&"getting_started", false)


## Let the player read the first steps before building. Opening a tool on
## the tablet folds the list once; tapping the folded list can reopen it.
func _on_tool_selected(tool: int) -> void:
	if _shown and not collapsed and tool >= 0 and _host.toolbar.touch_layout:
		set_collapsed(true)


## A city has just been founded: start a fresh list, and show it unless the
## player asked not to see it for new cities.
func begin() -> void:
	_start()
	_shown = shows_for_new_cities()
	if not _shown: _hide()


## Bring the list back at the player's request. False when the city is not
## young enough to need it, or no city is being played.
func offer() -> bool:
	if not available(): return false
	if _city != _host.sim.city: _start()
	# A closed list reads nothing, so one look at the whole map catches up.
	elif not _map_read(): _dirty = Rect2i(0, 0, City.WIDTH, City.HEIGHT)
	_shown = true
	set_collapsed(false)
	_sync()
	return true


## Close the list for this city. Help can bring it back.
func dismiss() -> void:
	_shown = false
	_hide()


## True while a founded city young enough for the list is being played.
func available() -> bool:
	if not is_instance_valid(_host) or not _host.in_game or _host.stage != GameHost.Stage.PLAY: return false
	var city := _host.sim.city
	return city != null and city.day <= YOUNG_DAYS


## True while the list is on offer for this city, even when another view
## (Explore, a phone drawer) hides it for the moment.
func is_offered() -> bool:
	return _shown


func is_step_done(step: Step) -> bool:
	return _done[step] != 0


func steps_done() -> int:
	return _done.count(1)


func set_collapsed(on: bool) -> void:
	collapsed = on
	# An opened list is given its full time to be read.
	if not on: _finished_left = FINISHED_SECONDS
	_scroll.visible = not on
	collapse_button.tooltip_text = "Open the list of first steps" if on else "Fold the list down to its title"
	_placed = []
	_sync_title()


## The last step names the control that starts the clock on the device in
## use: a controller's Start button, a tap on the footer, or a click or key.
static func clock_step_text(device: InputDevice.Kind, touch_clock: bool, pause_key: String) -> String:
	match device:
		InputDevice.Kind.GAMEPAD:
			return "Start the clock: press %s." % InputDevice.pad_label(&"pause")
		InputDevice.Kind.TOUCH:
			return "Start the clock: tap the %s in the footer." % ("Play button" if touch_clock else "speed readout")
	return "Start the clock: click the %s in the footer or press %s." % ["Play button" if touch_clock else "speed readout", pause_key]


## The tools and the list share one focus loop, so the keyboard and a
## controller reach the list: Tab past the last tool, or a push right from the
## tools, lands on the list; Tab past its end, or a push left, returns to the
## tools.
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _host.is_input_blocked(): return
	var focused := get_viewport().gui_get_focus_owner()
	if focused == null: return
	var toolbar := _host.toolbar
	var here := is_ancestor_of(focused)
	if not here and not toolbar.is_ancestor_of(focused): return
	var leaves := false
	var backward := false
	if event.is_action_pressed(&"ui_focus_next", true, true):
		var next := focused.find_next_valid_focus()
		leaves = next == null or focused.is_greater_than(next)
	elif event.is_action_pressed(&"ui_focus_prev", true, true):
		var previous := focused.find_prev_valid_focus()
		leaves = previous == null or previous.is_greater_than(focused)
		backward = true
	elif here:
		# The list's left-hand controls have nothing of the list further left.
		leaves = event.is_action_pressed(&"ui_left", true) and (focused == collapse_button or focused == never_check)
	else:
		leaves = event.is_action_pressed(&"ui_right", true) and focused.find_valid_focus_neighbor(SIDE_RIGHT) == null
	if not leaves: return
	if here:
		if not toolbar.focus_tools(): return
	elif backward and never_check.is_visible_in_tree():
		never_check.grab_focus()
	elif backward and close_button.is_visible_in_tree():
		close_button.grab_focus()
	else:
		collapse_button.grab_focus()
	get_viewport().set_input_as_handled()


func _start() -> void:
	_city = _host.sim.city
	_done.fill(0)
	_pumps.clear()
	_power_month = -1
	_dirty = Rect2i(0, 0, City.WIDTH, City.HEIGHT)
	_clock_inputs = []
	set_collapsed(false)
	never_check.set_pressed_no_signal(not shows_for_new_cities())


## The stored choice behind "Don't show this for new cities".
func shows_for_new_cities() -> bool:
	return bool(_host.preferences.get(PREFERENCE, true))


func _on_never_toggled(on: bool) -> void:
	_host.prefs.set_value(PREFERENCE, not on)


## True once every step the map can tick is ticked: the map has nothing more
## to tell the list.
func _map_read() -> bool:
	return _done.count(1) - _done[Step.CLOCK] == Step.size() - 1


func _on_map_changed(rect: Rect2i) -> void:
	if not _shown or _map_read(): return
	_dirty = _dirty.merge(rect) if _dirty.has_area() else rect


func _process(delta: float) -> void:
	if not is_instance_valid(_host): return
	_sync_menu()
	if not _shown: return
	# Another city, the title or the land editor ends this city's list, and so
	# does the end of the city's first years.
	if not _host.in_game or _host.stage != GameHost.Stage.PLAY or _host.sim.city != _city or _city.day > YOUNG_DAYS:
		dismiss()
		return
	_sync()
	# A finished list waits on screen to be read, then closes. Time it spends
	# hidden behind another view does not count.
	if steps_done() < Step.size() or not is_visible_in_tree(): return
	_finished_left -= delta
	if _finished_left <= 0.0: dismiss()


## Offer "Getting Started" in the Help menu only while it would open.
func _sync_menu() -> void:
	var on := available()
	if on == _menu_offered: return
	_menu_offered = on
	_host.menu_bar.set_enabled(&"getting_started", on)


func _sync() -> void:
	var changed := _dirty.has_area()
	if changed:
		_scan(_dirty)
		_dirty = Rect2i()
	# Supply can change with the month as well as with what the player builds.
	@warning_ignore("integer_division")
	var month := _city.day / GameClock.DAYS_PER_MONTH
	if _done[Step.ZONE] != 0 and _done[Step.POWER_ZONES] == 0 and (changed or month != _power_month):
		_power_month = month
		if _zones_powered():
			_done[Step.POWER_ZONES] = 1
			changed = true
	# A city whose first day has passed has had its clock started.
	if _done[Step.CLOCK] == 0 and (_host.sim.speed != GameClock.Speed.PAUSED or _city.day > 0):
		_done[Step.CLOCK] = 1
		changed = true
	if changed: _show_progress()
	var shell := _host.shell
	var phone := shell.phone_layout
	# A touch screen with no keyboard gets touch wording before its first touch.
	var device := InputDevice.last
	if device == InputDevice.Kind.KEYBOARD_MOUSE and not _host.key_hints_shown(): device = InputDevice.Kind.TOUCH
	var touch_clock := bool(_host.display_layout.metrics.get("mobile", false))
	var inputs: Array = [device, touch_clock, _host.controls.caption(&"pause")]
	if inputs != _clock_inputs:
		_sync_title()
		_clock_inputs = inputs
		_lines[Step.CLOCK].text = clock_step_text(device, touch_clock, String(inputs[2]))
	# A phone player who opens Tools has read the list: it folds to its title
	# so the map stays clear for building.
	if phone and shell.phone_tools_open and not collapsed: set_collapsed(true)
	# Explore, street naming and a phone's Tools drawer or inspector need the
	# corner; the list returns when they close.
	if _host.is_exploring() or _host.title_screen.visible or not _host.ui_layer.visible \
			or (_host.street_names != null and _host.street_names.is_active()) \
			or (phone and (shell.phone_tools_open or _host.query_panel.visible)):
		_hide()
		return
	show()
	_place()


## Hide, handing focus back to the city when it sits inside the list.
func _hide() -> void:
	if not visible: return
	var focused := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	hide()
	if focused != null and is_ancestor_of(focused): _host.display_layout.release_city_focus()


## Tick the steps the city shows done inside `rect`. A step stays ticked once
## done, so later demolition does not send the player back.
func _scan(rect: Rect2i) -> void:
	var city := _host.sim.city
	if city == null: return
	var area := rect.grow(ZoneParams.ACCESS_RADIUS).intersection(Rect2i(0, 0, City.WIDTH, City.HEIGHT))
	var buildings := city.building.data
	var zones := city.zone.data
	for y: int in range(area.position.y, area.end.y):
		for x: int in range(area.position.x, area.end.x):
			var index := y * City.WIDTH + x
			var code := buildings[index]
			if code != 0:
				if _done[Step.PLANT] == 0 and Buildings.is_power_plant(code): _done[Step.PLANT] = 1
				if code == Buildings.WATER_PUMP and not _pumps.has(index): _pumps.append(index)
				if _done[Step.ROAD] == 0 and code >= Buildings.ROAD_FIRST and code <= Buildings.ROAD_LAST: _done[Step.ROAD] = 1
			if _done[Step.ZONE] == 0:
				var kind := Zones.kind(zones[index])
				if kind >= Zones.RES_LOW and kind <= Zones.IND_HIGH and ZoneSystem.has_access(city, Rect2i(x, y, 1, 1)): _done[Step.ZONE] = 1
	if not _pumps.is_empty(): _done[Step.PUMP] = 1
	if _done[Step.CONNECT] == 0:
		# Power reaches a pump through lines, zoned land and buildings.
		var flags := city.flags.data
		for index: int in _pumps:
			if buildings[index] == Buildings.WATER_PUMP and (flags[index] & TileFlags.POWERED) != 0:
				_done[Step.CONNECT] = 1
				break


## True when power reaches land beside a road in each of homes, shops and
## industry that the city has zoned: a town where one of them stays dark never
## gets going.
func _zones_powered() -> bool:
	var city := _host.sim.city
	var zones := city.zone.data
	var flags := city.flags.data
	var waiting := {}
	var served := {}
	for index: int in zones.size():
		var kind := Zones.kind(zones[index])
		if kind < Zones.RES_LOW or kind > Zones.IND_HIGH: continue
		var family := 0 if Zones.is_residential(kind) else (1 if Zones.is_commercial(kind) else 2)
		if served.has(family): continue
		@warning_ignore("integer_division")
		if not ZoneSystem.has_access(city, Rect2i(index % City.WIDTH, index / City.WIDTH, 1, 1)): continue
		if (flags[index] & TileFlags.POWERED) != 0: served[family] = true
		else: waiting[family] = true
	return not served.is_empty() and served.has_all(waiting.keys())


func _show_progress() -> void:
	for step: int in Step.size():
		_ticks[step].done = _done[step] != 0
		_lines[step].add_theme_color_override("font_color", UITheme.TEXT_MUTED if _done[step] != 0 else UITheme.TEXT_PRIMARY)
	_finish_label.visible = steps_done() == Step.size()
	_sync_title()


func _sync_title() -> void:
	if title_label == null: return
	title_label.text = "Getting started  %d/%d" % [steps_done(), Step.size()]
	var compact := collapsed and is_instance_valid(_host) and _host.toolbar.touch_layout
	if _compact_button != compact:
		_compact_button = compact
		title_label.visible = not compact
		close_button.visible = not compact
		add_theme_stylebox_override("panel", _button_only_style if compact else _panel_style)
		_placed.clear()
	collapse_button.text = title_label.text if compact else ("Show" if collapsed else "Hide")


## The top of the list once the colour keys above it are clear. Where that
## leaves too little to read, the list folds as a key appears; opening it again
## is the player's choice, and then it may cover the key.
func _clear_of_map_keys(left: float, top: float, bottom: float) -> float:
	var view := _host.city_view_3d
	var shown: Array[StringName] = []
	var clear := top
	if view != null:
		for key: Control in [view.underground_legend, view.overlay_legend]:
			if key == null or not key.is_visible_in_tree() or key.get_global_rect().position.x >= left + WIDTH: continue
			shown.append(StringName(key.name) if key == view.underground_legend else view.overlay_legend.kind)
			clear = maxf(clear, key.get_global_rect().end.y + MARGIN)
	var fits := bottom - clear >= OPEN_HEIGHT
	if shown != _keys_shown:
		_keys_shown = shown
		if not fits and not collapsed: set_collapsed(true)
	return clear if fits or collapsed else top


## Sit in the bottom-left corner of the map: right of the tools, above the
## footer, inside the safe area and clear of the minimap and the top controls.
func _place() -> void:
	var bounds := _host.display_layout.logical_rect()
	var toolbar := _host.toolbar
	var left := bounds.position.x + MARGIN
	if toolbar.visible: left = maxf(left, toolbar.get_global_rect().end.x + MARGIN)
	var bottom := bounds.end.y - MARGIN
	if _host.status_bar.visible: bottom = minf(bottom, _host.status_bar.get_global_rect().position.y - MARGIN)
	var right := bounds.end.x - MARGIN
	var mini_map := _host.mini_map
	if mini_map.visible and mini_map.frame_rect().position.x - MARGIN - left >= 200.0: right = mini_map.frame_rect().position.x - MARGIN
	var top := bounds.position.y + MARGIN
	if _host.menu_bar.visible: top = maxf(top, _host.menu_bar.get_global_rect().end.y + MARGIN)
	var above: Array[Control] = _host.menu_bar.phone_controls()
	above.append(_host.shell.city_name_button)
	for control: Control in above:
		if control != null and control.is_visible_in_tree(): top = maxf(top, control.get_global_rect().end.y + MARGIN)
	top = _clear_of_map_keys(left, top, bottom)
	var desired_width := collapse_button.get_combined_minimum_size().x if _compact_button else WIDTH
	var width := maxf(44.0, minf(desired_width, right - left))
	# Wrapped lines settle over a frame or two; their height is an input too.
	var natural := 0.0 if collapsed else _body.get_combined_minimum_size().y
	var inputs: Array = [left, top, width, bottom, natural, collapsed]
	if inputs == _placed: return
	_placed = inputs
	_scroll.custom_minimum_size.y = 0.0
	var frame := get_combined_minimum_size().y
	# The steps scroll when the map is too short to show them all.
	_scroll.custom_minimum_size.y = clampf(natural, 0.0, maxf(0.0, bottom - top - frame))
	size = Vector2(width, get_combined_minimum_size().y)
	position = Vector2(left, bottom - size.y)
