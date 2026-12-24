# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Shared UI widget builders. Every window builds its labels, buttons and
## panels here so styling stays centralized in UITheme.
class_name UIFactory
extends RefCounted

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const ZOOM_NAMES := ["far","medium","near","close","closest"]

static func make_label(text: String, size := UITheme.FONT_BODY,
		color := UITheme.TEXT_PRIMARY) -> Label:
	var l := Label.new()
	l.theme = UITheme.control_theme()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

static func make_heading(text: String, size := UITheme.FONT_HEADER, color := UITheme.HEADER) -> Label:
	var label := make_label(text, size, color)
	label.add_theme_font_override("font", UITheme.DISPLAY_FONT)
	return label

static func make_section_header(text: String) -> Label:
	return make_heading(text)

static func make_primary_button(text: String, tooltip := "") -> Button:
	var button := make_button(text, tooltip)
	button.theme_type_variation = "PrimaryButton"
	button.remove_theme_stylebox_override("normal")
	button.remove_theme_color_override("font_color")
	return button

static func make_title_close_button(tooltip := "Close window (Esc)") -> Button:
	var button := make_button("×", tooltip)
	button.theme_type_variation = "TitleCloseButton"
	button.remove_theme_stylebox_override("normal")
	button.remove_theme_color_override("font_color")
	button.add_theme_font_size_override("font_size", UITheme.FONT_TITLE)
	return button

static func make_button(text: String, tooltip := "") -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(44, 44)
	b.focus_mode = Control.FOCUS_ALL
	b.theme = UITheme.control_theme()
	b.text = text
	if not tooltip.is_empty():
		b.tooltip_text = tooltip
	b.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	b.add_theme_stylebox_override("normal", UITheme.button_stylebox(false))
	b.add_theme_color_override("font_color", UITheme.TEXT_PRIMARY)
	return b

static func make_panel() -> PanelContainer:
	var p := PanelContainer.new()
	p.theme = UITheme.control_theme()
	p.add_theme_stylebox_override("panel", UITheme.window_stylebox())
	return p

