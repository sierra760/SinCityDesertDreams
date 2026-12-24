# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Build-mode feedback: trackpad navigation, bounded zoom, drags that stop
## short, readable refusals and a confirmed inspector demolition.
extends "res://tests/test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFS := "user://test_build_usability.cfg"
var host: GameHost


func before_all() -> void:
	root.size = Vector2i(1280, 800)


func before_each() -> void:
	ViewPreferences.write({}, PREFS)
	host = MainScene.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	var city := flat_city()
	city.name = "Usability Test"
	host.start_new_city({"name": city.name, "seed": 4127, "difficulty": City.Difficulty.EASY}, city)
	host.found_city()
	host.sim.set_speed(GameClock.Speed.PAUSED)


func after_each() -> void:
	host.sim._ctx.systems.clear()
	host.sim.systems.clear()
	root.remove_child(host)
	host.free()
	host = null
	if FileAccess.file_exists(PREFS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS))


func _message() -> String:
	return host.status_bar.message_label.text


# ── Trackpad and zoom ────────────────────────────────────────────────────

func test_trackpad_pinch_and_two_finger_scroll_navigate_build() -> void:
	var view := host.city_view_3d
	view.set_camera_state(Vector3(64, view.center.y, 64), 0, 40.0)
	var pinch := InputEventMagnifyGesture.new()
	pinch.position = Vector2(640, 400)
	pinch.factor = 1.25
	view._unhandled_input(pinch)
	check(absf(view.camera_size - 32.0) < 0.001, "pinch apart zooms in like a touch pinch")
	pinch.factor = 0.8
	view._unhandled_input(pinch)
	check(absf(view.camera_size - 40.0) < 0.001, "pinch together zooms out")
	var start := view.center
	var scroll := InputEventPanGesture.new()
	scroll.position = Vector2(640, 400)
	scroll.delta = Vector2(1, 0.5)
	view._unhandled_input(scroll)
	var scrolled := view.center
	check(scrolled.distance_to(start) > 0.1, "two-finger scroll pans the map")
	view.set_camera_state(start, 0, 40.0)
	view.pan_screen(-Vector2(1, 0.5) * CityView3D.PAN_GESTURE_PIXELS)
	check(view.center.distance_to(scrolled) < 0.001, "the map follows the fingers like a drag")
	view.set_camera_state(start, 0, 40.0)
	host.push_modal()
	view._unhandled_input(pinch)
	view._unhandled_input(scroll)
	check_eq(view.camera_size, 40.0, "a modal blocks trackpad zoom")
	check_eq(view.center, start, "a modal blocks trackpad pan")
	host.pop_modal()


func test_free_zoom_stays_near_the_named_levels() -> void:
	var view := host.city_view_3d
	var far := view._zoom_size(0)
	var closest := view._zoom_size(CityView3D.ZOOM_COUNT - 1)
	for i: int in 40:
		view.zoom_out()
	check(view.camera_size <= far * 1.5 + 0.001, "zooming out stops at 1.5x the farthest level")
	check(view.camera_size >= far, "zooming out still reaches past the farthest level")
	for i: int in 40:
		view.zoom_in()
	check(view.camera_size >= closest * 0.75 - 0.001, "zooming in stops at 0.75x the closest level")
	var pinch := InputEventMagnifyGesture.new()
	pinch.factor = 2.0
	for i: int in 10:
		view._unhandled_input(pinch)
	check(view.camera_size >= closest * 0.75 - 0.001, "pinch shares the bound")


