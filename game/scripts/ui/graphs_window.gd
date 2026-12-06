# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Graphs window: monthly histories from the statistics system drawn as
## overlaid lines over a one, ten or hundred year span.
class_name GraphsWindow
extends Control

signal closed

const RANGES: Array[int] = [1, 10, 100]
const PALETTE: Array[Color] = [
	Color("17806c"), Color("c79a3a"), Color("3f6fb0"), Color("9a3b1a"),
	Color("6a3d9a"), Color("3f9d3f"), Color("b03f6f"), Color("2a2a22"),
]
## Darker planning shades keep fine lines readable on the ivory plot face.
const ZONE_SERIES_COLORS := {
	&"residents": Zones.COLOR_RES_HIGH, &"demand_residential": Zones.COLOR_RES_HIGH,
	&"commercial": Zones.COLOR_COM_HIGH, &"demand_commercial": Zones.COLOR_COM_HIGH,
	&"industrial": Zones.COLOR_IND_HIGH, &"demand_industrial": Zones.COLOR_IND_HIGH,
	&"agricultural_jobs": Zones.COLOR_AGR_HIGH, &"agricultural_lots": Zones.COLOR_AGR_HIGH,
	&"demand_agricultural": Zones.COLOR_AGR_HIGH, &"taxes_agricultural": Zones.COLOR_AGR_HIGH,
}
const SERIES_LABELS := {
	&"population": "Population", &"residents": "Residential", &"commercial": "Commercial",
	&"industrial": "Industrial", &"money": "Funds", &"crime": "Crime", &"pollution": "Pollution",
	&"land_value": "Land Value", &"traffic": "Traffic", &"power_percent": "Power spare %",
	&"water_percent": "Water spare %", &"unemployment": "Unemployment", &"health": "Life expectancy",
	&"education": "Education", &"demand_residential": "Residential demand",
	&"demand_commercial": "Commercial demand", &"demand_industrial": "Industrial demand",
	&"transit_riders": "Transit riders",
	&"tourists": "Tourists", &"tourist_occupancy": "Tourist occupancy (%)",
	&"tourist_reputation": "Destination reputation (0–100)",
	&"taxes_occupancy": "Monthly occupancy tax accrued ($)",
	&"taxes_gaming": "Monthly gaming tax accrued ($)",
	&"agricultural_jobs": "Agricultural jobs", &"agricultural_lots": "Active farms and parcels",
	&"demand_agricultural": "Agricultural demand", &"taxes_agricultural": "Agricultural taxes",
}

var _sim: Simulation
var _root: PanelContainer
var _body: VBoxContainer
var _built := false
var _range_years := 10
var _status_label: Label
var _picker: GridContainer
var _series_boxes: Dictionary = {}     ## name -> CheckBox
var _range_buttons: Dictionary = {}    ## years -> Button
var _canvas: GraphCanvas
var _legend_label: Label
var _scale_label: Label

## Shown under the plot when several series each use their own scale.
const OWN_SCALE_CAPTION := "Each line uses its own scale; current values at right"