## Formats an integer's absolute value with thousands separators and no symbol.
## commafy(1234567) == "1,234,567"; commafy(0) == "0"; commafy(-500) == "500".
static func commafy(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		count += 1
		if count % 3 == 0 and i > 0:
			out = "," + out
	return out

## "+$1,240" / "-$340" / "$0" with thousands separators.
static func format_money(amount: int) -> String:
	var sign_str := ""
	if amount > 0: sign_str = "+"
	elif amount < 0: sign_str = "-"
	return "%s$%s" % [sign_str, commafy(amount)]

## "$1,240" / "$0" — unsigned amount display (no leading + or -).
## Use for cash balances, bond principals, ledger row amounts, and
## income/expense totals that are always non-negative by definition.
static func format_amount(amount: int) -> String:
	return "$%s" % commafy(amount)

## "$1,240" / "-$1,240" — amount display that keeps a minus sign for the
## rare negative balance (net trade imports, refunds) without adding "+".
static func format_signed_amount(amount: int) -> String:
	return ("-$%s" if amount < 0 else "$%s") % commafy(amount)

## "1,240" / "-1,240" — a plain number with thousands separators and its sign.
static func commafy_signed(n: int) -> String:
	return ("-" if n < 0 else "") + commafy(n)

## Standard teal-title window chrome. Returns a dict of nodes; caller adds rows
## to body and connects close_button.pressed to its hide handler.
static func make_window_chrome(title: String) -> Dictionary:
	var root := ResponsivePanel.new()
	root.theme = UITheme.control_theme()
	root.add_theme_stylebox_override("panel",UITheme.window_stylebox())
	root.size = Vector2(880,560) if title in ["Budget","Graphs","Population","Newspaper"] else Vector2(680,500)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", UITheme.VSEP)
	root.add_child(vbox)

	var title_bar := HBoxContainer.new()
	var title_label := make_heading(title, UITheme.FONT_TITLE, UITheme.TITLE_TEXT)
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close_button := make_title_close_button()
	title_bar.add_child(title_label)
	title_bar.add_child(close_button)

	var bar_panel := PanelContainer.new()
	bar_panel.add_theme_stylebox_override("panel", UITheme.title_bar_stylebox())
	bar_panel.add_child(title_bar)
	vbox.add_child(bar_panel)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", UITheme.VSEP)
	var body_scroll := ScrollContainer.new()
	body_scroll.name = "BodyScroll"
	body_scroll.custom_minimum_size.y = 80
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	body_scroll.follow_focus = true
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_scroll.resized.connect(func() -> void: reveal_edited_field(body_scroll))
	body_scroll.add_child(body)
	vbox.add_child(body_scroll)
	var actions := WrappingActions.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	vbox.add_child(actions)
	var chrome := {"root": root, "title_bar": bar_panel, "title_label": title_label, "close_button": close_button, "body": body, "body_scroll": body_scroll, "actions": actions}
	root.set_meta("window_chrome",chrome)
	return chrome


## Keep the 44-point close target while giving short phone dialogs more body space.
static func set_short_dialog_chrome(panel: PanelContainer, short: bool) -> void:
	panel.set_meta("short_dialog_chrome",short)
	_apply_dialog_chrome(panel,short or (panel is ResponsivePanel and panel._squeezed))


static func _apply_dialog_chrome(panel: PanelContainer, short: bool) -> void:
	var chrome: Dictionary = panel.get_meta("window_chrome")
	var frame := UITheme.window_stylebox()
	var bar := UITheme.title_bar_stylebox()
	if short:
		frame.set_content_margin_all(6.0)
		bar.content_margin_top = 0
		bar.content_margin_bottom = 0
	panel.add_theme_stylebox_override("panel", frame)
	(chrome.title_bar as PanelContainer).add_theme_stylebox_override("panel", bar)
	(chrome.title_bar.get_parent() as VBoxContainer).add_theme_constant_override("separation", 4 if short else UITheme.VSEP)


## Constrain keyboard navigation only while this modal is visible. Dialog owners
## call after creating choices; ordinary information windows remain nonmodal.
static func contain_modal_focus(modal: Control, preferred: Control = null) -> void:
	var guard: ModalFocusGuard = modal.get_node_or_null("ModalFocusGuard") as ModalFocusGuard
	if guard == null:
		guard = ModalFocusGuard.new()
		guard.name = "ModalFocusGuard"
		modal.add_child(guard)
		# Dialog panels size to their content once they are known to be modal.
		for child: Node in modal.get_children():
			if child is ResponsivePanel: (child as ResponsivePanel)._schedule_fit()
	guard.refresh(preferred)


## Reports keep their own place and clock behavior while keyboard
## navigation follows the front window rather than controls behind it.
static func contain_window_focus(window: Control) -> void:
	var guard := window.get_node_or_null("ModalFocusGuard") as ModalFocusGuard
	if guard == null: guard = window.get_node_or_null("WindowFocusGuard") as ModalFocusGuard
	if guard == null:
		guard = ModalFocusGuard.new()
		guard.name = "WindowFocusGuard"
		window.add_child(guard)
	guard.activate()


class ModalFocusGuard:
	extends Node
	static var _active: Array[WeakRef] = []
	var previous: WeakRef
	var _preferred: WeakRef
	var _was_visible := false
	func _ready() -> void:
		(get_parent() as Control).visibility_changed.connect(_visibility_changed)
	func _visibility_changed() -> void:
		var modal := get_parent() as Control
		if not modal.is_visible_in_tree() and _was_visible:
			var restore := _is_front(true)
			_was_visible = false
			_remove_active()
			if not restore: return
			var old := previous.get_ref() as Control if previous != null else null
			if is_instance_valid(old) and old.is_visible_in_tree(): old.grab_focus()
			# The previous owner may belong to a window that was subsequently
			# closed or lowered. Give the exposed front window the final say.
			for reference: WeakRef in _active.duplicate():
				var guard := reference.get_ref() as ModalFocusGuard
				if guard != null and guard._is_front(): guard.refresh()
	func _exit_tree() -> void:
		_remove_active()
	func _remove_active() -> void:
		for i in range(_active.size()-1,-1,-1):
			if _active[i].get_ref() == null or _active[i].get_ref() == self: _active.remove_at(i)
	func _is_front(include_self := false) -> bool:
		var front: ModalFocusGuard
		for i in range(_active.size()-1,-1,-1):
			var guard := _active[i].get_ref() as ModalFocusGuard
			if guard == null or (not (guard.get_parent() as Control).is_visible_in_tree() and not (include_self and guard == self)):
				_active.remove_at(i)
			else:
				# A report opened underneath a notice never takes its input.
				if not guard.get_parent().get_meta("nonmodal_window", false): return guard == self
				if front == null: front = guard
		return front == self
	func activate() -> void:
		if _was_visible:
			var current := get_viewport().gui_get_focus_owner()
			if current != null and not get_parent().is_ancestor_of(current): previous = weakref(current)
			_remove_active()
			_active.append(weakref(self))
		refresh()
	func refresh(preferred: Control = null) -> void:
		var modal := get_parent() as Control
		if not modal.is_visible_in_tree(): return
		var current := modal.get_viewport().gui_get_focus_owner()
		if not _was_visible:
			previous = weakref(current) if current != null and not modal.is_ancestor_of(current) else null
			_was_visible = true
			_active.append(weakref(self))
		if preferred != null: _preferred = weakref(preferred)
		var controls: Array[Control] = []
		_collect(modal,controls)
		for i in controls.size():
			controls[i].focus_next = controls[i].get_path_to(controls[(i+1)%controls.size()])
			controls[i].focus_previous = controls[i].get_path_to(controls[posmod(i-1,controls.size())])
		if not _is_front(): return
		if preferred != null and preferred in controls:
			preferred.grab_focus()
		elif not controls.is_empty() and (current == null or not modal.is_ancestor_of(current)):
			var remembered := _preferred.get_ref() as Control if _preferred != null else null
			if remembered in controls: remembered.grab_focus()
			else: controls[0].grab_focus()
	func _collect(node: Node, result: Array[Control]) -> void:
		if node.is_queued_for_deletion() or node is Window: return
		if node is Control:
			if not node.is_visible_in_tree(): return
			if node.focus_mode == Control.FOCUS_ALL and not (node is BaseButton and node.disabled):
				result.append(node)
		for child: Node in node.get_children(): _collect(child,result)
	func _input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and event.keycode == KEY_TAB and _is_front():
			# Rebuild links when affordability or dynamic choices change.
			refresh()


## Drop-in HBoxContainer for dialog actions whose long labels can wrap onto
## more rows. Children are moved into an inner flow in their original order.
class WrappingActions:
	extends HBoxContainer
	var _flow := HFlowContainer.new()
	func _init() -> void:
		_flow.name = "WrappedActions"
		_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(_flow)
		child_entered_tree.connect(func(child: Node) -> void:
			if child != _flow: _adopt.call_deferred())
	func _ready() -> void:
		_adopt.call_deferred()
	func _adopt() -> void:
		if not is_inside_tree(): return
		_flow.alignment = FlowContainer.ALIGNMENT_END if alignment == ALIGNMENT_END else FlowContainer.ALIGNMENT_BEGIN
		_flow.add_theme_constant_override("h_separation",get_theme_constant("separation"))
		_flow.add_theme_constant_override("v_separation",get_theme_constant("separation"))
		for child: Node in get_children():
			if child != _flow and child is Control: child.reparent(_flow,false)
		# The HBox now measures the flow's widest action, not the sum. Refit
		# panels after the temporary pre-adoption minimum and refresh focus
		# paths after reparenting; references to the buttons stay valid.
		var ancestor := get_parent()
		while ancestor != null:
			if ancestor is ResponsivePanel: ancestor._schedule_fit()
			var guard := ancestor.get_node_or_null("ModalFocusGuard") as ModalFocusGuard
			if guard == null: guard = ancestor.get_node_or_null("WindowFocusGuard") as ModalFocusGuard
			if guard != null: guard.refresh.call_deferred()
			ancestor = ancestor.get_parent()

## A panel that refits itself on resize, even before Main registers it with
## DisplayLayout.
class ResponsivePanel:
	extends PanelContainer
	var preferred_size := Vector2.ZERO
	var _fit_pending := false
	## Below this usable height (a sideways phone with its keyboard up) the
	## full title bar and margins leave a dialog no room for one text field.
	const SQUEEZED_HEIGHT := 240.0
	var _squeezed := false
	## Where the last fit centred a modal dialog. A dialog that has since been
	## dragged or placed by its owner keeps that place until it is shown again.
	var _centred := false
	var _centred_position := Vector2.ZERO
	## The size the last fit settled on (after the panel's own minimum).
	var _fitted_size := Vector2.ZERO
	var _in_fit := false
	## True once a report has been shown and placed. Its first showing opens
	## it in the middle of the usable rect, and it stays centred while its
	## content settles until it is moved or closed; afterwards it keeps its place.
	var _report_placed := false
	var _report_centring := false
	var _report_centred_position := Vector2.ZERO
	## Offsets when the report was last shown. A holder that gains its size
	## moves an anchored panel without changing these; a player's drag or an
	## owner's placement changes them, and such a report keeps its place.
	var _report_shown_offsets := Vector2(NAN, NAN)
	func _ready() -> void:
		if is_visible_in_tree(): _report_shown_offsets = Vector2(offset_left, offset_top)
		get_viewport().size_changed.connect(_schedule_fit)
		visibility_changed.connect(_visibility_changed)
		minimum_size_changed.connect(_schedule_fit)
		item_rect_changed.connect(_rect_changed)
		# The body sits in a ScrollContainer, which hides its height from this
		# panel's minimum; refit when the body's content changes.
		var chrome: Dictionary = get_meta("window_chrome",{})
		if chrome.has("body"): (chrome.body as Control).minimum_size_changed.connect(_schedule_fit)
		call_deferred("_initial_fit")
	## Another layout pass (DisplayLayout) may place this panel by its
	## preferred size while a dialog has grown to its content; refit if the
	## panel then runs past the usable rect.
	func _rect_changed() -> void:
		if _fit_pending or _in_fit or not is_inside_tree() or not is_visible_in_tree(): return
		var available := usable_rect()
		if not available.grow(-7.0).encloses(Rect2(position,size)): _schedule_fit()
		# A layout pass that reset the panel to its preferred size would
		# otherwise leave content-fitted windows scrolling until the next fit.
		elif _fitted_size != Vector2.ZERO and not size.is_equal_approx(_fitted_size) and get_meta("window_chrome",{}).has("body_scroll"): _schedule_fit()
	func _visibility_changed() -> void:
		# Each showing of a dialog starts centred again.
		if not is_visible_in_tree():
			_centred = false
			_report_centring = false
		elif not _report_placed:
			_report_shown_offsets = Vector2(offset_left, offset_top)
		_schedule_fit()
	## The rect a window must stay inside: a rect DisplayLayout or a test
	## assigned, else the host's safe/keyboard bounds, else the viewport.
	func usable_rect() -> Rect2:
		if has_meta("display_usable_rect"): return get_meta("display_usable_rect")
		var ancestor := get_parent()
		while ancestor != null:
			if "display_layout" in ancestor:
				var layout := ancestor.get("display_layout") as DisplayLayout
				if is_instance_valid(layout) and not layout.metrics.is_empty():
					if not layout.metrics_changed.is_connected(_on_metrics_changed):
						layout.metrics_changed.connect(_on_metrics_changed)
					return layout.logical_rect()
			ancestor = ancestor.get_parent()
		return get_viewport().get_visible_rect()
	func _on_metrics_changed(_metrics: Dictionary) -> void:
		_schedule_fit()
	func _exit_tree() -> void:
		if get_viewport().size_changed.is_connected(_schedule_fit):
			get_viewport().size_changed.disconnect(_schedule_fit)
	func _initial_fit() -> void:
		preferred_size = get_meta("preferred_size",size)
		set_meta("preferred_size",preferred_size)
		_fit()
	func _schedule_fit() -> void:
		if _fit_pending: return
		_fit_pending = true
		call_deferred("_fit")
	func _fit() -> void:
		_fit_pending = false
		if not is_inside_tree():
			return
		var available := usable_rect()
		var wanted := preferred_size if preferred_size != Vector2.ZERO else size
		var chrome: Dictionary = get_meta("window_chrome",{})
		var chrome_height := 0.0
		var content_height := 0.0
		var fit_content := chrome.has("body_scroll") and chrome.has("body")
		var modal := fit_content and _is_modal_dialog()
		var squeezed := modal and available.size.y < SQUEEZED_HEIGHT
		if squeezed != _squeezed:
			_squeezed = squeezed
			UIFactory._apply_dialog_chrome(self,squeezed or bool(get_meta("short_dialog_chrome",false)))
		if chrome.has("body_scroll"):
			var column := (chrome.body_scroll as Control).get_parent() as VBoxContainer
			chrome_height = get_theme_stylebox("panel").get_minimum_size().y
			var visible_children := 0
			for child: Control in column.get_children():
				if not child.visible: continue
				visible_children += 1
				if child != chrome.body_scroll: chrome_height += child.get_combined_minimum_size().y
			chrome_height += float(column.get_theme_constant("separation")) * maxi(0, visible_children - 1)
		if fit_content:
			# Every window and dialog shows its whole body, including fields
			# below the text, and grows past its preferred size up to the
			# usable rect. It scrolls only when the content really exceeds
			# that space.
			var scroll := chrome.body_scroll as ScrollContainer
			var body_min := (chrome.body as Control).get_combined_minimum_size()
			content_height = body_min.y
			wanted.y = maxf(wanted.y,ceilf(chrome_height+content_height))
			if scroll.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
				# A horizontally scrolling body hides its width from the panel's
				# minimum; widen to show it, leaving room for a vertical bar
				# when the height still cannot fit.
				var chrome_width := get_theme_stylebox("panel").get_minimum_size().x + scroll.get_theme_stylebox("panel").get_minimum_size().x
				var bar := scroll.get_v_scroll_bar().get_combined_minimum_size().x if chrome_height+content_height > available.grow(-8.0).size.y else 0.0
				wanted.x = maxf(wanted.x,ceilf(chrome_width+body_min.x+bar))
		var fitted := DisplayLayout.fit_window_rect(Rect2(position,wanted),available,44.0)
		# A modal dialog sits in the middle of the usable rect rather than
		# growing down from where its first, smaller size put it. One the
		# player dragged (or its owner placed) since the last fit stays put.
		# Report windows keep their own place and are only kept on screen.
		var moved := _centred and not position.is_equal_approx(_centred_position)
		# A centre-anchored report shown for the first time was laid out
		# against its holder's zero size, which leaves its corner, not its
		# middle, at the centre of the screen; open it in the middle instead.
		var first_report := not modal and not _report_placed and is_visible_in_tree() \
			and is_equal_approx(anchor_left,0.5) and is_equal_approx(anchor_top,0.5)
		if first_report:
			_report_placed = true
			var placed_meanwhile := _report_shown_offsets.is_finite() \
				and not Vector2(offset_left, offset_top).is_equal_approx(_report_shown_offsets)
			_report_centring = not placed_meanwhile
		elif _report_centring and not position.is_equal_approx(_report_centred_position):
			_report_centring = false
		if (modal and not moved) or (_report_centring and not modal):
			var centre := available.get_center() - fitted.size*0.5
			fitted = DisplayLayout.fit_window_rect(Rect2(centre.round(),fitted.size),available,44.0)
		if chrome.has("body_scroll"):
			var body_room := maxf(0.0,fitted.size.y-chrome_height)
			(chrome.body_scroll as Control).custom_minimum_size.y = minf(ceilf(content_height) if fit_content else 80.0,body_room)
		if chrome.has("body"):
			var narrow := fitted.size.x < 600.0
			for label: Label in (chrome.body as Control).find_children("*","Label",true,false):
				if not label.has_meta("report_original_wrap"):
					label.set_meta("report_original_wrap",label.autowrap_mode)
				label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if narrow else label.get_meta("report_original_wrap")
				_fit_row_label(label,chrome.body as Control,narrow,fitted.size.x)
		_in_fit = true
		position = fitted.position
		size = fitted.size
		if modal and not moved:
			# The panel's minimum may have kept it larger than the fitted rect.
			if not size.is_equal_approx(fitted.size):
				position = DisplayLayout.fit_window_rect(Rect2((available.get_center()-size*0.5).round(),size),available,44.0).position
			_centred = true
			_centred_position = position
		if _report_centring: _report_centred_position = position
		_fitted_size = size
		_in_fit = false
		# A shrinking body minimum is applied after this frame's size clamp;
		# lay the column out again against the final panel size.
		queue_sort()
	## Modal dialogs carry a ModalFocusGuard on an ancestor (see
	## contain_modal_focus) and are centred; report windows keep their place.
	func _is_modal_dialog() -> bool:
		var ancestor := get_parent()
		while ancestor != null:
			if ancestor.get_node_or_null("ModalFocusGuard") != null: return true
			ancestor = ancestor.get_parent()
		return false
	## A wrapped label that shares a row (HBox, Grid, flow or horizontal box)
	## has no width of its own and would shrink to one glyph per line. Keep
	## its longest unbreakable word on one line; multi-word captions still wrap
	## between words. Any minimum set by the window itself is kept as the base.
	func _fit_row_label(label: Label, body: Control, narrow: bool, window_width: float) -> void:
		var base := label.custom_minimum_size.x
		if label.has_meta("report_word_min") and is_equal_approx(base,float(label.get_meta("report_word_min"))):
			base = float(label.get_meta("report_base_min",0.0))
		var target := base
		if narrow and _in_row(label,body):
			var font := label.get_theme_font("font")
			var font_size := label.get_theme_font_size("font_size")
			var longest := 0.0
			for word: String in label.text.replace("\n"," ").replace("\t"," ").split(" ",false):
				longest = maxf(longest,font.get_string_size(word,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x)
			target = maxf(base,minf(ceilf(longest),floorf(window_width*0.5)))
		label.set_meta("report_base_min",base)
		label.set_meta("report_word_min",target)
		label.custom_minimum_size.x = target
	static func _in_row(label: Label, body: Control) -> bool:
		var ancestor := label.get_parent()
		while ancestor != null and ancestor != body:
			if ancestor is FlowContainer or (ancestor is GridContainer and (ancestor as GridContainer).columns > 1): return true
			if ancestor is BoxContainer and not (ancestor as BoxContainer).vertical: return true
			ancestor = ancestor.get_parent()
		return false

## Bring the text field being typed in back into view after its scroll area
## changed size, as it does when an on-screen keyboard rises.
static func reveal_edited_field(scroll: ScrollContainer) -> void:
	if not is_instance_valid(scroll) or not scroll.is_visible_in_tree(): return
	var field := scroll.get_viewport().gui_get_focus_owner()
	if not (field is LineEdit or field is TextEdit) or not scroll.is_ancestor_of(field): return
	# The new size reaches the scroll area's contents in the next layout pass.
	await scroll.get_tree().process_frame
	if is_instance_valid(scroll) and is_instance_valid(field) and field.has_focus() and scroll.is_ancestor_of(field): scroll.ensure_control_visible(field)


## Reports use the visible scroll width, not the overflowing body's width.
## A column reflow keeps every control and its signal connections.
static func report_scroll(node: Node) -> ScrollContainer:
	var ancestor := node.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer: return ancestor
		ancestor = ancestor.get_parent()
	return null

class ResponsiveColumns:
	extends BoxContainer
	var _scroll: ScrollContainer
	var _reflow_pending := false
	func _ready() -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_scroll = UIFactory.report_scroll(self)
		minimum_size_changed.connect(_queue_reflow)
		if _scroll != null:
			_scroll.resized.connect(_queue_reflow)
			_scroll.get_v_scroll_bar().visibility_changed.connect(_queue_reflow)
		_queue_reflow()
	func _queue_reflow() -> void:
		if _reflow_pending: return
		_reflow_pending=true
		_reflow.call_deferred()
	func _reflow() -> void:
		_reflow_pending=false
		if not is_instance_valid(_scroll): return
		var needed := float(get_theme_constant("separation"))*maxi(0,get_child_count()-1)
		for child in get_children():
			if child is Control and child.visible: needed += child.get_combined_minimum_size().x
		var available := _scroll.size.x
		var scrollbar := _scroll.get_v_scroll_bar()
		if scrollbar.is_visible_in_tree(): available -= scrollbar.size.x
		vertical = available < maxf(600.0,needed)

## Narrow financial/industry tables become labeled rows. The value and field
## nodes are moved, not copied; restoring width restores the grid.
class ResponsiveTable:
	extends GridContainer
	var has_headers := true
	var headings: Array[String] = []
	var narrow_width := 560.0
	var caption_width := 96.0
	var _original: Array[Control] = []
	var _cards: Array[Control] = []
	var _wide_columns := 1
	var _narrow := false
	var _scroll: ScrollContainer
	func _ready() -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_scroll = UIFactory.report_scroll(self)
		_capture.call_deferred()
	func _capture() -> void:
		_wide_columns = columns
		for child: Control in get_children(): _original.append(child)
		if has_headers:
			for index in _wide_columns: headings.append((_original[index] as Label).text)
		if _scroll != null:
			_scroll.resized.connect(_reflow)
			_scroll.get_v_scroll_bar().visibility_changed.connect(func() -> void: _reflow.call_deferred())
		_reflow()
	## Cards stay tracked while their window moves between layers (a reparent
	## sends tree_exiting to every descendant); freed cards are pruned here.
	func _fit_captions() -> void:
		if not is_inside_tree() or not is_instance_valid(_scroll): return
		for index in range(_cards.size()-1,-1,-1):
			if not is_instance_valid(_cards[index]): _cards.remove_at(index)
		var available := _scroll.size.x
		var scrollbar := _scroll.get_v_scroll_bar()
		if scrollbar.is_visible_in_tree(): available -= scrollbar.size.x
		for card: Control in _cards:
			for child: Node in card.get_children():
				var row := child as HBoxContainer
				if row == null or row.get_child_count() < 2: continue
				var caption := row.get_child(0) as Label
				var cell := row.get_child(1) as Control
				if not is_instance_valid(caption) or not is_instance_valid(cell): continue
				var longest_word := 0.0
				for word: String in caption.text.split(" "):
					longest_word = maxf(longest_word,caption.get_theme_font("font").get_string_size(word,HORIZONTAL_ALIGNMENT_LEFT,-1,UITheme.FONT_SMALL).x)
				caption.custom_minimum_size.x = maxf(ceilf(longest_word),minf(caption_width,available-cell.get_combined_minimum_size().x-row.get_theme_constant("separation")))
	func _reflow() -> void:
		if not is_inside_tree() or not is_instance_valid(_scroll) or _original.is_empty(): return
		var narrow := _scroll.size.x < narrow_width
		if narrow == _narrow:
			if narrow: _fit_captions()
			return
		_narrow = narrow
		if not narrow:
			for index in _original.size():
				var cell := _original[index]
				if not is_instance_valid(cell): continue
				if cell.get_parent() != self: cell.reparent(self,false)
				move_child(cell,mini(index,get_child_count()-1))
				if has_headers and index < _wide_columns: cell.show()
			var old_cards := _cards.duplicate()
			_cards.clear()
			for card: Variant in old_cards:
				if not is_instance_valid(card): continue
				if (card as Node).get_parent() == self: remove_child(card)
				(card as Node).queue_free()
			columns = _wide_columns
			return
		columns = 1
		var first := _wide_columns if has_headers else 0
		for index in first:
			if is_instance_valid(_original[index]): _original[index].hide()
		for start in range(first,_original.size(),_wide_columns):
			var card := VBoxContainer.new()
			card.add_theme_constant_override("separation",4)
			card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			add_child(card)
			_cards.append(card)
			for offset in _wide_columns:
				if start+offset >= _original.size(): break
				var cell := _original[start+offset]
				if not is_instance_valid(cell): continue
				var row := HBoxContainer.new()
				row.add_theme_constant_override("separation",8)
				card.add_child(row)
				if offset > 0 and offset < headings.size() and not headings[offset].is_empty():
					var caption := UIFactory.make_label(headings[offset],UITheme.FONT_SMALL,UITheme.TEXT_MUTED)
					caption.custom_minimum_size.x = 96.0
					row.add_child(caption)
				cell.reparent(row,false)
				cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				if cell is Label: cell.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_fit_captions.call_deferred()

class ResponsiveTileGrid:
	extends GridContainer
	var _wide_columns := 1
	var _scroll: ScrollContainer
	func _ready() -> void:
		_wide_columns = columns
		_scroll = UIFactory.report_scroll(self)
		if _scroll != null: _scroll.resized.connect(_reflow)
		_reflow.call_deferred()
	func _reflow() -> void:
		if not is_instance_valid(_scroll): return
		var narrow := _scroll.size.x < 560.0
		columns = 1 if narrow else _wide_columns
		for child: Control in get_children():
			if child.get_class() == "Control": child.visible = not narrow
