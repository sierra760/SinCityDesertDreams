# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Load City lists personal saves and automatic copies, followed by included cities.
class_name LoadDialog
extends Control

signal share_requested(path: String)
signal delete_requested(entry: Dictionary)
signal browse_requested
signal load_requested(path: String)
signal bundled_city_requested(path: String)
signal manual_load_requested(slot_id: String)
signal remote_load_requested(slot_id: String)
signal selection_changed
signal closed

var item_list: ItemList
var load_button: Button
var cancel_button: Button
var browse_button: Button
var share_button: Button
var delete_button: Button
var empty_label: Label
var details_label: Label
var sync_label: Label
var progress_label: Label
var manual_button: Button
var details_button: Button
var _details_box: VBoxContainer
var _selected_name: Label
var _short_phone := false
var _details_open := false
var _waiting := false
var _saves: Array[Dictionary] = []
## The credit a city carries when no mayor name was chosen.
const DEFAULT_MAYOR := "Mayor"
## How the background recovery copy is named in the list and its details.
const RECOVERY_LABEL := "Recovery copy (saved when the app went to the background)"
const DAMAGED_LABEL := "Damaged save"
const NEWER_LABEL := "Saved by a newer version of the game"
var panel: PanelContainer
## Paths in the order of the list rows.
var paths: PackedStringArray = PackedStringArray()


var _title_label: Label


func _init() -> void:
	name = "LoadDialog"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	visible = false