## The plot area. Holds the sampled series and turns them into screen lines.
class GraphCanvas extends Control:
	const PAD_LEFT := 52.0
	const PAD_RIGHT := 64.0
	const PAD_TOP := 12.0
	const PAD_BOTTOM := 22.0
	const GRID_LINES := 4
	## Shown in the plot until the city records its first month.
	const EMPTY_NOTE := "Readings begin at the end of the month"

	## [{name: StringName, label: String, values: PackedInt32Array, color: Color}]
	var series: Array[Dictionary] = []
	var months := 12

	func _init() -> void:
		custom_minimum_size = Vector2(260, 220)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL

	func set_series(rows: Array[Dictionary], span_months: int) -> void:
		series = rows
		months = maxi(span_months, 2)
		var label_height := get_theme_default_font().get_height(UITheme.FONT_SMALL) + 2.0
		custom_minimum_size.y = maxf(220.0, rows.size() * label_height + PAD_TOP + PAD_BOTTOM)
		queue_redraw()

	func plot_rect() -> Rect2:
		var s := size
		if s.x <= 0.0 or s.y <= 0.0:
			s = custom_minimum_size
		var left := pad_left()
		var right := pad_right()
		return Rect2(left, PAD_TOP, maxf(s.x - left - right, 1.0), maxf(s.y - PAD_TOP - PAD_BOTTOM, 1.0))

	## Whether any drawn series has at least one monthly reading.
	func has_readings() -> bool:
		for row in series:
			var values: PackedInt32Array = row["values"]
			if not values.is_empty():
				return true
		return false

	## Shared-axis numbers as [fraction of the plot height, text], bottom up.
	## A narrow range rounds several grid lines to one number; it is listed once.
	func axis_labels() -> Array:
		var out := []
		if own_scales() or not has_readings():
			return out
		var range_v := value_range()
		var axis_name: StringName = series[0]["name"] if series.size() == 1 else &""
		var labelled := {}
		for i in GRID_LINES + 1:
			var t := float(i) / float(GRID_LINES)
			var value := int(round(float(range_v.x) + float(range_v.y - range_v.x) * t))
			if labelled.has(value):
				continue
			labelled[value] = true
			out.append([t, value_text(axis_name, value)])
		return out

	## Room left of the plot for the widest axis number, so large values such
	## as Funds print in full instead of being cut at the edge.
	func pad_left() -> float:
		var font := get_theme_default_font()
		var widest := 0.0
		for label: Array in axis_labels():
			widest = maxf(widest, font.get_string_size(String(label[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_SMALL).x)
		return maxf(PAD_LEFT, ceilf(widest) + 8.0)

	## Room right of the plot for the widest current value.
	func pad_right() -> float:
		var font := get_theme_default_font()
		var widest := 0.0
		for row in series:
			var values: PackedInt32Array = row["values"]
			if not values.is_empty():
				var text := value_text(row["name"], values[values.size() - 1])
				widest = maxf(widest, font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_SMALL).x)
		return maxf(PAD_RIGHT, ceilf(widest) + 8.0)

	## Lowest and highest value across every drawn series, widened so a flat
	## line still has room.
	func value_range() -> Vector2i:
		var lo := 0
		var hi := 0
		var any := false
		for row in series:
			var values: PackedInt32Array = row["values"]
			for v in values:
				if not any:
					lo = v
					hi = v
					any = true
				else:
					lo = mini(lo, v)
					hi = maxi(hi, v)
		if hi <= lo:
			hi = lo + 1
		return Vector2i(lo, hi)

	## Whether each series is scaled to its own low and high. One shared axis
	## would flatten small series beside large ones, so several series each
	## fill the plot and the shared axis numbers are hidden.
	func own_scales() -> bool:
		return series.size() > 1

	## The value range one series is drawn against.
	func range_of(row: Dictionary) -> Vector2i:
		if not own_scales():
			return value_range()
		var values: PackedInt32Array = row["values"]
		if values.is_empty():
			return Vector2i(0, 1)
		var lo := values[0]
		var hi := values[0]
		for v in values:
			lo = mini(lo, v)
			hi = maxi(hi, v)
		if hi <= lo:
			# A flat line sits mid-height rather than on the floor.
			return Vector2i(lo - 1, lo + 1)
		return Vector2i(lo, hi)

	## A value as the axis and end labels print it: dollars for Funds.
	static func value_text(name: StringName, value: int) -> String:
		if name in [&"money", &"taxes_agricultural", &"taxes_occupancy", &"taxes_gaming"]:
			return NoticeLines.money(value)
		if name == &"tourist_occupancy": return "%d%%" % value
		if name == &"tourist_reputation": return "%.2f" % (value/1000.0)
		return UIFactory.commafy_signed(value)

	## Screen points of one series' polyline, newest sample at the right edge.
	func points_for(name: StringName) -> PackedVector2Array:
		var out := PackedVector2Array()
		for row in series:
			if row["name"] != name:
				continue
			var values: PackedInt32Array = row["values"]
			if values.is_empty():
				return out
			var rect := plot_rect()
			var range_v := range_of(row)
			var span := float(range_v.y - range_v.x)
			var step := rect.size.x / float(months - 1)
			var first := months - values.size()
			for i in values.size():
				var x := rect.position.x + float(first + i) * step
				var t := float(values[i] - range_v.x) / span
				var y := rect.position.y + rect.size.y * (1.0 - t)
				out.append(Vector2(x, y))
		return out

	## Compact in-plot captions; the picker retains the full monthly definitions.
	func legend_text(name: StringName, fallback: String) -> String:
		var captions := {&"tourists":"Tourists", &"tourist_occupancy":"Occupancy (%)",
			&"taxes_occupancy":"Occ. tax ($)", &"taxes_gaming":"Gaming tax ($)", &"tourist_reputation":"Reputation"}
		return String(captions.get(name, fallback))

	## Pack endpoint labels vertically while retaining each true point and value.
	## The canvas minimum height reserves enough room even with many series.
	func endpoint_labels() -> Array[Dictionary]:
		var labels: Array[Dictionary] = []
		var rect := plot_rect()
		var height := get_theme_default_font().get_height(UITheme.FONT_SMALL)
		for row in series:
			var points := points_for(row.name)
			if points.is_empty(): continue
			var last := points[points.size()-1]
			var values: PackedInt32Array = row.values
			labels.append({"name":row.name, "text":value_text(row.name, values[values.size()-1]),
				"color":row.color, "point":last,
				"rect":Rect2(rect.end.x+4.0, clampf(last.y-height/2.0,rect.position.y,rect.end.y-height),pad_right()-4.0,height)})
		labels.sort_custom(func(a: Dictionary,b: Dictionary) -> bool: return a.point.y < b.point.y)
		var next_y := rect.position.y
		for label in labels:
			label.rect.position.y = maxf(label.rect.position.y,next_y)
			next_y = label.rect.end.y+2.0
		var bottom := rect.end.y
		for i in range(labels.size()-1,-1,-1):
			labels[i].rect.position.y = minf(labels[i].rect.position.y,bottom-height)
			bottom = labels[i].rect.position.y-2.0
		return labels

	func _draw() -> void:
		var rect := plot_rect()
		var font := get_theme_default_font()
		var font_size := UITheme.FONT_SMALL
		draw_rect(rect, UITheme.BEVEL_LIGHT, true)
		draw_rect(rect, UITheme.BEVEL_DARK, false, 1.0)
		for i in range(1, GRID_LINES):
			var y := rect.position.y + rect.size.y * (1.0 - float(i) / float(GRID_LINES))
			draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), UITheme.DIVIDER, 1.0)
		# Axis numbers only when every line shares the axis; dollars when the
		# one line is Funds.
		for label: Array in axis_labels():
			var y := rect.position.y + rect.size.y * (1.0 - float(label[0]))
			draw_string(font, Vector2(2.0, y + 4.0), String(label[1]),
				HORIZONTAL_ALIGNMENT_LEFT, rect.position.x - 4.0, font_size, UITheme.TEXT_MUTED)
		if not series.is_empty() and not has_readings():
			# Between the grid lines, so no rule strikes through the text.
			draw_string(font, Vector2(rect.position.x, rect.position.y + rect.size.y * 0.375 + 4.0), EMPTY_NOTE,
				HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, font_size, UITheme.TEXT_MUTED)
		var years := maxi(months / GameClock.MONTHS_PER_YEAR, 1)
		draw_string(font, Vector2(rect.position.x, rect.end.y + 16.0), "%d year%s" % [years, "" if years == 1 else "s"],
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, UITheme.TEXT_MUTED)
		draw_string(font, Vector2(rect.end.x - 30.0, rect.end.y + 16.0), "now",
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, UITheme.TEXT_MUTED)
		for row in series:
			var points := points_for(row["name"])
			var color: Color = row["color"]
			if points.size() >= 2:
				draw_polyline(points, color, 2.0, true)
			if points.size() >= 1:
				var last := points[points.size() - 1]
				draw_circle(last, 3.0, color)
		for label in endpoint_labels():
			var bounds: Rect2 = label.rect
			var baseline := bounds.position + Vector2(0.0,font.get_ascent(font_size))
			draw_line(label.point,Vector2(bounds.position.x,bounds.get_center().y),label.color,1.0)
			draw_string(font,baseline,label.text,HORIZONTAL_ALIGNMENT_LEFT,bounds.size.x,font_size,label.color)
		var legend_y := rect.position.y + 14.0
		for row in series:
			var color: Color = row["color"]
			draw_rect(Rect2(rect.position.x + 6.0, legend_y - 8.0, 10.0, 10.0), color, true)
			draw_string(font, Vector2(rect.position.x + 20.0, legend_y), legend_text(row["name"], String(row["label"])),
				HORIZONTAL_ALIGNMENT_LEFT, maxf(1.0,rect.size.x - 26.0), font_size, UITheme.TEXT_PRIMARY)
			legend_y += 14.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var chrome := UIFactory.make_window_chrome("Graphs")
	_root = chrome["root"]
	_root.size = Vector2(740, 480)
	_root.set_meta("preferred_size", Vector2(740, 480))
	_body = chrome["body"]
	var close_button: Button = chrome["close_button"]
	close_button.pressed.connect(close)
	add_child(_root)
	_root.set_anchors_preset(Control.PRESET_CENTER)
	_root.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_root.grow_vertical = Control.GROW_DIRECTION_BOTH
	WindowDrag.enable(chrome["title_bar"], _root)
	_build()
	_built = true
	hide()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or WindowManager.host_owns_escape(self):
		return
	var key_event := event as InputEventKey
	if key_event != null and key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE:
		close()
		var viewport := get_viewport()
		if viewport != null:
			viewport.set_input_as_handled()