func _touch(index: int, at: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = at
	event.pressed = pressed
	host.presentation._input(event)


## Two fingers spread evenly by `ratio` while the point between them slides.
func _pinch(from: Vector2, to: Vector2, ratio: float) -> void:
	var half := Vector2(90, 0)
	_touch(0, from - half, true)
	_touch(1, from + half, true)
	for step: int in 12:
		var weight := (step + 1) / 12.0
		var middle := from.lerp(to, weight)
		for finger: int in 2:
			var drag := InputEventScreenDrag.new()
			drag.index = finger
			drag.position = middle + half * pow(ratio, weight) * (1.0 if finger == 1 else -1.0)
			host.presentation._input(drag)
	_touch(0, to - half * ratio, false)
	_touch(1, to + half * ratio, false)


func _ground_offset(before: Variant, at: Vector2) -> float:
	var after: Variant = host.city_view_3d._ground_point(at)
	if before == null or after == null: return INF
	return host.city_view_3d.project_world(before).distance_to(host.city_view_3d.project_world(after))


func test_pinch_keeps_the_ground_between_the_fingers() -> void:
	var view := host.city_view_3d
	host.select_tool(-1)
	var area := Rect2(view.container.position, view.container.size)
	for place: Vector2 in [Vector2(0.75, 0.35), Vector2(0.4, 0.7), Vector2(0.5, 0.5)]:
		var at := area.position + area.size * place
		for ratio: float in [2.6, 0.5]:
			view.set_camera_state(Vector3(64, 4 * CityGeometry3D.HEIGHT, 64), 0, view._zoom_size(1))
			var size := view.camera_size
			var before: Variant = view._ground_point(at)
			_pinch(at, at, ratio)
			check(absf(view.camera_size - size / ratio) < 0.01, "the pinch zooms by the finger spread")
			check(_ground_offset(before, at) < 1.0, "pinching at %s by %s keeps its ground in place" % [place, ratio])
			view.set_camera_state(Vector3(64, 4 * CityGeometry3D.HEIGHT, 64), 0, view._zoom_size(1))
			before = view._ground_point(at)
			_pinch(at, at + Vector2(30, 80), ratio)
			check(_ground_offset(before, at + Vector2(30, 80)) < 1.0, "the ground travels with fingers that move while they pinch")


func test_trackpad_pinch_keeps_the_ground_under_the_pointer() -> void:
	var view := host.city_view_3d
	view.set_camera_state(Vector3(64, 4 * CityGeometry3D.HEIGHT, 64), 0, view._zoom_size(1))
	var pinch := InputEventMagnifyGesture.new()
	pinch.position = view.container.position + view.container.size * Vector2(0.75, 0.35)
	pinch.factor = 1.5
	var before: Variant = view._ground_point(pinch.position)
	view._unhandled_input(pinch)
	check(_ground_offset(before, pinch.position) < 1.0, "a trackpad pinch zooms toward the pointer")


func test_pinch_at_a_zoom_limit_or_map_corner_matches_the_wheel() -> void:
	var view := host.city_view_3d
	var at := view.container.position + view.container.size * Vector2(0.8, 0.3)
	for start: Array in [[Vector3(64, 4 * CityGeometry3D.HEIGHT, 64), view._zoom_size(CityView3D.ZOOM_COUNT - 1) * 0.75],
			[Vector3(0, 4 * CityGeometry3D.HEIGHT, 128), view._zoom_size(0)]]:
		for ratio: float in [1.25, 0.8]:
			view.set_camera_state(start[0], 0, start[1])
			view._zoom_at(at, 1.0 / ratio)
			var center := view.center
			var size := view.camera_size
			view.set_camera_state(start[0], 0, start[1])
			view.pinch_zoom(ratio, at)
			check(view.center.distance_to(center) < 0.001 and is_equal_approx(view.camera_size, size), "same limits as the wheel")
			check(view.center.x >= 0.0 and view.center.z <= City.HEIGHT, "the view stays on the map")


func test_wheel_zoom_keeps_the_ground_under_the_pointer() -> void:
	var view := host.city_view_3d
	view.set_camera_state(Vector3(64, view.center.y, 64), 0, view._zoom_size(1))
	var point := view.container.position + view.container.size * Vector2(0.7, 0.3)
	var before: Variant = view._ground_point(point)
	check(before != null, "the pointer is over the map")
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = point
	var size := view.camera_size
	view._unhandled_input(wheel)
	check_lt(view.camera_size, size, "wheel up zooms in")
	var after: Variant = view._ground_point(point)
	check(before != null and after != null and Vector2((before as Vector3).x, (before as Vector3).z).distance_to(Vector2((after as Vector3).x, (after as Vector3).z)) < 0.05,
		"the ground under the pointer stays put")


# ── Drags, refusals and prices ───────────────────────────────────────────

func test_a_drag_that_stops_short_says_why() -> void:
	check(bool(host.builder.apply(Tools.Kind.POLICE, Vector2i(46, 40))["ok"]), "a blocker stands in the path")
	var quote := host.builder.preview(Tools.Kind.ROAD, Vector2i(40, 40), Vector2i(52, 40))
	check(bool(quote["ok"]), "the tiles before the blocker still build")
	check(String(quote.get("stopped", "")).begins_with("blocked by"), "the plan reports where it stopped: %s" % quote.get("stopped", ""))
	host.select_tool(Tools.Kind.ROAD)
	host.construction.preview_drag(Vector2i(40, 40), Vector2i(52, 40))
	check(host.presentation.preview.caption.contains("· stops: blocked by"), "the caption shows the stop: " + host.presentation.preview.caption)
	var result := host.handle_drag(Vector2i(40, 40), Vector2i(52, 40))
	check(bool(result["applied"]))
	check(_message().begins_with("Spent $"), _message())
	check(_message().contains("stopped: blocked by"), "the build message keeps the reason: " + _message())
	var full := host.builder.preview(Tools.Kind.ROAD, Vector2i(40, 42), Vector2i(44, 42))
	check(not full.has("stopped"), "a complete drag reports no stop")


func test_short_funds_show_the_price_and_treasury() -> void:
	host.sim.city.funds = 3
	host.select_tool(Tools.Kind.ROAD)
	host.construction.preview_drag(Vector2i(40, 44), Vector2i(49, 44))
	var expected := "Costs $%s — treasury $3" % UIFactory.commafy(Tools.cost(Tools.Kind.ROAD) * 10)
	check_eq(host.presentation.preview.caption, expected)
	host.handle_drag(Vector2i(40, 44), Vector2i(49, 44))
	check_eq(_message(), expected)
	host.sim.city.funds = -830
	host.handle_drag(Vector2i(40, 44), Vector2i(49, 44))
	check(_message().ends_with("treasury -$830"), "a negative treasury keeps its sign: " + _message())


func test_refusal_captions_read_as_sentences() -> void:
	host.select_tool(Tools.Kind.ROAD)
	host.construction.preview_drag(Vector2i(10, 0), Vector2i(20, 0))
	check_eq(host.presentation.preview.caption, "Reaches the city limit.")


func test_bulldoze_works_on_the_layer_on_show() -> void:
	var city := host.sim.city
	check(bool(host.builder.apply(Tools.Kind.WATER_PIPE, Vector2i(30, 30), Vector2i(34, 30))["ok"]))
	check(bool(host.builder.apply(Tools.Kind.ROAD, Vector2i(32, 29), Vector2i(32, 31))["ok"]))
	var road := city.building_at(32, 30)
	# Surface: only the road comes up; the pipe under and beside it stays.
	host.select_tool(Tools.Kind.BULLDOZE)
	check(not host.presentation.is_underground())
	host.construction.preview_drag(Vector2i(30, 30), Vector2i(34, 30))
	check_eq(host.presentation.preview.caption, "$1")
	host.handle_drag(Vector2i(30, 30), Vector2i(34, 30))
	check_eq(city.building_at(32, 30), Buildings.NONE, "surface bulldozing removes the road")
	for x in range(30, 35):
		check(Underground.is_pipe(city.underground.at(x, 30)), "the pipe at %d stays" % x)
	# Underground: the pipe comes up and the road above stays.
	check(bool(host.builder.apply(Tools.Kind.ROAD, Vector2i(32, 29), Vector2i(32, 31))["ok"]))
	host.toggle_underground()
	host.select_tool(Tools.Kind.BULLDOZE)
	check(host.presentation.is_underground(), "Bulldoze is chosen in the underground view")
	host.construction.preview_drag(Vector2i(30, 30), Vector2i(34, 30))
	check_eq(host.presentation.preview.caption, "$5")
	host.handle_drag(Vector2i(30, 30), Vector2i(34, 30))
	for x in range(30, 35):
		check_eq(city.underground.at(x, 30), 0, "the pipe at %d is dug up" % x)
	check_eq(city.building_at(32, 30), road, "the road above stays")


func test_bulldoze_keeps_the_automatic_underground_view() -> void:
	host.select_tool(Tools.Kind.WATER_PIPE)
	check(host.presentation.is_underground())
	host.select_tool(Tools.Kind.BULLDOZE)
	check(host.presentation.is_underground(), "Bulldoze stays underground after laying pipe")
	host.select_tool(Tools.Kind.ROAD)
	check(not host.presentation.is_underground(), "a surface tool still returns to the surface")


func test_inspector_demolish_follows_the_layer() -> void:
	var city := host.sim.city
	check(bool(host.builder.apply(Tools.Kind.WATER_PIPE, Vector2i(30, 30), Vector2i(34, 30))["ok"]))
	check(bool(host.builder.apply(Tools.Kind.ROAD, Vector2i(32, 29), Vector2i(32, 31))["ok"]))
	host.open_query(Vector2i(31, 30))
	check(host.query_panel.demolish_button.disabled, "bare ground has nothing to demolish on the surface")
	host.open_query(Vector2i(32, 30))
	check_eq(host.query_panel.demolish_button.text, "Demolish")
	host.toggle_underground()
	check_eq(host.query_panel.demolish_button.text, "Remove water pipe", "the open inspector follows the view")
	host.construction._on_demolish_requested(Vector2i(32, 30))
	check(not host.notice_dialog.is_open(), "digging up a pipe needs no confirmation")
	check_eq(city.underground.at(32, 30), 0, "the pipe is dug up")
	check_ne(city.building_at(32, 30), Buildings.NONE, "the road above stays")


# ── Inspector demolition ─────────────────────────────────────────────────

func test_inspector_demolish_confirms_developed_buildings() -> void:
	var city := host.sim.city
	check(bool(host.builder.apply(Tools.Kind.POLICE, Vector2i(60, 60))["ok"]))
	var anchor := city.anchor_of(61, 61)
	var code := city.building_at(anchor.x, anchor.y)
	var funds := city.funds
	host.construction._on_demolish_requested(Vector2i(61, 61))
	check(host.notice_dialog.is_open(), "a developed building asks first")
	check_eq(city.building_at(anchor.x, anchor.y), code, "nothing is removed before the answer")
	var body := host.notice_dialog.body_label.text
	check(body.begins_with("Demolish the %s?" % Buildings.display_name(code)), body)
	check(body.contains("$") and body.contains("can't be undone"), body)
	host.notice_dialog.dismiss()
	check_eq(city.building_at(anchor.x, anchor.y), code, "Escape keeps the building")
	check_eq(city.funds, funds, "Cancel charges nothing")
	host.construction._on_demolish_requested(Vector2i(61, 61))
	host.notice_dialog.dismiss(&"demolish")
	check_ne(city.building_at(anchor.x, anchor.y), code, "Demolish removes it")
	check_lt(city.funds, funds, "and charges the bulldozing price")
	check(bool(host.builder.apply(Tools.Kind.ROAD, Vector2i(70, 70), Vector2i(72, 70))["ok"]))
	host.construction._on_demolish_requested(Vector2i(71, 70))
	check(not host.notice_dialog.is_open(), "a plain road goes at once")
	check_eq(city.building_at(71, 70), Buildings.NONE)


# ── Notices ──────────────────────────────────────────────────────────────

func test_flavour_notices_use_the_status_line() -> void:
	host.notices.raise(&"tree_protest", {"count": 12})
	check(not host.notice_dialog.is_open(), "a tree protest does not pause the city")
	check(_message().begins_with("Save Our Trees: "), _message())
	host.notices.raise(&"approval_milestone", {"approval": 72})
	check(not host.notice_dialog.is_open())
	check(_message().contains("72"), _message())
	host.notices.raise(&"fiscal_crisis", {"funds": -1200, "year": 2001})
	check(host.notice_dialog.is_open(), "decisions still open a notice")
	host.notice_dialog.dismiss()


func test_declining_a_neighbor_link_reports_the_built_road() -> void:
	host.select_tool(Tools.Kind.ROAD)
	var result := host.handle_drag(Vector2i(10, 20), Vector2i(0, 20))
	check(bool(result.get("applied", false)), "the road up to the border is built")
	check(host.choice_dialog.is_open(), "the link is offered")
	host.choice_dialog.cancel()
	check_eq(_message(), "Built up to the city limit; no link made.")


# ── Emergency crews ──────────────────────────────────────────────────────

func test_dispatch_tools_refuse_without_an_emergency_and_drop_back_to_inspect() -> void:
	host.select_tool(Tools.Kind.DISPATCH_FIRE)
	host.construction.preview_drag(Vector2i(30, 30), Vector2i(30, 30))
	check_eq(host.presentation.preview.caption, "Crews go out only during an emergency.", "the preview says why")
	var result := host.construction.handle_drag(Vector2i(30, 30), Vector2i(30, 30))
	check(not bool(result["ok"]), "nothing is dispatched outside an emergency")
	check_eq(_message(), "Crews go out only during an emergency.")
	# When the emergency is over the tool goes back to Inspect.
	host.refresh_toolbar()
	check_eq(host.tool, Tools.Kind.QUERY, "the dispatch tool is dropped")
	check_eq(_message(), "The emergency is over; crews stood down.")


# ── Messages ─────────────────────────────────────────────────────────────

func test_inspector_refusals_expire_like_other_messages() -> void:
	var city := host.sim.city
	check(bool(host.builder.apply(Tools.Kind.POLICE, Vector2i(60, 60))["ok"]))
	city.funds = 0
	host.construction._on_demolish_requested(Vector2i(61, 61))
	check(not _message().is_empty(), "the refusal is shown")
	check_gt(host.message_seconds_left, 0.0, "and it expires")
	host._process(8.0)
	check_eq(_message(), "", "the default line returns")


# ── Inspector ────────────────────────────────────────────────────────────

func test_inspector_names_vacant_lots_and_buried_works() -> void:
	var city := host.sim.city
	check(bool(host.builder.apply(Tools.Kind.ZONE_RES_HIGH, Vector2i(40, 40), Vector2i(40, 40))["ok"]))
	host.open_query(Vector2i(40, 40))
	check_eq(host.query_panel.title_label.text, "Dense Residential (vacant lot)")
	check_eq(host.query_panel.demolish_button.text, "Demolish")
	check(bool(host.builder.apply(Tools.Kind.WATER_PIPE, Vector2i(30, 30), Vector2i(34, 30))["ok"]))
	host.open_query(Vector2i(32, 30))
	check_eq(host.query_panel.title_label.text, "Open ground")
	check(host.query_panel.demolish_button.disabled, "the surface inspector leaves buried pipe alone")
	host.toggle_underground()
	check_eq(host.query_panel.demolish_button.text, "Remove water pipe", "underground, Demolish says it digs up the pipe")
	check(host.query_panel.demolish_button.tooltip_text.contains("water pipe"))
	check_eq(city.building_at(32, 30), Buildings.NONE)