func _build() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.35)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var chrome := UIFactory.make_window_chrome("Load City")
	_title_label = chrome.title_label
	panel = chrome["root"]
	panel.name = "Panel"
	panel.set_meta("preferred_size", Vector2(600, 460))
	(chrome["close_button"] as Button).pressed.connect(close)
	var body: VBoxContainer = chrome["body"]
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	item_list = ItemList.new()
	item_list.name = "Saves"
	item_list.add_theme_constant_override("v_separation", UITheme.touch_row_padding(UITheme.BODY_FONT))
	item_list.custom_minimum_size = Vector2(0, 112)
	item_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	item_list.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	item_list.item_activated.connect(func(_i: int) -> void: confirm())
	item_list.item_selected.connect(func(index: int) -> void:
		selection_changed.emit()
		_show_details(index))
	sync_label = UIFactory.make_label("", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	sync_label.name = "SyncStatus"
	sync_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sync_label.hide()
	body.add_child(sync_label)
	body.add_child(item_list)
	details_label = UIFactory.make_label("", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	details_label.name = "SelectedSaveDetails"
	details_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_details_box = VBoxContainer.new()
	body.add_child(_details_box)
	_selected_name = UIFactory.make_heading("")
	_selected_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_selected_name.hide()
	_details_box.add_child(_selected_name)
	_details_box.add_child(details_label)
	manual_button = UIFactory.make_button("Load last manual save", "Return to the last time you chose Save")
	manual_button.name = "LoadManualSave"
	manual_button.hide()
	manual_button.pressed.connect(func() -> void:
		if not manual_button.disabled: manual_load_requested.emit(String(selected_entry().get("slot_id", ""))))
	_details_box.add_child(manual_button)
	progress_label = UIFactory.make_label("Downloading city… Cancel to keep your current city.", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	progress_label.name = "DownloadProgress"
	progress_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	progress_label.hide()
	body.add_child(progress_label)
	empty_label = UIFactory.make_label("No saved cities yet. Start a New City, or Browse for a .sc2d file.", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(empty_label)
	var row: HBoxContainer = chrome["actions"]
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 8)
	browse_button = UIFactory.make_button("Browse…", "Find a saved city in another folder")
	browse_button.pressed.connect(func(): browse_requested.emit())
	row.add_child(browse_button)
	details_button = UIFactory.make_button("Details…", "View details and actions for the selected city")
	details_button.hide()
	details_button.pressed.connect(func() -> void:
		_details_open = not _details_open
		_update_detail_layout()
		UIFactory.contain_modal_focus(self, details_button if _details_open else item_list))
	row.add_child(details_button)
	share_button = UIFactory.make_button("Share…", "Share the selected saved city as a playable .sc2d file")
	share_button.name = "ShareSave"
	share_button.disabled = true
	share_button.pressed.connect(func() -> void:
		var path := selected_path()
		if not share_button.disabled and not path.is_empty(): share_requested.emit(path))
	row.add_child(share_button)
	delete_button = UIFactory.make_button("Delete…", "Permanently delete the selected local save")
	delete_button.name = "DeleteSave"
	delete_button.disabled = true
	delete_button.pressed.connect(func() -> void:
		if not delete_button.disabled: delete_requested.emit(selected_entry()))
	row.add_child(delete_button)
	cancel_button = UIFactory.make_button("Cancel")
	cancel_button.pressed.connect(close)
	row.add_child(cancel_button)
	load_button = UIFactory.make_primary_button("Load")
	load_button.pressed.connect(confirm)
	row.add_child(load_button)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -300
	panel.offset_right = 300
	panel.offset_top = -170
	panel.offset_bottom = 170
	add_child(panel)
	WindowDrag.enable(chrome["title_bar"], panel)


## On short phones the list and selected city's details share the body.
## Browse and Load stay reachable without scrolling past the selection.
func set_short_phone(short: bool) -> void:
	if short == _short_phone: return
	_short_phone = short
	_details_open = false
	UIFactory.set_short_dialog_chrome(panel, short)
	_update_detail_layout()


func _update_detail_layout() -> void:
	var show_details := _short_phone and _details_open and not _saves.is_empty()
	_details_box.visible = not _saves.is_empty() and (not _short_phone or show_details)
	_selected_name.visible = show_details
	item_list.visible = not show_details
	browse_button.visible = not show_details
	details_button.visible = _short_phone and not _saves.is_empty()
	details_button.text = "City list" if show_details else "Details…"
	details_button.tooltip_text = "Return to the list of cities" if show_details else "View details and actions for the selected city"
	share_button.visible = not _short_phone or (show_details and not share_button.disabled)
	delete_button.visible = not _short_phone or (show_details and not delete_button.disabled)


## Fill personal save headers and optionally append included-city entries.
func refresh(saves: Array[Dictionary], included: Array[Dictionary] = []) -> void:
	var rows: Array[Dictionary] = saves.duplicate(true)
	for entry: Dictionary in included:
		var header := entry.duplicate(true)
		header["included_city"] = true
		rows.append(header)
	# Background sync notifications refresh an open list often. Identical rows
	# keep the current list, selection, scroll position and details as they are.
	if visible and rows == _saves and item_list.item_count == _saves.size(): return
	var identity := _selection_identity()
	var browsing := visible
	var scroll := item_list.get_v_scroll_bar().value
	item_list.clear()
	_saves = rows
	details_label.text = ""
	details_label.hide()
	paths = PackedStringArray()
	for h: Dictionary in _saves:
		if bool(h.get("damaged", false)):
			item_list.add_item("%s · %s" % [String(h.get("name", "?")), NEWER_LABEL if bool(h.get("newer", false)) else DAMAGED_LABEL])
			item_list.set_item_tooltip(item_list.item_count - 1, String(h.get("path", "")).get_file())
			paths.append(String(h.get("path", "")))
			continue
		if h.get("received_classic", false):
			item_list.add_item("%s · Received classic city" % String(h.get("name", "?")))
			paths.append(String(h.get("path", "")))
			continue
		if bool(h.get("included_city", false)):
			item_list.add_item("%s — Included city" % String(h.get("name", "?")))
			item_list.set_item_tooltip(item_list.item_count - 1, "Start with an included city. Save a personal copy to keep your changes.")
			paths.append(String(h.get("path", "")))
			continue
		# The city's name leads so a narrow list still shows which city it is;
		# a backup or recovery marker follows the short summary.
		var year := int(h.get("year", 0))
		var text := "%s · %s%s" % [String(h.get("name", "?")),
			("%d · " % year) if year > 0 else "", SaveDialog.count_summary(h)]
		if String(h.get("stage", SaveFormat.STAGE_PLAY)) == SaveFormat.STAGE_EDITING:
			text = "%s · unfounded map" % String(h.get("name", "?"))
		if bool(h.get("suspended_recovery", false)):
			text += " · " + RECOVERY_LABEL
		elif bool(h.get("automatic_backup", false)):
			text += " · Automatic backup"
		elif bool(h.get("autosave", false)):
			text += " · Autosave" + (" · not in your save yet" if bool(h.get("autosave_unsaved", false)) else "")
		if bool(h.get("cloud_owned", false)):
			if not String(h.get("conflict_origin", "")).is_empty(): text += " · " + conflict_text(h)
			elif bool(h.get("pending_download", false)): text += " · In iCloud"
			elif _different_manual(h): text += " · Continuation"
		item_list.add_item(text)
		item_list.set_item_tooltip(item_list.item_count - 1, "%s\n%s\nsaved %s" % [text, ("" if h.get("cloud_owned", false) else String(h.get("path", "")).get_file()), saved_text(h)])
		paths.append(String(h.get("path", "")))
	empty_label.visible = _saves.is_empty()
	load_button.disabled = true
	share_button.disabled = true
	delete_button.disabled = true
	manual_button.hide()
	if not _saves.is_empty():
		var next := 0
		for i in _saves.size():
			if _entry_identity(_saves[i]) == identity: next = i
		if browsing:
			item_list.select(next)
			_show_details(next)
		else:
			select(next)
	_update_detail_layout()
	if browsing:
		# Selection and the viewport are independent: the player may be
		# browsing far from the selected row when a sync update arrives.
		item_list.force_update_list_size()
		item_list.get_v_scroll_bar().value = scroll


func open(saves: Array[Dictionary], included: Array[Dictionary] = [], received_only: bool = false) -> void:
	_title_label.text = "Import Received" if received_only else "Load City"
	browse_button.visible = not received_only
	empty_label.text = "No received classic cities are waiting to import." if received_only else "No saved cities yet. Start a New City, or Browse for a .sc2d file."
	_details_open = false
	set_waiting(false)
	refresh(saves, included)
	visible = true
	var empty_focus := browse_button if browse_button.visible else cancel_button
	UIFactory.contain_modal_focus(self, empty_focus if _saves.is_empty() else item_list)


func close() -> void:
	if not visible:
		return
	visible = false
	set_waiting(false)
	closed.emit()


func is_open() -> bool:
	return visible


func select(index: int) -> void:
	if index >= 0 and index < item_list.item_count:
		item_list.select(index)
		_show_details(index)
		# Keep programmatically selected saves reachable in a long list.
		item_list.ensure_current_is_visible()


func selected_path() -> String:
	var sel := item_list.get_selected_items()
	if sel.is_empty():
		return ""
	return paths[sel[0]]


func confirm() -> void:
	if _waiting or load_button.disabled: return
	var entry := selected_entry()
	if bool(entry.get("pending_download", false)):
		remote_load_requested.emit(String(entry.get("slot_id", "")))
		return
	var path := selected_path()
	if path.is_empty():
		return
	var index := item_list.get_selected_items()[0]
	visible = false
	if bool(_saves[index].get("included_city", false)):
		bundled_city_requested.emit(path)
	else:
		load_requested.emit(path)
	closed.emit()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		close()
		accept_event()


## When a save was written, in local time without seconds. Headers from the
## save list carry `saved_at`; others fall back to their stored date text.
static func saved_text(header: Dictionary) -> String:
	var saved_at: Variant = header.get("saved_at", null)
	if typeof(saved_at) in [TYPE_INT, TYPE_FLOAT] and int(saved_at) > 0:
		var bias := int(Time.get_time_zone_from_system().get("bias", 0))
		var local := Time.get_datetime_dict_from_unix_time(int(saved_at) + bias * 60)
		return "%04d-%02d-%02d %02d:%02d" % [local.year, local.month, local.day, local.hour, local.minute]
	return String(header.get("date_text", ""))


func _show_details(index: int) -> void:
	if index < 0 or index >= _saves.size(): return
	var header := _saves[index]
	_selected_name.text = String(header.get("name", "?"))
	load_button.text = "Import" if header.get("received_classic", false) else "Load"
	load_button.accessibility_name = load_button.text
	if header.get("received_classic", false):
		delete_button.disabled = true
		share_button.disabled = true
		manual_button.hide()
		details_label.text = "Received classic city. Import it to start playing."
		details_label.show()
		load_button.disabled = _waiting
		_update_detail_layout()
		return
	var included := bool(header.get("included_city", false))
	var cloud := bool(header.get("cloud_owned", false))
	delete_button.disabled = _waiting or included or cloud or String(header.get("path", "")).is_empty()
	if included: delete_button.tooltip_text = "Included cities are part of the game."
	elif cloud: delete_button.tooltip_text = "Delete is available for local saves. This copy is in the iCloud library."
	else: delete_button.tooltip_text = "Permanently delete the selected local save"
	if bool(header.get("damaged", false)):
		_show_damaged(header)
		_update_detail_layout()
		return
	share_button.disabled = _waiting or included or String(header.get("path", "")).is_empty()
	manual_button.visible = cloud and _different_manual(header)
	manual_button.disabled = _waiting
	_update_detail_layout()
	var filename := String(header.get("path", "")).get_file()
	if included:
		details_label.text = "Included city — make it your own, then save a personal copy.\nFile: %s" % filename
		details_label.show()
		load_button.disabled = _waiting
		return
	var date := saved_text(header)
	var stage := "Unfounded map" if String(header.get("stage", SaveFormat.STAGE_PLAY)) == SaveFormat.STAGE_EDITING else "Founded city"
	var year := int(header.get("year", 0))
	var summary := stage + (" · Year %d" % year if year > 0 else "")
	summary += " · " + SaveDialog.count_summary(header)
	var mayor := String(header.get("mayor", ""))
	# The default credit "Mayor" says nothing; show only a chosen mayor name.
	var mayor_line := "" if mayor.is_empty() or mayor == DEFAULT_MAYOR else "Mayor: %s\n" % mayor
	var file_line := "" if cloud else "File: %s\n" % filename
	details_label.text = "%s%sSaved: %s\n%s" % [mayor_line, file_line, date if not date.is_empty() else "date unavailable", summary]
	if cloud:
		if not String(header.get("conflict_origin", "")).is_empty(): details_label.text += "\n" + conflict_text(header) + " — both versions are kept."
		elif _different_manual(header): details_label.text += "\nContinuation — includes changes after your last manual save."
		details_label.text += "\n" + sync_text({"state": header.get("sync_state", "pending")})
	if bool(header.get("suspended_recovery", false)):
		details_label.text = RECOVERY_LABEL + " — save under a new name to keep it.\n" + details_label.text
	elif bool(header.get("automatic_backup", false)):
		details_label.text = "Automatic backup — save under a new name to keep it.\n" + details_label.text
	elif bool(header.get("autosave", false)):
		details_label.text = autosave_text(header) + "\n" + details_label.text
	details_label.show()
	load_button.disabled = _waiting


## What an autosave row holds compared with the city's own save.
static func autosave_text(header: Dictionary) -> String:
	if not bool(header.get("autosave_unsaved", false)):
		return "Autosave — older than your last save of this city. Loading it leaves that save as it is; Save asks for a name."
	if String(header.get("autosave_manual", "")).is_empty():
		return "Autosave of a city with no save of its own. Load it, then save it under a name to keep it."
	return "Autosave — holds progress made after your last save. Loading it does not replace your save until you choose Save."


## A saved city that cannot be opened stays listed, with what to do next.
func _show_damaged(header: Dictionary) -> void:
	share_button.disabled = true
	manual_button.hide()
	load_button.disabled = true
	var filename := String(header.get("path", "")).get_file()
	if bool(header.get("newer", false)):
		details_label.text = "%s. Update the game to open this city.\nFile: %s" % [NEWER_LABEL, filename]
	else:
		details_label.text = "This saved city can't be read. The file may have been cut short by a crash or a full disk.\n%s\nFile: %s" % [
			"Look for an Autosave entry with this city's name." if bool(header.get("autosave_hint", false)) else "No autosave of this city was found.", filename]
	details_label.show()


func selected_entry() -> Dictionary:
	var selected := item_list.get_selected_items()
	return {} if selected.is_empty() else _saves[selected[0]].duplicate(true)

func _selection_identity() -> String:
	return _entry_identity(selected_entry())

static func _entry_identity(entry: Dictionary) -> String:
	var id := String(entry.get("slot_id", ""))
	return "slot:" + id if not id.is_empty() else ("included:" if entry.get("included_city", false) else "file:") + String(entry.get("path", ""))


static func _different_manual(entry: Dictionary) -> bool:
	var manual := String(entry.get("manual_sha256", ""))
	return not manual.is_empty() and manual != String(entry.get("continuation_sha256", ""))

func set_waiting(waiting: bool) -> void:
	_waiting = waiting
	progress_label.visible = waiting
	browse_button.disabled = waiting
	if not selected_entry().is_empty(): _show_details(item_list.get_selected_items()[0])
	if waiting: cancel_button.grab_focus()

func set_sync_status(status: Dictionary) -> void:
	sync_label.visible = bool(status.get("supported", false))
	sync_label.text = sync_text(status)

static func sync_text(status: Dictionary) -> String:
	match String(status.get("state", "")):
		"synced": return "Up to date"
		"syncing", "verifying_account", "pending_download", "zone_missing", "record_missing": return "Syncing"
		"pending", "local": return "Saved on this device — sync pending"
		"disabled": return "iCloud saves are off. Your files stay on this device."
		"quota": return "iCloud unavailable — storage is full. Free iCloud space to resume syncing."
		"signed_out": return "iCloud unavailable — sign in to iCloud in your device settings."
		"permission": return "iCloud unavailable — check iCloud access in your device settings."
		"zone_deleted": return "iCloud saves were deleted in Settings. Turn iCloud saves off and on again to upload this device's cities."
		"local_only": return "A local save is available in Load City; it has not synced."
		"unreadable": return "Up to date, except one city this version of the game cannot open."
		"local_io": return "iCloud sync pending — check free space on this device."
	return "iCloud unavailable. Your local cities can still be loaded."


static func conflict_text(entry: Dictionary) -> String:
	var device := "Saved copy"
	match String(entry.get("source_device_label", "")):
		"macOS": device = "Mac"
		"iOS": device = "iPhone or iPad"
	var date := saved_text(entry)
	return "Conflict copy · %s · %s" % [device, date if not date.is_empty() else "date unavailable"]