# ── Contract ─────────────────────────────────────────────────────────────

func bind(sim: Simulation) -> void:
	if _sim != null and _sim != sim:
		if _sim.month_ended.is_connected(_on_month_ended):
			_sim.month_ended.disconnect(_on_month_ended)
		if _sim.year_ended.is_connected(_on_year_ended):
			_sim.year_ended.disconnect(_on_year_ended)
	_sim = sim
	if sim != null:
		if not sim.month_ended.is_connected(_on_month_ended):
			sim.month_ended.connect(_on_month_ended)
		if not sim.year_ended.is_connected(_on_year_ended):
			sim.year_ended.connect(_on_year_ended)
	refresh()


func open() -> void:
	show()
	refresh()


func close() -> void:
	hide()
	closed.emit()


func refresh() -> void:
	if not _built:
		return
	var statistics := _statistics()
	_ensure_picker(statistics)
	if statistics == null:
		_status_label.text = "No city loaded"
	else:
		_status_label.text = _sim.date_text()
	for years: int in _range_buttons:
		var button: Button = _range_buttons[years]
		button.add_theme_stylebox_override("normal", UITheme.button_stylebox(years == _range_years))
		button.add_theme_color_override("font_color", UITheme.TITLE_TEXT if years == _range_years else UITheme.TEXT_PRIMARY)
	var rows: Array[Dictionary] = []
	var index := 0
	for name: StringName in _series_boxes:
		var box: CheckBox = _series_boxes[name]
		if not box.button_pressed:
			continue
		var values := PackedInt32Array()
		if statistics != null:
			values = statistics.call("series", name, _range_years)
		rows.append({
			"name": name,
			"label": _label_of(name),
			"values": values,
			"color": ZONE_SERIES_COLORS.get(name, PALETTE[index % PALETTE.size()]),
		})
		index += 1
	_canvas.set_series(rows, _range_years * GameClock.MONTHS_PER_YEAR)
	var legend: Array[String] = []
	for row in rows:
		var values: PackedInt32Array = row["values"]
		var current := "no readings yet" if values.is_empty() else GraphCanvas.value_text(row["name"], values[values.size() - 1])
		legend.append("%s: %s" % [String(row["label"]), current])
	_legend_label.text = ", ".join(legend) if not legend.is_empty() else "No series selected"
	_scale_label.visible = _canvas.own_scales()


# ── Public helpers ───────────────────────────────────────────────────────

func set_series_enabled(name: StringName, on: bool) -> void:
	if _series_boxes.has(name):
		var box: CheckBox = _series_boxes[name]
		box.button_pressed = on


func selected_series() -> Array[StringName]:
	var out: Array[StringName] = []
	for name: StringName in _series_boxes:
		var box: CheckBox = _series_boxes[name]
		if box.button_pressed:
			out.append(name)
	return out


func set_range_years(years: int) -> void:
	_range_years = years if years in RANGES else RANGES[0]
	refresh()


func range_years() -> int:
	return _range_years


func legend_text() -> String:
	return _legend_label.text


## The own-scale caption, or "" while one shared axis is in use.
func scale_caption() -> String:
	return _scale_label.text if _scale_label.visible else ""


func canvas() -> GraphCanvas:
	return _canvas


# ── Building ─────────────────────────────────────────────────────────────

func _build() -> void:
	_status_label = UIFactory.make_label("No city loaded", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	_body.add_child(_status_label)
	var columns := UIFactory.ResponsiveColumns.new()
	columns.add_theme_constant_override("separation", UITheme.MARGIN)
	_body.add_child(columns)

	var left := VBoxContainer.new()
	var choose := UIFactory.make_button("Choose data ▶", "Select the series to plot")
	choose.name = "SeriesDetails"
	choose.toggle_mode = true
	left.add_child(choose)
	_picker = GridContainer.new()
	_picker.columns = 1
	_picker.hide()
	choose.toggled.connect(func(on: bool) -> void:
		var focused := get_viewport().gui_get_focus_owner()
		if not on and focused != null and _picker.is_ancestor_of(focused): choose.grab_focus()
		_picker.visible = on
		choose.text = "Choose data" + (" ▼" if on else " ▶"))
	left.add_child(_picker)
	columns.add_child(left)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Keep the plot at its readable natural height beside the taller series picker.
	right.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var range_row := UIFactory.WrappingActions.new()
	var span := UIFactory.make_label("Span")
	# Before entering the tree, inherited theme lookup still uses the engine font.
	span.custom_minimum_size.x = ceilf(span.get_theme_font("font").get_string_size(span.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, span.get_theme_font_size("font_size")).x)
	range_row.add_child(span)
	for years in RANGES:
		var button := UIFactory.make_button("%d yr" % years)
		button.pressed.connect(set_range_years.bind(years))
		range_row.add_child(button)
		_range_buttons[years] = button
	right.add_child(range_row)
	_canvas = GraphCanvas.new()
	right.add_child(_canvas)
	_scale_label = UIFactory.make_label(OWN_SCALE_CAPTION, UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	_scale_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_scale_label.custom_minimum_size = Vector2(0, 0)
	_scale_label.visible = false
	right.add_child(_scale_label)
	_legend_label = UIFactory.make_label("No series selected", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	_legend_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_legend_label.custom_minimum_size = Vector2(0, 0)
	right.add_child(_legend_label)
	columns.add_child(right)


## The picker lists whatever the statistics system offers; it is filled the
## first time a system is seen and kept afterwards.
func _ensure_picker(statistics: SimSystem) -> void:
	if not _series_boxes.is_empty():
		return
	var names: Array = []
	if statistics != null:
		names = statistics.call("names")
	else:
		for n in StatisticsParams.SERIES:
			names.append(n)
	for n in names:
		var name := StringName(String(n))
		var box := CheckBox.new()
		box.custom_minimum_size.y = 44
		box.text = _label_of(name)
		box.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.custom_minimum_size.x = 160
		box.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
		box.toggled.connect(_on_series_toggled)
		_picker.add_child(box)
		_series_boxes[name] = box
	if _series_boxes.has(&"population"):
		var first: CheckBox = _series_boxes[&"population"]
		first.set_pressed_no_signal(true)


static func _label_of(name: StringName) -> String:
	return String(SERIES_LABELS.get(name, String(name).capitalize()))


func _statistics() -> SimSystem:
	if _sim == null or _sim.city == null:
		return null
	return _sim.get_system(&"statistics")


func _on_series_toggled(_on: bool) -> void:
	refresh()


func _on_month_ended(_year: int, _month: int) -> void:
	if visible:
		refresh()


func _on_year_ended(_year: int) -> void:
	if visible:
		refresh()
