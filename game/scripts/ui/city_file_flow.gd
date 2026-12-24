# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The city's file workflow: the New, Load, Save, Import and Share dialogs
## and file pickers, the save-before-leaving prompt, quitting, and writing
## named saves, the rotating autosaves and the background recovery copy.
class_name CityFileFlow
extends Node

const BundledCities := preload("res://scripts/io/bundled_cities.gd")
const AUTOSAVE_NAME := "autosave"
const AUTOSAVE_DIR := "user://autosaves"
## Rotating autosaves kept for each city.
const AUTOSAVE_COPIES := 3
## Rotating autosaves kept in all; the oldest copies of other cities go first.
const AUTOSAVE_FILE_LIMIT := 24
## The Settings choices, in minutes between autosaves (0: off).
const AUTOSAVE_INTERVALS: Array[int] = [0, 5, 10, 15]
## How many of the most recent autosaves the title reads to make its offer.
const CONTINUE_SCAN := 6
## Which unnamed cities' autosaves a named save has overtaken, and the
## rotation the background recovery copy belongs to.
const AUTOSAVE_LEDGER := AUTOSAVE_DIR + "/saved.json"
const CLOUD_STORE_ROOT := "user://cloud-saves"
## Shown when a close request has to wait for an open window.
const QUIT_WAITING_MESSAGE := "Close the open window to quit."

var _file_picker := SystemFilePicker.new()
var show_file_picker: Callable = _file_picker.open
## True while a file picker owns input.
var picker_modal := false
var _host: GameHost
var _share_return_path := ""
## A native close request that arrived while a dialog owned input.
var _quit_waiting := false
var _saved_content: Dictionary = {}
## The freshly generated (or reset) unfounded map, before any player edits.
## Regenerating land that still matches it asks nothing.
var _generated_content: Dictionary = {}
var _pending_city_action: StringName = &""
var _after_save_action: StringName = &""
var _save_name_submitted := false
var _failed_save_name := ""
## The city this session loaded from, or wrote to, the background recovery
## copy. Only that city's named save supersedes the copy: another session's
## (possibly newer) copy of a city with the same name is never deleted.
var _recovery_city: WeakRef = null
var _recovery_path := ""
var _recovery_revision := ""
var _recovery_announced: Dictionary = {}
var _manual_city: WeakRef
var _manual_revision_path := ""
var _manual_revision := ""
var _failed_continue: Dictionary = {}
var _received_only := false
## A recovered city that has never been saved under a name: its recovery copy
## is the only one on disk and is kept until the city is saved.
var _unsaved_recovery_city: WeakRef = null
## The open city as its last autosave holds it ({} when none this session).
var _autosaved_content: Dictionary = {}
## A snapshot already taken for the autosave being written.
var _autosave_pending: Dictionary = {}
var _autosave_early := false
## Engine milliseconds when the autosave interval began; -1 starts it afresh.
var _autosave_since := -1
## The city the rotation state below belongs to. Founding keeps the city
## object, so a terrain draft and the city founded on it share one rotation.
var _autosave_city: WeakRef = null
## Rotation name of an open city that has no named save.
var _autosave_token := ""
## Autosaves written for the open city in this session since its last named
## save: path -> write order. These are what Don't Save declines.
var _autosave_written: Dictionary = {}
var _autosave_order := 0
## The autosave the open city was loaded from.
var _autosave_lineage := PackedStringArray()
## When the copy the open city came back from was written (0 when none).
var _autosave_opened_at := 0
## The named save that copy belongs to.
var _autosave_home := ""
## Copies this session neither writes over nor removes: the one the city was
## opened from and the newest one an earlier session left. Worked out when
## first needed; a named save made in this session releases them.
var _autosave_kept := PackedStringArray()
var _autosave_kept_group := ""
var _autosave_saved_here := false
## Copies declined with Don't Save. They go once their city is closed or
## another takes its place, and stay if the player stays.
var _autosave_declined := PackedStringArray()
var _autosave_declined_city: WeakRef = null
## Engine milliseconds when the newest copy took its place in the rotation.
var _autosave_slot_msec := -1
var _last_autosave := ""
var _autosave_failure_shown := false
var _autosave_options: WeakRef = null
## A city file from outside the game: waiting for a quiet moment, then the
## one the leave prompt is deciding about.
var _external_waiting := ""
var _external_path := ""
var _cloud_load_intent: Dictionary = {}
var _cloud_refresh_queued := false
var _last_sync_rows_key: Array = []


func _init(host: GameHost) -> void:
	_host = host
	name = "CityFiles"


func open_new_city_dialog() -> void:
	var dialog := _host.new_city_dialog
	if dialog.is_open(): return
	if _host.title_screen.visible: _host.window_manager.close_all()
	_host.modal_layer.move_child(dialog, _host.modal_layer.get_child_count() - 1)
	_host.push_modal()
	dialog.open()


func open_load_dialog(received_only: bool = false) -> void:
	var dialog := _host.load_dialog
	if dialog.is_open(): return
	if _host.title_screen.visible: _host.window_manager.close_all()
	_host.modal_layer.move_child(dialog, _host.modal_layer.get_child_count() - 1)
	_host.push_modal()
	dialog.set_sync_status(_host.cloud_saves.coordinator.status())
	_received_only = received_only
	if received_only:
		dialog.open(_received_entries(), [], true)
	else:
		dialog.open(_load_entries(), BundledCities.entries())
		_host.cloud_saves.coordinator.refresh(&"visible")


func _load_entries() -> Array[Dictionary]:
	var saves := SaveFormat.list_library()
	saves.append_array(_received_entries())
	var manual_headers: Dictionary = {}
	for row in saves:
		if row.get("damaged", false):
			row["autosave_hint"] = not autosave_files("city-" + String(row["path"]).get_file().get_basename()).is_empty()
		manual_headers[CloudSaveStore.path_key(row.path)] = row
	SaveFormat.recover_interrupted_saves(autosave_path().get_base_dir())
	var backup := SaveFormat.read_library_row(autosave_path()) if FileAccess.file_exists(autosave_path()) else {}
	if not backup.is_empty():
		backup["automatic_backup"] = true
		saves.append(backup)
	saves.append_array(autosave_entries(manual_headers))
	for path in [application_recovery_path(), application_recovery_fallback_path()]:
		var recovery := SaveFormat.read_library_row(path) if FileAccess.file_exists(path) else {}
		if not recovery.is_empty():
			recovery["suspended_recovery"] = true
			saves.append(recovery)
	saves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["saved_at"]) > int(b["saved_at"]))
	return _host.cloud_saves.coordinator.library_entries(saves)


func _received_entries() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for path in MobilePlatform.received_classic_cities(_host.incoming_environment):
		entries.append({"path": path, "name": path.get_file().get_basename(),
			"received_classic": true, "saved_at": FileAccess.get_modified_time(path)})
	return entries


func connect_cloud_library() -> void:
	var service := _host.cloud_saves.coordinator
	service.library_changed.connect(_queue_cloud_refresh)
	service.status_changed.connect(_sync_status_changed)
	_host.load_dialog.remote_load_requested.connect(_request_cloud_load)
	_host.load_dialog.manual_load_requested.connect(restore_last_manual_save)
	_host.load_dialog.selection_changed.connect(_cancel_cloud_load)
	_host.load_dialog.closed.connect(func() -> void:
		_cancel_cloud_load()
		service.refresh(&"hidden"))


func _sync_status_changed(status: Dictionary) -> void:
	_host.load_dialog.set_sync_status(status)
	var options := _host.windows.get("options") as OptionsWindow
	if options != null: options.set_sync_status(status)
	# Rows depend on the account and library, not on retry timing or counts;
	# library_changed covers content changes.
	var key := [status.get("state", ""), status.get("owner", ""), status.get("epoch", 0)]
	if key == _last_sync_rows_key: return
	_last_sync_rows_key = key
	_queue_cloud_refresh()


func _queue_cloud_refresh() -> void:
	if _cloud_refresh_queued: return
	_cloud_refresh_queued = true
	_refresh_cloud_library.call_deferred()


func _refresh_cloud_library() -> void:
	_cloud_refresh_queued = false
	var status := _host.cloud_saves.coordinator.status()
	# What Continue opens can change when sync finishes behind the title.
	if _host.title_screen.visible and not _host.in_game and not _host.loading_screen.visible and status.state != "syncing": refresh_continue_offer()
	if not _host.load_dialog.is_open() or _received_only: return
	if not _cloud_load_intent.is_empty() and not _valid_cloud_intent(_cloud_load_intent): _cancel_cloud_load()
	_host.load_dialog.set_sync_status(status)
	_host.load_dialog.refresh(_load_entries(), BundledCities.entries())
	if _cloud_load_intent.is_empty(): return
	var entry := _cloud_entry(_cloud_load_intent.slot_id)
	if entry.is_empty():
		_cancel_cloud_load()
		return
	if entry.get("download_failed", false):
		_cancel_cloud_load()
		return
	if not entry.get("path", "").is_empty():
		var intent := _cloud_load_intent.duplicate(true)
		_cancel_cloud_load()
		_host.load_dialog.close()
		_host.run_loading("Loading city…", String(entry.get("name", "City")), _load_cloud_intent.bind(intent))
	elif not String(status.get("error", "")).is_empty():
		_cancel_cloud_load()


func _cloud_entry(id: String) -> Dictionary:
	for entry in _host.cloud_saves.coordinator.library_entries([]):
		if entry.get("slot_id", "") == id: return entry
	return {}


func _valid_cloud_intent(intent: Dictionary) -> bool:
	var status := _host.cloud_saves.coordinator.status()
	return not intent.get("owner", "").is_empty() and status.owner == intent.owner and status.epoch == intent.epoch and status.enabled


func _request_cloud_load(id: String) -> void:
	var service := _host.cloud_saves.coordinator
	var status := service.status()
	if not service.select_download(id, status.owner, status.epoch): return
	_cloud_load_intent = {"slot_id": id, "owner": status.owner, "epoch": status.epoch}
	_host.load_dialog.set_waiting(true)


func _cancel_cloud_load() -> void:
	_cloud_load_intent = {}
	_host.cloud_saves.coordinator.cancel_selected_download()
	_host.load_dialog.set_waiting(false)


func _load_cloud_intent(intent: Dictionary) -> bool:
	# A completion may arrive on the final draw boundary, before _process.
	_host.cloud_saves.coordinator.advance(Time.get_ticks_msec())
	if not _valid_cloud_intent(intent): return false
	var entry := _cloud_entry(intent.slot_id)
	var path := String(entry.get("path", ""))
	if path.is_empty(): return false
	return await _host.session.load_during_loading(path, CitySession.LoadSource.PERSONAL, _cloud_load_still_allowed.bind(intent, path))


func _cloud_load_still_allowed(intent: Dictionary, path: String) -> bool:
	_host.cloud_saves.coordinator.advance(Time.get_ticks_msec())
	return _valid_cloud_intent(intent) and _cloud_entry(intent.slot_id).get("path", "") == path


func load_selected_path(path: String) -> void:
	_load_entry(_host.load_dialog.selected_entry(), path)


func request_save_deletion(entry: Dictionary) -> void:
	if not _host.load_dialog.is_open() or _host.notice_dialog.is_open(): return
	if entry.get("included_city", false) or entry.get("cloud_owned", false): return
	var path := String(entry.get("path", ""))
	if not valid_recovery_destination(path) and not is_managed_recovery_path(path): return
	var digest := FileAccess.get_sha256(path)
	if digest.is_empty():
		_refresh_after_save_deletion()
		_host.notices.show("Cannot Delete Save", "This file is missing or could not be read.")
		return
	var body := "Permanently delete this local save of %s?\n\n%s\n\nOther copies are kept." % [String(entry.get("name", "this city")), path.get_file()]
	if _is_open_save(path): body += "\nThe open city will stay in play as an unsaved city."
	_host.notices.queue("Delete Saved City?", body, [["Cancel", &"cancel"], ["Delete", &"delete"]],
		func(choice: StringName) -> void:
			if choice == &"delete" and _host.load_dialog.is_open(): _delete_save(path, digest))


func _delete_save(path: String, digest: String) -> void:
	var problem := ""
	if FileAccess.get_sha256(path) != digest:
		problem = "The file changed or was removed. Select it again to delete the current copy."
	elif DirAccess.remove_absolute(path) != OK:
		problem = "The file could not be deleted. Check its permissions and try again."
	else:
		if _is_open_save(path):
			_host.save_path = ""
			forget_saved()
		_autosave_written.erase(path)
		if _last_autosave == path: _last_autosave = ""
		if _recovery_path == path:
			_recovery_path = ""
			_recovery_revision = ""
			_recovery_city = null
			_unsaved_recovery_city = null
		if is_tracked_application_recovery_path(path):
			clear_recovery_destination()
			_host.cloud_saves.store.clear_application_recovery()
	_refresh_after_save_deletion()
	if not problem.is_empty(): _host.notices.show("Cannot Delete Save", problem)


func _is_open_save(path: String) -> bool:
	return _host.in_game and not _host.save_path.is_empty() \
		and CloudSaveStore.path_key(_host.save_path) == CloudSaveStore.path_key(path)


func _refresh_after_save_deletion() -> void:
	refresh_continue_offer()
	var dialog := _host.load_dialog
	dialog.refresh(_load_entries(), BundledCities.entries())
	UIFactory.contain_modal_focus(dialog, dialog.browse_button if dialog.paths.is_empty() else dialog.item_list)


## Open one Load City row, or the copy the title offers to continue.
func _load_entry(entry: Dictionary, path: String) -> void:
	if entry.get("received_classic", false):
		_host.run_loading("Importing classic city…", path.get_file(), _import_external_classic.bind(path))
	elif entry.get("cloud_owned", false):
		var status := _host.cloud_saves.coordinator.status()
		var intent := {"slot_id": entry.slot_id, "owner": status.owner, "epoch": status.epoch}
		_host.run_loading("Loading city…", String(entry.get("name", "City")), _load_cloud_intent.bind(intent))
	elif not autosave_group(path).is_empty():
		_host.run_loading("Loading city…", String(entry.get("name", "City")), load_autosave.bind(path))
	else:
		_host.run_loading("Loading city…", path.get_file(), _host.session.load_during_loading.bind(path))


func restore_last_manual_save(id: String) -> void:
	var status := _host.cloud_saves.coordinator.status()
	var intent := {"slot_id": id, "owner": status.owner, "epoch": status.epoch}
	var entry := _cloud_entry(id)
	if not _valid_cloud_intent(intent) or entry.get("manual", {}).is_empty(): return
	_host.load_dialog.close()
	_host.run_loading("Loading last manual save…", String(entry.get("name", "City")), _restore_cloud_manual.bind(intent))


func _restore_cloud_manual(intent: Dictionary) -> Error:
	_host.cloud_saves.coordinator.advance(Time.get_ticks_msec())
	if not _valid_cloud_intent(intent): return ERR_UNAUTHORIZED
	var error := _host.cloud_saves.restore_selected_manual(intent.slot_id, intent.owner, intent.epoch)
	if error != OK: _host.notices.show("Cannot Load", "The last manual save could not be restored. Your current city is still open.")
	return error


## Write a share copy without changing the manual save path/checkpoint.
func prepare_city_share(path: String = "") -> Dictionary:
	if path.is_empty() and _host.sim.is_mayor_dismissed(): return {"ok": false, "error": "The mayor has been removed from office."}
	if not path.is_empty(): return CityShare.copy_saved(path)
	if not _host.in_game: return {"ok":false,"error":"Open a city before sharing it."}
	var editing := _host.stage == GameHost.Stage.EDITING
	return CityShare.create_current(_host.sim.city,_host.sim.snapshot() if _host.stage == GameHost.Stage.PLAY else {},SaveFormat.STAGE_EDITING if editing else SaveFormat.STAGE_PLAY,_host.session.save_generator(),CityShare.DIRECTORY,_host.explore_progress_snapshot())


## Reopen the Load browser on the save a share started from.
func restore_share_browser() -> void:
	var previous := _share_return_path
	_share_return_path = ""
	if previous.is_empty(): return
	open_load_dialog()
	var index := _host.load_dialog.paths.find(previous)
	if index >= 0: _host.load_dialog.select(index)


func request_city_share(path: String = "") -> void:
	var host := _host
	if host.loading_screen.visible or host.share_dialog.visible or picker_modal: return
	var from_browser := host.load_dialog.visible and not path.is_empty()
	if not from_browser and (host.modal_depth > 0 or not host.in_game): return
	# Settings is not modal; it steps aside rather than silently refusing Share.
	if host.window_manager.is_open("options"): host.window_manager.windows["options"].close()
	if from_browser:
		_share_return_path = path
		host.load_dialog.close()
	var prepared: Variant = await host.run_loading("Preparing city to share…","Making a separate playable city copy.",prepare_city_share.bind(path))
	if not prepared is Dictionary or not bool(prepared.get("ok",false)):
		restore_share_browser()
		host.notices.show("Cannot Share",String(prepared.get("error","The city copy could not be prepared.")) if prepared is Dictionary else "The city copy could not be prepared.")
		return
	host.modal_layer.move_child(host.share_dialog,host.modal_layer.get_child_count()-1)
	host.push_modal()
	host.share_dialog.open(prepared)


func open_save_dialog() -> void:
	if _host.sim.is_mayor_dismissed(): return
	var dialog := _host.save_dialog
	if not _host.in_game or dialog.is_open():
		return
	_host.modal_layer.move_child(dialog, _host.modal_layer.get_child_count() - 1)
	_host.push_modal()
	var save_path := _host.save_path
	dialog.open(_failed_save_name if not _failed_save_name.is_empty() else (save_path.get_file().get_basename() if not save_path.is_empty() else _host.sim.city.name), {"population": _host.sim.stats.total_population() if _host.stage == GameHost.Stage.PLAY else 0, "tourists": _host.sim.stats.tourists if _host.stage == GameHost.Stage.PLAY else 0, "count_schema": 1})


func open_import_dialog() -> void:
	var count := MobilePlatform.received_classic_cities(_host.incoming_environment).size()
	if count == 0:
		_open_file_picker(SystemFilePicker.Kind.CLASSIC_CITY)
		return
	_host.notices.queue("Import Classic City", "%d received %s ready to import." % [count, "city is" if count == 1 else "cities are"],
		[["Cancel", &"cancel"], ["Browse Files", &"browse"], ["Import Received", &"received"]],
		func(choice: StringName) -> void:
			if choice == &"received": open_load_dialog(true)
			elif choice == &"browse": _open_file_picker(SystemFilePicker.Kind.CLASSIC_CITY))


func open_native_load_dialog() -> void:
	_open_file_picker(SystemFilePicker.Kind.SAVED_CITY)


func _open_file_picker(kind: SystemFilePicker.Kind) -> void:
	if picker_modal or _host.loading_screen.visible: return
	var from_load := kind == SystemFilePicker.Kind.SAVED_CITY and _host.load_dialog.is_open()
	_host.push_modal()
	picker_modal = true
	if from_load: _host.load_dialog.close()
	var error: Error = show_file_picker.call(kind, get_window(), _file_picked.bind(kind, from_load))
	if error != OK: _file_picked("", error, false, kind, from_load)


func _file_picked(path: String, error: Error, temporary: bool, kind: SystemFilePicker.Kind, from_load: bool) -> void:
	picker_modal = false
	_host.pop_modal()
	if _quit_waiting:
		if temporary and not path.is_empty(): SystemFilePicker.remove_temporary_copy(path)
		resume_waiting_quit()
		return
	if error != OK:
		if from_load: open_load_dialog()
		var message := "The system file picker couldn't open. Please try again." if path.is_empty() else "%s couldn't be read." % path.get_file()
		_host.notices.show("Cannot Open File", message)
		return
	if path.is_empty():
		if from_load: _host.run_loading("Finding saved cities…","Reading your saved-city list.",open_load_dialog)
		return
	var importing := kind == SystemFilePicker.Kind.CLASSIC_CITY
	var title := "Importing classic city…" if importing else "Loading city…"
	_host.run_loading(title, path.get_file(), _load_picked_city.bind(path, importing, temporary))


func _load_picked_city(path: String, importing: bool, temporary: bool) -> bool:
	var loaded: bool
	if importing: loaded = _host.session.import_city(path)
	else: loaded = await _host.session.load_during_loading(path, CitySession.LoadSource.BROWSED)
	if temporary: SystemFilePicker.remove_temporary_copy(path)
	return loaded


func quit_game() -> void:
	raise_window_for_prompt()
	# The recall notice returns whenever it is dismissed, so a close that waited
	# for it would wait for ever. The removed mayor's city cannot be saved;
	# quit now unless a load or file picker is still at work.
	if _host.in_game and _host.sim.is_mayor_dismissed() and not picker_modal and not _host.loading_screen.visible \
			and not _host.load_dialog.is_open():
		_quit_now()
		return
	# A native close (Cmd+Q, the window's close button) can arrive while a
	# dialog, file picker or covered save owns input. Do not nest another
	# prompt or interrupt that work; resume the normal close flow when it ends.
	if _city_action_blocked() and _pending_city_action.is_empty() and _after_save_action.is_empty():
		# Close the game's forms. A system picker must finish on its own.
		_close_simple_dialogs()
		if not _city_action_blocked():
			request_city_action(&"quit")
			return
		_quit_waiting = true
		# The player is told why the close waits instead of nothing.
		if _host.is_casino_open(): _host.casino_overlay.say(CasinoLines.QUIT_SEATED)
		else: _host.show_message(QUIT_WAITING_MESSAGE)
		return
	request_city_action(&"quit")


## A close from the Dock, the taskbar or an OS logout can reach a minimized or
## background window. When a prompt may follow (a city is open, or a dialog
## holds the close), restore and raise the window first so the question is
## visible instead of the app seeming to refuse to quit. Returns the window
## mode restored from minimized, or -1.
func raise_window_for_prompt() -> int:
	if not (_host.in_game or _city_action_blocked()): return -1
	var layout: DisplayLayout = _host.display_layout
	var restored := layout.restore_from_minimized() if is_instance_valid(layout) else -1
	if is_inside_tree() and DisplayServer.get_name() != "headless":
		var window := get_window()
		if window != null and not window.has_focus():
			window.move_to_foreground()
			window.request_attention()
	return restored


## Close the dialogs that only gather a choice (New City and its terrain
## chooser, Load, Save As, Share and, before any city exists, an
## informational notice), as their Cancel would.
func _close_simple_dialogs() -> void:
	var host := _host
	if host.share_dialog.is_open():
		_share_return_path = ""
		host.share_dialog.close()
	if host.save_dialog.is_open(): host.save_dialog.close()
	if host.load_dialog.is_open(): host.load_dialog.close()
	if host.new_city_dialog.is_open(): host.new_city_dialog.close()
	if not host.in_game and host.notice_dialog.is_open() and _pending_city_action.is_empty():
		host.notice_dialog.dismiss()


## Continue a close request that waited for a dialog or save to finish.
func resume_waiting_quit() -> void:
	if _quit_waiting and not _city_action_blocked():
		_quit_waiting = false
		quit_game()


func _city_action_blocked() -> bool:
	return _host.modal_depth > 0 or picker_modal or _host.loading_screen.visible


func _quit_now() -> void:
	_host.sim.finish_pending_day()
	if not finish_cloud_session(): return
	_settle_declined_autosaves(false, true)
	_host.force_close_casino()
	_host.street_names.leave()
	_host.sim.set_process(false)
	_host.explore_switch.dispose()
	_host.prefs.save()
	if _host.can_quit_application():
		get_tree().quit()
	else:
		# Finish the dialog's closed signal before freeing its host. A fresh Main
		# releases the city, simulation, queued notices and Explore resources.
		get_tree().change_scene_to_file.call_deferred("res://scenes/main.tscn")


## Settle a pending Don't Save before replacing or closing the live city.
## Failure retains that city, its save destination and the retryable choice.
func finish_cloud_session() -> bool:
	if _host.cloud_saves == null or _host.cloud_saves.end_session() == OK: return true
	_host.notices.show("Cannot Discard Yet", "Your local save choice could not be recorded. Check free space and try again.")
	return false


## What a save would write, for comparing with the last save when leaving;
## nothing is serialized in the frame loop. Pause and fractional scheduling
## time do not count as unsaved work.
func save_content() -> Dictionary:
	if not _host.in_game or _host.sim.city == null: return {}
	_host.sim.finish_pending_day()
	_host.city_view_3d.finish_live_refresh()
	var sim := _host.sim
	var runtime := sim.snapshot() if _host.stage == GameHost.Stage.PLAY else {}
	runtime.erase("speed")
	runtime.erase("accumulator")
	return {"city": SaveFormat.encode_city(sim.city), "runtime": runtime,
		"stage": _host.stage, "generator": _host.session.save_generator(), "explore_mods": _host.explore_progress_snapshot()}.duplicate(true)


func has_unsaved_changes() -> bool:
	return _host.in_game and (_saved_content.is_empty() or _saved_content != save_content())


## Record the current city as matching its file.
func mark_saved() -> void:
	_saved_content = save_content()
	_autosave_since = -1


## The content at the last local save or load ({} when never saved).
func saved_content() -> Dictionary:
	return _saved_content


## Restore the explicit manual baseline when loading a newer continuation.
func set_saved_content(content: Dictionary) -> void:
	_saved_content = content.duplicate(true)


## Treat the current city as never saved.
func forget_saved() -> void:
	_saved_content = {}


## Record the current unfounded map as generated land with no player edits.
func mark_generated() -> void:
	_generated_content = save_content()


## True while the unfounded map is exactly as it was generated or reset.
func is_unchanged_generated_land() -> bool:
	return _host.in_game and _host.stage == GameHost.Stage.EDITING and not _generated_content.is_empty() and _generated_content == save_content()


## Forget the previous city's save state when another city is bound.
func reset() -> void:
	# A city is being replaced: a table still open refunds its round first.
	_host.force_close_casino()
	_saved_content = {}
	_generated_content = {}
	_failed_save_name = ""
	_autosave_since = -1
	# A close made during a load should still run once the cover comes down.
	if not _host.loading_screen.visible: _quit_waiting = false


## Leave the current city (New, Load, Import, Regenerate or Quit), first
## offering to save unsaved changes.
func request_city_action(action: StringName) -> void:
	# The VR companion holds no city of its own to save: it only quits.
	if _host.is_companion_session():
		if action == &"quit": _quit_now()
		return
	# A removed mayor can only quit or answer the recall notice. Once back at
	# the title that city is closed, and the title's actions work as usual.
	if _host.in_game and _host.sim.is_mayor_dismissed():
		if action == &"quit": _quit_now()
		return
	# A dialog already open is handling the decision; don't nest another.
	if _city_action_blocked(): return
	if not _pending_city_action.is_empty() or not _after_save_action.is_empty(): return
	# An earlier Don't Save that the player backed out of decides nothing now.
	_settle_declined_autosaves(true)
	# Fresh generated land has nothing worth keeping (its seed rebuilds it), so
	# leaving it needs no prompt. Downloaded real-world land is still offered a
	# save except when rolling another map.
	var untouched := is_unchanged_generated_land()
	# A city reopened from its iCloud copy and left unchanged loses nothing.
	if not has_unsaved_changes() or (_host.cloud_saves != null and _host.cloud_saves.unchanged_since_opened()) \
			or (untouched and (action == &"regenerate" or _host.editing_params.get("source") != "real_world")):
		# Land exactly as generated needs no autosave to come back to.
		if untouched: _decline_session_autosaves()
		_perform_city_action(action)
		return
	_pending_city_action = action
	_host.notices.queue("Save Your City?", "Save changes to %s %s?" % [_host.sim.city.name, _leaving_phrase(action)],
		[["Cancel", &"cancel"], ["Don't Save", &"discard"], ["Save", &"save"]],
		func(choice: StringName) -> void:
			_pending_city_action = &""
			if choice == &"discard":
				# Load/New/Import can still be cancelled back to this same city.
				var cancellable := action in [&"new", &"load", &"import", &"open_file"]
				var error: Error = _host.cloud_saves.discard(cancellable) if _host.cloud_saves != null else OK
				if error == OK:
					# The player declined this progress: once the city is gone the
					# title must not offer it back.
					_decline_session_autosaves()
					_perform_city_action(action)
				else: _host.notices.show("Cannot Discard Yet", "Your local save choice could not be recorded. Check free space and try again.")
			elif choice == &"save":
				_after_save_action = action
				if _host.save_path.is_empty(): open_save_dialog()
				else: _save_current_with_loading(true))


## What the player is about to do, for the save-before-leaving question.
func _leaving_phrase(action: StringName) -> String:
	match action:
		&"new": return "before starting a new city"
		&"load": return "before loading another city"
		&"import": return "before importing a classic city"
		&"open_file": return "before opening another city"
		&"regenerate": return "before generating new land"
		&"quit": return "before quitting" if _host.can_quit_application() else "before closing it"
	return "before continuing"


func _perform_city_action(action: StringName) -> void:
	match action:
		&"new": open_new_city_dialog()
		&"load": _host.run_loading("Finding saved cities…","Reading your saved-city list.",open_load_dialog)
		&"import": open_import_dialog()
		&"regenerate": _host.run_loading("Generating terrain…","Preparing a fresh map with your terrain settings.",_host.session.regenerate)
		&"open_file": _open_external_now()
		&"quit": _quit_now()


func _on_save_name_submitted(save_name: String) -> void:
	_save_name_submitted = true
	# SaveDialog emits its close signal after submission. Balance that modal
	# before opening a replacement/error notice or continuing a city action.
	request_save_as.call_deferred(save_name,true)


func _on_save_dialog_closed() -> void:
	_host.pop_modal()
	if not _save_name_submitted: _after_save_action = &""


## Save under `save_name`, asking before replacing an existing save.
func request_save_as(save_name: String, show_loading: bool = false) -> void:
	_save_name_submitted = false
	var clean := SaveDialog.clean_name(save_name)
	if clean.is_empty():
		_after_save_action = &""
		return
	# Saving over the file that is already open is an ordinary save.
	var same_file := not _host.save_path.is_empty() and ProjectSettings.globalize_path(save_path_for(clean)).simplify_path() == ProjectSettings.globalize_path(_host.save_path).simplify_path()
	var path := save_path_for(clean)
	if FileAccess.file_exists(path) and (not same_file or _save_destination_changed(path)):
		var confirmed_revision := FileAccess.get_sha256(path)
		_host.notices.queue("Replace Saved City?", "A save named %s.sc2d already exists. Replace it with this city?" % clean,
			[["Cancel", &"cancel"], ["Replace", &"replace"]], func(choice: StringName) -> void:
				if choice == &"replace": _save_requested_name(clean,show_loading,confirmed_revision)
				else: _after_save_action = &"")
	else:
		_save_requested_name(clean,show_loading)


func _save_requested_name(save_name: String, show_loading: bool = false, confirmed_revision: String = "") -> void:
	var path: String
	if show_loading:
		path = String(await _host.run_loading("Saving city…",save_name+"."+SaveFormat.EXTENSION,_save_requested_path.bind(save_name, confirmed_revision)))
	else:
		path = _save_requested_path(save_name, confirmed_revision)
	if path.is_empty():
		_failed_save_name = save_name
		_after_save_action = &""
		return
	_failed_save_name = ""
	_finish_saved_action()


func _save_requested_path(save_name: String, confirmed_revision: String) -> String:
	var path := save_path_for(save_name)
	if FileAccess.file_exists(path) and (not _is_open_save(path) or _save_destination_changed(path)) \
			and not manual_revision_matches(path, confirmed_revision):
		_host.notices.show("Save Changed", "This file changed before it could be saved. Choose Save As to review the replacement.")
		return ""
	return save_city_as(save_name)


## City → Save: write the current file, or ask for a name the first time.
func save_from_menu() -> void:
	if _host.save_path.is_empty():
		open_save_dialog()
	else:
		_save_current_with_loading()


func _save_current_with_loading(continue_action: bool = false) -> void:
	if _save_destination_changed(_host.save_path):
		_host.save_path = ""
		_host.show_message("The original save changed. Choose a name for this copy.")
		open_save_dialog()
		return
	var error: Variant = await _host.run_loading("Saving city…",_host.save_path.get_file(),save_city)
	if error == ERR_ALREADY_EXISTS:
		_host.save_path = ""
		_host.show_message("The original save changed. Choose a name for this copy.")
		open_save_dialog()
		return
	if error == OK:
		if continue_action: _finish_saved_action()
	else:
		_after_save_action = &""


func _finish_saved_action() -> void:
	var action := _after_save_action
	_after_save_action = &""
	if not action.is_empty(): _perform_city_action(action)


## Path of a save file with this name in the save directory.
static func save_path_for(save_name: String) -> String:
	return SaveFormat.default_dir().path_join("%s.%s" % [SaveDialog.clean_name(save_name), SaveFormat.EXTENSION])


## Save to the current file, or to one named after the city.
func save_city() -> Error:
	if not _host.in_game:
		return ERR_UNAVAILABLE
	var path := _host.save_path if not _host.save_path.is_empty() else save_path_for(_host.sim.city.name)
	var existed := FileAccess.file_exists(path)
	if _save_destination_changed(path) or (_host.save_path.is_empty() and existed):
		return ERR_ALREADY_EXISTS
	var error := write_save(path)
	if error == OK:
		bind_manual_revision(path, FileAccess.get_sha256(path))
		if _host.cloud_saves != null: _host.cloud_saves.manual_saved(path, false, existed)
	return error


## Save under a new name; returns the path written (empty on failure).
func save_city_as(save_name: String) -> String:
	if not _host.in_game:
		return ""
	var path := save_path_for(save_name)
	var existed := FileAccess.file_exists(path)
	var error := write_save(path)
	if error == ERR_ALREADY_EXISTS:
		_host.notices.show("Save Changed", "This file changed before it could be saved. Choose Save As to review the replacement.")
	if error != OK: return ""
	bind_manual_revision(path, FileAccess.get_sha256(path))
	if _host.cloud_saves != null: _host.cloud_saves.manual_saved(path, true, existed)
	return path


## Write the city to `path`. An unfounded map is written without a
## simulation snapshot and marked as still being shaped, with its generator
## settings.
func write_save(path: String) -> Error:
	if _host.is_companion_session() or _host.sim.is_mayor_dismissed(): return ERR_UNAVAILABLE
	var revision := FileAccess.get_sha256(path)
	_host.sim.finish_pending_day()
	_host.city_view_3d.finish_live_refresh()
	var beyond := {} if revision.is_empty() else _copies_beyond(path)
	var sim := _host.sim
	var err: Error
	if _host.stage == GameHost.Stage.EDITING:
		err = SaveFormat.save(path, sim.city, {}, SaveFormat.STAGE_EDITING, _host.session.save_generator(), _host.explore_progress_snapshot(), {}, revision)
	else:
		err = SaveFormat.save(path, sim.city, sim.snapshot(), SaveFormat.STAGE_PLAY, {}, _host.explore_progress_snapshot(), {}, revision)
	if err == OK:
		_release_copies_of(path, beyond)
		mark_saved()
		# A named save supersedes the background recovery copy this session
		# loaded or wrote; any other copy, even of a same-named city, stays.
		if not is_managed_recovery_path(path) and holds_recovery_copy(sim.city):
			discard_recovery_copy()
		_settle_declined_autosaves(true)
		if CloudSaveStore.personal_path(path): _retire_autosaves_for(path)
		_host.show_message("Saved %s." % path.get_file())
	elif err != ERR_ALREADY_EXISTS:
		_host.notices.show("Cannot Save", "%s couldn't be saved. Check free space, or try Save As with another name." % sim.city.name)
	return err


## The save at `path` is about to be replaced. When it holds another city, these
## are that city's autosaves and background copies with progress beyond it, as
## {autosaves, recoveries}; empty when this city is saved over itself.
func _copies_beyond(path: String) -> Dictionary:
	_follow_autosave_city()
	if not CloudSaveStore.personal_path(path) or _same_recovery_path(_autosave_home, path): return {}
	if _manual_city != null and _manual_city.get_ref() == _host.sim.city and _same_recovery_path(_manual_revision_path, path): return {}
	if _host.cloud_saves != null and _host.cloud_saves.goes_by(path): return {}
	var own := Array(_autosave_lineage) + _autosave_written.keys()
	var autosaves := PackedStringArray()
	for copy in autosave_files():
		if copy in own or not _same_recovery_path(autosave_named_save(autosave_group(copy)), path): continue
		var row := SaveFormat.read_header(copy)
		if not row.is_empty() and _past_save(row, path): autosaves.append(copy)
	var recoveries := PackedStringArray()
	for recovery: String in [application_recovery_path(), application_recovery_fallback_path()]:
		if holds_recovery_copy(_host.sim.city, recovery): continue
		var row := SaveFormat.read_header(recovery)
		if row.is_empty() or not _same_recovery_path(_recovery_origin(recovery, recovery_record(recovery)).manual, path) or not _past_save(row, path): continue
		recoveries.append(recovery)
	return {"autosaves": autosaves, "recoveries": recoveries}


## Another city now stands at `path`. The progress the old one had beyond it
## exists only in the copies found before, so they stop counting as copies of
## what is saved there now: each stays, and is offered, as a city without a
## named save.
func _release_copies_of(path: String, beyond: Dictionary) -> void:
	if beyond.is_empty(): return
	var ledger := _read_autosave_ledger()
	var changed := false
	var token := ""
	for copy: String in beyond.autosaves:
		var group := autosave_group(copy)
		if group.begins_with("city-"):
			# The replacing city needs this rotation's names for its own.
			while token.is_empty() or not autosave_files("new-" + token).is_empty(): token = "%08x" % (randi() & 0xffffffff)
			DirAccess.rename_absolute(copy, copy.get_base_dir().path_join("new-" + copy.get_file().trim_prefix(group).insert(0, token)))
		ledger.named.erase(group)
		ledger.cloud.erase(copy.get_file())
		ledger.base.erase(copy.get_file())
		changed = true
	for recovery: String in beyond.recoveries:
		ledger[_recovery_part(recovery)] = {}
		changed = true
		if is_tracked_application_recovery_path(recovery):
			clear_recovery_destination()
			if _host.cloud_saves != null: _host.cloud_saves.store.clear_application_recovery()
	# What that city's save covered stays settled; nothing else is settled by it.
	for group: String in ledger.saved:
		var entry: Variant = ledger.saved[group]
		if entry is Dictionary and entry.get("path") is String and _same_recovery_path(entry.path, path):
			entry.replaced = true
			changed = true
	if changed: _write_autosave_ledger(ledger)


## A destination reopened from recovery is usable only while its proved
## manual revision is still there. The empty digest represents an absent file.
func bind_manual_revision(path: String, digest: String) -> void:
	_host.save_path = path
	_manual_city = weakref(_host.sim.city)
	_manual_revision_path = path
	_manual_revision = digest


func manual_revision_for(path: String) -> String:
	if _manual_city != null and _manual_city.get_ref() == _host.sim.city and _same_recovery_path(_manual_revision_path, path):
		return _manual_revision
	return ""


func _save_destination_changed(path: String) -> bool:
	if path.is_empty() or not FileAccess.file_exists(path): return false
	if _manual_city == null or _manual_city.get_ref() != _host.sim.city or not _same_recovery_path(_manual_revision_path, path): return false
	return not manual_revision_matches(path, _manual_revision)


static func manual_revision_matches(path: String, digest: String) -> bool:
	return not path.is_empty() and (not FileAccess.file_exists(path) or (not digest.is_empty() and FileAccess.get_sha256(path) == digest))


## The single yearly backup that earlier versions wrote. It is still listed
## and loadable; new autosaves go to the rotating copies beside it. Managed
## recovery storage is separate from every player-named save.
static func autosave_path() -> String:
	return "user://autosaves".path_join("%s.%s" % [AUTOSAVE_NAME, SaveFormat.EXTENSION])


static func application_recovery_path() -> String:
	return "user://recovery/suspended.sc2d"

static func application_recovery_fallback_path() -> String:
	return "user://recovery/suspended-untracked.sc2d"

static func recovery_destination_path() -> String:
	return "user://recovery/suspended-destination.json"

## While cloud sync is off, the tracked recovery keeps its named destination
## in this small note, bound to the exact recovery bytes it describes.
static func write_recovery_destination(recovery_path: String, manual_path: String, expected_revision: String = "-") -> void:
	if not valid_recovery_destination(manual_path) or not FileAccess.file_exists(recovery_path):
		clear_recovery_destination()
		return
	var digest := FileAccess.get_sha256(manual_path) if expected_revision == "-" else expected_revision
	var note := {"version": 2, "recovery": ProjectSettings.globalize_path(recovery_path).simplify_path(),
		"sha256": FileAccess.get_sha256(recovery_path), "manual": manual_path, "manual_sha256": digest}
	if SaveFormat._write_replacement(recovery_destination_path(), JSON.stringify(note).to_utf8_buffer()) != OK:
		clear_recovery_destination()

## The named destination for exactly these recovery bytes, or "".
static func recovery_destination(recovery_path: String) -> String:
	return String(recovery_manual_revision(recovery_path).get("manual", ""))


## `recorded`: also use the autosave ledger's record of the copy, which exists
## when the game was closed before the note could be written.
static func recovery_manual_revision(recovery_path: String, recorded: bool = true) -> Dictionary:
	var noted := _noted_manual_revision(recovery_path)
	if not noted.is_empty() or not recorded: return noted
	var record := recovery_record(recovery_path)
	var manual := _record_manual(record)
	var digest: Variant = record.get("manual_sha256", "")
	if manual.is_empty() or record.get("unproved", false) or not digest is String or not manual_revision_matches(manual, digest): return {}
	return {"manual": manual, "sha256": digest}


static func _noted_manual_revision(recovery_path: String) -> Dictionary:
	var note := _recovery_note(recovery_path)
	return note if not note.is_empty() and manual_revision_matches(note.manual, note.sha256) else {}


## The note for exactly these recovery bytes, also when the named save has
## changed since: {"manual", "sha256" (of that save as it was)}.
static func _recovery_note(recovery_path: String) -> Dictionary:
	var file := FileAccess.open(recovery_destination_path(), FileAccess.READ)
	if file == null or file.get_length() > 8192: return {}
	var note: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not note is Dictionary or note.get("version") not in [1.0, 2.0] or not note.get("manual") is String or not note.get("sha256") is String: return {}
	# The app's data folder can move (an iOS update or restore, a migrated
	# home folder); the note still names the same recovery file by its tail.
	if not note.get("recovery") is String or not CloudSaveStore._same_recovery_file(note.recovery, ProjectSettings.globalize_path(recovery_path).simplify_path()): return {}
	var manual: String = note.manual
	if not valid_recovery_destination(manual): return {}
	var digest: Variant = note.get("manual_sha256", "") if note.version == 2.0 else ""
	if not digest is String or FileAccess.get_sha256(recovery_path) != note.sha256: return {}
	return {"manual": manual, "sha256": digest}

## Only an ordinary personal save may be a recovery destination: never a cloud
## store payload, managed recovery/backup copy or other location.
static func valid_recovery_destination(path: String) -> bool:
	if path.is_empty() or path.to_utf8_buffer().size() > 4096 or not CloudSaveStore.personal_path(path) or is_managed_recovery_path(path): return false
	return not CloudSaveStore._inside_root(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(CLOUD_STORE_ROOT))

static func clear_recovery_destination() -> void:
	if FileAccess.file_exists(recovery_destination_path()):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(recovery_destination_path()))

## A newer canonical write is already durable before retiring this old fallback.
func retire_fallback_recovery() -> void:
	var path := application_recovery_fallback_path()
	if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var ledger := _read_autosave_ledger()
	if ledger.fallback.is_empty(): return
	ledger.fallback = {}
	_write_autosave_ledger(ledger)

## Remove the background recovery copy once it is no longer needed: the app
## came back cleanly, or the city it holds was saved under a name.
func discard_recovery_copy() -> void:
	_recovery_city = null
	_unsaved_recovery_city = null
	var path := _recovery_path
	var revision := _recovery_revision
	_recovery_path = ""
	_recovery_revision = ""
	if path.is_empty() or revision.is_empty() or FileAccess.get_sha256(path) != revision: return
	if is_tracked_application_recovery_path(path): clear_recovery_destination()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var ledger := _read_autosave_ledger()
	var part := _recovery_part(path)
	if ledger[part].get("sha256") == revision:
		ledger[part] = {}
		_write_autosave_ledger(ledger)


## Remember that `city` is the one in the background recovery copy: this
## session loaded it from there, or just wrote it there.
func note_recovery_copy(city: City, path: String = "", opened: bool = false) -> void:
	_recovery_city = weakref(city) if city != null else null
	_recovery_path = application_recovery_path() if path.is_empty() else path
	_recovery_revision = FileAccess.get_sha256(_recovery_path)
	if city == null or city != _host.sim.city: return
	if opened: _join_recovery_rotation(_recovery_path)
	else: _record_recovery_copy()


## Keep the recovery copy `city` was loaded from until the city is saved
## under a name; returning to the foreground does not remove it.
func keep_recovery_until_saved(city: City) -> void:
	_unsaved_recovery_city = weakref(city) if city != null else null


## True while `city` is a recovered, never-saved city whose copy must stay.
func keeps_recovery_until_saved(city: City) -> bool:
	return city != null and _unsaved_recovery_city != null and _unsaved_recovery_city.get_ref() == city


## True when the background recovery copy holds this session's `city`.
func holds_recovery_copy(city: City, path: String = "") -> bool:
	if city == null or _recovery_city == null or _recovery_city.get_ref() != city:
		return false
	return not _recovery_path.is_empty() and (path.is_empty() or _same_recovery_path(path, _recovery_path)) \
		and not _recovery_revision.is_empty() and FileAccess.get_sha256(_recovery_path) == _recovery_revision


static func is_application_recovery_path(path: String) -> bool:
	return is_tracked_application_recovery_path(path) or _same_recovery_path(path, application_recovery_fallback_path())

static func is_tracked_application_recovery_path(path: String) -> bool:
	return _same_recovery_path(path, application_recovery_path())

static func _same_recovery_path(a: String, b: String) -> bool:
	return not a.is_empty() and not b.is_empty() and ProjectSettings.globalize_path(a).simplify_path() == ProjectSettings.globalize_path(b).simplify_path()


static func is_managed_recovery_path(path: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path).simplify_path()
	for managed in [autosave_path(), application_recovery_path(), application_recovery_fallback_path()]:
		if absolute == ProjectSettings.globalize_path(managed).simplify_path(): return true
	return not autosave_group(path).is_empty()


# ── Autosaves ────────────────────────────────────────────────────────────
# Each city keeps a few rotating autosaves beside the single yearly backup of
# earlier versions: "city-<save name>.<n>.sc2d" for a city with a named save
# and "new-<id>.<n>.sc2d" for one never saved. They stay on this device.

## The rotation a managed autosave file belongs to ("city-<save name>" or
## "new-<id>"), or "" for any other path, the old yearly backup included.
static func autosave_group(path: String) -> String:
	if path.get_extension().to_lower() != SaveFormat.EXTENSION: return ""
	if ProjectSettings.globalize_path(path.get_base_dir()).simplify_path() != ProjectSettings.globalize_path(AUTOSAVE_DIR).simplify_path(): return ""
	var stem := path.get_file().get_basename()
	var cut := stem.rfind(".")
	if cut <= 0: return ""
	var slot := stem.substr(cut + 1)
	if not slot.is_valid_int() or slot != str(int(slot)) or int(slot) < 1 or int(slot) > AUTOSAVE_COPIES: return ""
	var group := stem.left(cut)
	if group.begins_with("city-") and group.length() > 5: return group
	return group if group.begins_with("new-") and group.length() > 4 else ""


## The named save a "city-" rotation belongs to ("" for any other rotation).
static func autosave_manual_path(group: String) -> String:
	if not group.begins_with("city-"): return ""
	return SaveFormat.default_dir().path_join("%s.%s" % [group.trim_prefix("city-"), SaveFormat.EXTENSION])


## Every rotating autosave on disk (all cities), or only one rotation's.
static func autosave_files(group: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(AUTOSAVE_DIR)
	if dir == null: return out
	for file in dir.get_files():
		var path := AUTOSAVE_DIR.path_join(file)
		var found := autosave_group(path)
		if not found.is_empty() and (group.is_empty() or found == group): out.append(path)
	return out


## The autosave written most recently in this session ("" when none).
func last_autosave_path() -> String:
	return _last_autosave


## Minutes between autosaves from Settings → General; 0 is off.
func autosave_minutes() -> int:
	var value: Variant = _host.preferences.get("autosave_minutes", 5)
	if (value is int or value is float) and int(value) in AUTOSAVE_INTERVALS: return int(value)
	return 5


## Called every quiet frame: autosave once the interval has passed, the city
## differs from its last save of any kind, and nothing is waiting on the
## player. A moment that is not quiet postpones the autosave to the next one.
##
## `early` is for a copy taken before its time (memory runs low): it rewrites
## the newest copy as a January one does.
func advance_autosave(now: int = Time.get_ticks_msec(), early: bool = false) -> void:
	_bind_autosave_option()
	_advance_external()
	_settle_declined_autosaves()
	var minutes := autosave_minutes()
	if minutes <= 0 or not _host.in_game or _host.stage == GameHost.Stage.NONE:
		_autosave_since = -1
		return
	if _autosave_since < 0: _autosave_since = now
	if now - _autosave_since < minutes * 60000 or not _autosave_quiet(): return
	_autosave_since = now
	_follow_autosave_city()
	var content := save_content()
	if content.is_empty() or content == _saved_content or content == _autosaved_content: return
	# Land exactly as generated comes back from its settings; downloaded land
	# does not, so it is kept.
	if _host.stage == GameHost.Stage.EDITING and content == _generated_content and _host.editing_params.get("source") != "real_world": return
	_autosave_pending = content
	_autosave_early = early
	var error: Error = _host.autosave()
	_autosave_early = false
	_autosave_pending = {}
	if error == OK:
		if _host.message_seconds_left <= 0.0: _host.show_message("Autosaved.")
	elif error != ERR_UNAVAILABLE: report_autosave_failure()


## Say that a timed or January autosave could not be written. A timed one
## gets a notice the first time for a city and the status line after that;
## the yearly one (`always_notice`) is rare enough to say so every time.
func report_autosave_failure(always_notice: bool = false) -> void:
	if _autosave_failure_shown and not always_notice:
		_host.show_message("The autosave couldn't be written. Save your city to keep it.")
	else:
		_autosave_failure_shown = true
		_host.notices.show("Autosave Failed", "The autosave couldn't be written. Check free space, then save your city to keep your progress.")


## True when no loading screen, dialog, question, casino table, map stroke or
## unfinished day is in progress.
func _autosave_quiet() -> bool:
	var host := _host
	if _city_action_blocked() or not _pending_city_action.is_empty() or not _after_save_action.is_empty(): return false
	if host.is_companion_session() or host.sim.is_mayor_dismissed(): return false
	if host._application_suspended or host._drag_active or host.is_casino_open() or is_instance_valid(host._bankline): return false
	return not host.sim.day_in_progress() and not host.city_view_3d.has_live_refresh()


## Write the open city, or the land still being shaped, to the next rotating
## copy of its autosaves. The named save, its path and the unsaved-changes
## state stay as they are, and nothing is sent to iCloud.
##
## A `yearly` (January) or early copy written within one autosave interval of
## the newest copy replaces that copy instead of taking the next one, so a fast
## clock or repeated memory warnings cannot fill every copy with states a few
## moments apart.
func write_autosave(yearly: bool = false, now: int = Time.get_ticks_msec()) -> Error:
	var host := _host
	if not host.in_game or host.sim.city == null or host.stage == GameHost.Stage.NONE: return ERR_UNAVAILABLE
	if host.is_companion_session() or host.sim.is_mayor_dismissed(): return ERR_UNAVAILABLE
	_follow_autosave_city()
	# The player went on with this city: nothing declined earlier is removed.
	_settle_declined_autosaves(true)
	var content := _autosave_pending if not _autosave_pending.is_empty() else save_content()
	var replaces_newest := (yearly or _autosave_early) and _autosave_slot_msec >= 0 and now - _autosave_slot_msec < _autosave_spacing_msec() \
			and _autosave_written.has(_last_autosave) and autosave_group(_last_autosave) == _autosave_group_now()
	var path := _last_autosave if replaces_newest else _next_autosave_path()
	var editing := host.stage == GameHost.Stage.EDITING
	var error := SaveFormat.save(path, host.sim.city, {} if editing else host.sim.snapshot(),
		SaveFormat.STAGE_EDITING if editing else SaveFormat.STAGE_PLAY, host.session.save_generator(),
		host.explore_progress_snapshot(), content["city"] as Dictionary)
	_autosave_since = -1
	if error != OK: return error
	_autosaved_content = content
	if not replaces_newest: _autosave_slot_msec = now
	_autosave_order += 1
	_autosave_written[path] = _autosave_order
	_last_autosave = path
	_mark_autosave(path, host.cloud_saves.copy_mark() if host.cloud_saves != null else {}, _base_revision())
	_trim_autosaves(autosave_group(path))
	return OK


## Rotation state follows the open city object; another city starts afresh.
func _follow_autosave_city() -> void:
	var city: City = _host.sim.city
	if _autosave_city != null and _autosave_city.get_ref() == city: return
	_settle_declined_autosaves()
	_autosave_city = weakref(city) if city != null else null
	_autosave_token = ""
	_autosave_written = {}
	_autosave_lineage = PackedStringArray()
	_autosave_opened_at = 0
	_autosave_home = ""
	_autosave_kept = PackedStringArray()
	_autosave_kept_group = ""
	_autosave_saved_here = false
	_autosave_slot_msec = -1
	_autosaved_content = {}
	_autosave_failure_shown = false


## The open city's rotation: named after its save, or a private id until it
## has one.
func _autosave_group_now() -> String:
	var path := _host.save_path
	if CloudSaveStore.personal_path(path):
		var group := "city-" + path.get_file().get_basename()
		# Leave room for the copy number within one file name.
		if group.length() > 5 and group.to_utf8_buffer().size() <= 200: return group
	if _autosave_token.is_empty():
		_autosave_token = "%08x" % (randi() & 0xffffffff)
		while not autosave_files("new-" + _autosave_token).is_empty(): _autosave_token = "%08x" % (randi() & 0xffffffff)
	return "new-" + _autosave_token


## Real time a copy holds its place before a January copy may take the next
## one: the autosave interval, or the shortest interval while that is off.
func _autosave_spacing_msec() -> int:
	var minutes := autosave_minutes()
	return (minutes if minutes > 0 else AUTOSAVE_INTERVALS[1]) * 60000


## The copies of `group` this session leaves alone: the one the city was
## opened from and the newest readable one from before this session, so that
## however long the session runs, what was there to come back to still is.
## Saving releases the rotation slots for normal reuse.
func _kept_autosaves(group: String) -> PackedStringArray:
	if _autosave_saved_here: return PackedStringArray()
	if _autosave_kept_group == group: return _autosave_kept
	var kept := PackedStringArray()
	if not _autosave_lineage.is_empty() and autosave_group(_autosave_lineage[0]) == group and FileAccess.file_exists(_autosave_lineage[0]):
		kept.append(_autosave_lineage[0])
	var newest := ""
	var newest_at := 0
	for path in autosave_files(group):
		if _autosave_written.has(path): continue
		var header := SaveFormat.read_header(path)
		if header.is_empty(): continue
		var at := int(header.get("saved_at", 0))
		if newest.is_empty() or at > newest_at:
			newest = path
			newest_at = at
	if not newest.is_empty() and newest not in kept: kept.append(newest)
	_autosave_kept_group = group
	_autosave_kept = kept
	return kept


## A free copy number, else the oldest copy that is not being kept: those of
## earlier sessions by file time first, then this session's in the order they
## were written.
func _next_autosave_path() -> String:
	var group := _autosave_group_now()
	var kept := _kept_autosaves(group)
	var oldest := ""
	var oldest_age := 0
	for slot in range(1, AUTOSAVE_COPIES + 1):
		var path := AUTOSAVE_DIR.path_join("%s.%d.%s" % [group, slot, SaveFormat.EXTENSION])
		if not FileAccess.file_exists(path): return path
		if path in kept: continue
		var age := (1 << 40) + int(_autosave_written[path]) if _autosave_written.has(path) else int(FileAccess.get_modified_time(path))
		if oldest.is_empty() or age < oldest_age:
			oldest = path
			oldest_age = age
	return oldest


## Keep the autosave folder bounded. Beyond the limit, copies of cities other
## than the open one go in this order, oldest first within each step: copies
## their city's named save has overtaken (and unreadable ones), spare copies
## of a city that has a newer one, the last copy of a city that has a named
## save, and only then the last copy of a city never saved.
func _trim_autosaves(keep_group: String) -> void:
	var files := autosave_files()
	var excess := files.size() - AUTOSAVE_FILE_LIMIT
	if excess <= 0: return
	# Copies set aside for a named save count with that save's own rotation.
	var cities: Dictionary = {}
	for path in files:
		var group := autosave_group(path)
		var row := SaveFormat.read_header(path)
		if row.is_empty(): row = {"path": path, "saved_at": 0, "unreadable": true}
		var manual := autosave_named_save(group)
		var city := group if manual.is_empty() else CloudSaveStore.path_key(manual)
		if not cities.has(city): cities[city] = {"manual": manual, "rows": []}
		(cities[city].rows as Array).append(row)
	var steps: Array[Array] = [[], [], [], []]
	for city: String in cities:
		var manual: String = cities[city].manual
		var named := not manual.is_empty() and FileAccess.file_exists(manual)
		var rows: Array = cities[city].rows
		rows.sort_custom(_newer_copy_first)
		var ahead := 0
		for row: Dictionary in rows:
			var group := autosave_group(String(row["path"]))
			if group == keep_group:
				ahead += 1
				continue
			if row.has("unreadable") or not _past_save(row, manual) or not _overtaken_by(row, group).is_empty(): steps[0].append(row)
			else:
				steps[1 if ahead > 0 else (2 if named else 3)].append(row)
				ahead += 1
	for step in steps:
		step.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _newer_copy_first(b, a))
		for row: Dictionary in step:
			if excess <= 0: return
			_remove_autosave(String(row["path"]))
			excess -= 1


static func _newer_copy_first(a: Dictionary, b: Dictionary) -> bool:
	var first := int(a.get("saved_at", 0))
	var second := int(b.get("saved_at", 0))
	return first > second or (first == second and String(a["path"]) > String(b["path"]))


func _remove_autosave(path: String) -> void:
	if autosave_group(path).is_empty(): return
	if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_autosave_written.erase(path)
	if _last_autosave == path: _last_autosave = ""


## The player chose to leave without saving, or the land is exactly as it was
## generated: the autosaves written since the city was opened or last saved
## hold nothing to offer back. They are removed once the city is really gone;
## the copy it was opened from, and any from before this session, stay.
func _decline_session_autosaves() -> void:
	_follow_autosave_city()
	_autosave_declined = PackedStringArray()
	for path: String in _autosave_written.keys(): _autosave_declined.append(path)
	_autosave_declined_city = _autosave_city if not _autosave_declined.is_empty() else null


## Remove the copies declined with Don't Save once their city is closed
## (`leaving`) or another city has taken its place. While the same city is
## still open they wait; `stayed` forgets the choice instead, because the
## player went on with that city.
func _settle_declined_autosaves(stayed: bool = false, leaving: bool = false) -> void:
	if _autosave_declined_city == null: return
	var city: Object = _autosave_declined_city.get_ref()
	var open := not leaving and _host.in_game and city != null and _host.sim.city == city
	if open and not stayed: return
	var declined := _autosave_declined
	_autosave_declined = PackedStringArray()
	_autosave_declined_city = null
	if open: return
	for path in declined: _remove_autosave(path)
	if _autosave_city != null and _autosave_city.get_ref() == city: _autosaved_content = {}


## Retire the selected copy and this session’s writes when they have a
## different name. Sibling slots can hold a separate branch of progress.
func _retire_autosaves_for(saved_path: String) -> void:
	_follow_autosave_city()
	var group := "city-" + saved_path.get_file().get_basename()
	var stale: Array[String] = []
	for path: String in _autosave_written.keys(): stale.append(path)
	for path in _autosave_lineage: stale.append(path)
	for path in stale:
		if autosave_group(path) != group: _remove_autosave(path)
	# The copies written before the one this city came back from are its past.
	if not _autosave_token.is_empty() and _autosave_opened_at > 0: _note_overtaken("new-" + _autosave_token, saved_path, _autosave_opened_at)
	_autosave_token = ""
	_autosave_lineage = PackedStringArray()
	_autosave_opened_at = 0
	# Everything up to here is in the named save: no copy needs keeping, and
	# none written so far is progress a later Don't Save declines.
	_autosave_written = {}
	_autosave_kept = PackedStringArray()
	_autosave_kept_group = ""
	_autosave_saved_here = true
	_autosaved_content = {}


## Rotating autosaves as Load City rows: {…header, autosave, autosave_manual,
## autosave_unsaved}. `autosave_unsaved` marks progress the city's named save
## does not hold (or a city with no named save).
func autosave_entries(manual_headers: Dictionary = {}) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for path in autosave_files():
		var row := SaveFormat.read_library_row(path)
		_describe_autosave(row, manual_headers)
		rows.append(row)
	return rows


func _describe_autosave(row: Dictionary, manual_headers: Dictionary = {}) -> void:
	var manual := autosave_named_save(autosave_group(String(row["path"])))
	row["autosave"] = true
	var overtaken := _overtaken_by(row, autosave_group(String(row["path"])))
	if not overtaken.is_empty():
		row["autosave_manual"] = overtaken
		row["autosave_unsaved"] = false
		return
	row["autosave_manual"] = manual if not manual.is_empty() and FileAccess.file_exists(manual) else ""
	row["autosave_unsaved"] = _past_save(row, manual, manual_headers)


## True when the copy in `row` holds progress the named save at `manual` lacks:
## it went on from exactly that save, or was written after it.
static func _past_save(row: Dictionary, manual: String, manual_headers: Dictionary = {}) -> bool:
	return _newer_than_save(row, manual, manual_headers) or _based_on(String(row["path"]), manual)


## The copy at `path` went on from the save that is still at `manual`, so it is
## the later one whatever either device's clock said.
static func _based_on(path: String, manual: String) -> bool:
	if manual.is_empty() or not FileAccess.file_exists(manual): return false
	var base: Variant = null
	if is_application_recovery_path(path):
		var record := recovery_record(path)
		if _same_recovery_path(_record_manual(record), manual): base = record.get("manual_sha256")
	elif not autosave_group(path).is_empty():
		var entry: Variant = _read_autosave_ledger().base.get(path.get_file())
		if entry is Dictionary and entry.get("sha256") == FileAccess.get_sha256(path): base = entry.get("save")
	return base is String and not base.is_empty() and base == FileAccess.get_sha256(manual)


## The digest of the named save the open city goes on from ("" for none).
func _base_revision() -> String:
	return manual_revision_for(_host.save_path) if valid_recovery_destination(_host.save_path) else ""


## True when the copy in `row` was written after the named save at `manual`,
## or no readable save is there.
static func _newer_than_save(row: Dictionary, manual: String, manual_headers: Dictionary = {}) -> bool:
	if manual.is_empty() or not FileAccess.file_exists(manual): return true
	var key := CloudSaveStore.path_key(manual)
	var saved: Dictionary = manual_headers[key] if manual_headers.has(key) else SaveFormat.read_header(manual)
	return saved.is_empty() or saved.get("damaged", false) or int(row.get("saved_at", 0)) > int(saved.get("saved_at", 0))


## The ledger: {"saved": {group: {"path", "before", "replaced"}}, "recovery": {…},
## "fallback": {…}, "origin": {group: group}, "named": {group: path},
## "cloud": {file: mark}, "base": {file: {"sha256", "save"}}}.
## "origin" names the rotation a recovery copy set aside under a group of its
## own came from, "named" the named save it belongs to. "cloud" ties a copy, by
## the digest of its bytes, to its iCloud slot (CloudSaveSession.copy_mark), and
## "base" to the digest of the named save it went on from. "recovery" and
## "fallback" are what is known of the two background copies (see
## recovery_record).
## An entry removes nothing; it only lets a full folder give up the copies a
## save has overtaken first. Without the ledger an old copy is offered again.
static func _read_autosave_ledger() -> Dictionary:
	var ledger := {"saved": {}, "recovery": {}, "fallback": {}, "origin": {}, "named": {}, "cloud": {}, "base": {}}
	var file := FileAccess.open(AUTOSAVE_LEDGER, FileAccess.READ)
	if file == null or file.get_length() > 65536: return ledger
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary: return ledger
	for key: String in ledger:
		if parser.data.get(key) is Dictionary: ledger[key] = parser.data[key]
	# A damaged entry is worth less than the copy it is about: go without it.
	for key: String in ["recovery", "fallback"]: _clean_record(ledger[key])
	for key: String in ["cloud", "base"]:
		for copy: String in ledger[key].keys():
			var entry: Variant = ledger[key][copy]
			if not entry is Dictionary or not entry.get("sha256") is String: ledger[key].erase(copy)
	return ledger


static func _clean_record(record: Dictionary) -> void:
	for key: String in ["sha256", "group", "manual", "manual_sha256", "after"]:
		if record.has(key) and not record[key] is String: record.erase(key)
	for key: String in ["saved", "unproved"]:
		if record.has(key) and not record[key] is bool: record.erase(key)
	for key: String in ["cloud", "next"]:
		if record.has(key) and not record[key] is Dictionary: record.erase(key)
	if record.has("next"):
		record.next.erase("next")
		_clean_record(record.next)


static func _write_autosave_ledger(ledger: Dictionary) -> void:
	# A rotation counts while a copy of it, or one that came from it, is there.
	var present: Dictionary = {}
	for path in autosave_files(): present[autosave_group(path)] = true
	for record: Dictionary in [ledger.recovery, ledger.fallback]: present[record.get("group", "")] = true
	for group: String in present.keys():
		var origin: Variant = ledger.origin.get(group)
		while origin is String and not present.has(origin):
			present[origin] = true
			origin = ledger.origin.get(origin)
	for part: Dictionary in [ledger.saved, ledger.origin]:
		for group: String in part.keys():
			if not present.has(group): part.erase(group)
	for group: String in ledger.named.keys():
		if not ledger.named[group] is String or autosave_files(group).is_empty(): ledger.named.erase(group)
	for part: Dictionary in [ledger.cloud, ledger.base]:
		for file: String in part.keys():
			if not FileAccess.file_exists(AUTOSAVE_DIR.path_join(file)): part.erase(file)
	if ledger.values().all(func(part: Dictionary) -> bool: return part.is_empty()):
		if FileAccess.file_exists(AUTOSAVE_LEDGER): DirAccess.remove_absolute(ProjectSettings.globalize_path(AUTOSAVE_LEDGER))
		return
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(AUTOSAVE_DIR)) == OK:
		SaveFormat._write_replacement(AUTOSAVE_LEDGER, JSON.stringify(ledger).to_utf8_buffer())


## Copies of `group` written before `before` led to the city now saved at
## `path`, and so did those of the rotation it was set aside from. Later ones
## may be another branch of progress and stay on offer. Saving an older branch
## as well does not bring back what a later save already covers.
static func _note_overtaken(group: String, path: String, before: int) -> void:
	var ledger := _read_autosave_ledger()
	var noted: Dictionary = {}
	while not group.is_empty() and not noted.has(group):
		noted[group] = true
		if _saved_before(ledger, group) < before: ledger.saved[group] = {"path": path, "before": before}
		var origin: Variant = ledger.origin.get(group)
		group = origin if origin is String else ""
	_write_autosave_ledger(ledger)


## Copies of `group` written before this time are in a named save that still
## exists (0 when there is none).
static func _saved_before(ledger: Dictionary, group: String) -> int:
	var entry: Variant = ledger.saved.get(group)
	if not entry is Dictionary or not entry.get("path") is String or not (entry.get("before") is float or entry.get("before") is int): return 0
	return int(entry.before) if FileAccess.file_exists(entry.path) else 0


## The named save that has overtaken this unnamed city's copy, or "". It
## counts only while that save exists. A copy set aside from another rotation
## is overtaken with it.
static func _overtaken_by(row: Dictionary, group: String) -> String:
	if not group.begins_with("new-"): return ""
	var ledger := _read_autosave_ledger()
	var asked: Dictionary = {}
	while not group.is_empty() and not asked.has(group):
		asked[group] = true
		if int(row.get("saved_at", 0)) < _saved_before(ledger, group): return ledger.saved[group].path
		var origin: Variant = ledger.origin.get(group)
		group = origin if origin is String else ""
	return ""


## The city of this rotation has since been saved by name, later than the copy
## in `row`. The copy may hold progress of its own, which Load City says, but it
## is not the city's latest version.
static func _behind_its_save(row: Dictionary, group: Variant) -> bool:
	var ledger := _read_autosave_ledger()
	var asked: Dictionary = {}
	while group is String and not asked.has(group):
		asked[group] = true
		if _saved_before(ledger, group) > 0 and not ledger.saved[group].has("replaced") and not _newer_than_save(row, ledger.saved[group].path): return true
		group = ledger.origin.get(group)
	return false


## The named save a rotation belongs to, the one a copy was set aside for
## included ("" for a city never saved).
static func autosave_named_save(group: String) -> String:
	var manual := autosave_manual_path(group)
	if not manual.is_empty() or group.is_empty(): return manual
	var named: Variant = _read_autosave_ledger().named.get(group)
	return named if named is String and valid_recovery_destination(named) else ""


## Remember the iCloud slot of the autosave just written at `path` and the
## named save it goes on from, or that it has none. A copy written over without
## this no longer matches its digest.
static func _mark_autosave(path: String, mark: Dictionary, base: String) -> void:
	var ledger := _read_autosave_ledger()
	var file := path.get_file()
	if mark.is_empty() and base.is_empty() and not ledger.cloud.has(file) and not ledger.base.has(file): return
	var digest := FileAccess.get_sha256(path)
	ledger.cloud.erase(file)
	ledger.base.erase(file)
	if not mark.is_empty(): ledger.cloud[file] = mark.merged({"sha256": digest})
	if not base.is_empty(): ledger.base[file] = {"sha256": digest, "save": base}
	_write_autosave_ledger(ledger)


## The iCloud slot recorded for exactly the bytes of an autosave or background
## copy, or {}.
static func copy_cloud_mark(path: String) -> Dictionary:
	var mark: Variant = {}
	if is_application_recovery_path(path):
		var record := recovery_record(path)
		if not record.get("unproved", false): mark = record.get("cloud", {})
	elif not autosave_group(path).is_empty():
		mark = _read_autosave_ledger().cloud.get(path.get_file(), {})
		if mark is Dictionary and not mark.is_empty() and mark.get("sha256") != FileAccess.get_sha256(path): return {}
	return mark if mark is Dictionary else {}


## What the ledger knows of the background copy with exactly the bytes now at
## `path`: {"group" (an unnamed city's rotation), "manual" and "manual_sha256"
## (its named save), "saved" (it held nothing that save lacked), "cloud" (its
## slot), "unproved"}. The record is announced as "next" before the copy is
## written, so a copy that changed "after" that is the announced one even when
## the game was closed before it could say so.
static func recovery_record(path: String) -> Dictionary:
	var digest := FileAccess.get_sha256(path)
	if digest.is_empty(): return {}
	if not is_application_recovery_path(path): return {}
	var ledger := _read_autosave_ledger()
	var known: Dictionary = ledger[_recovery_part(path)]
	if known.get("sha256") == digest: return known
	var next: Variant = known.get("next")
	if next is Dictionary and next.get("after") is String and next.after != digest: return next
	# Earlier versions kept one record for whichever file was written last.
	return ledger.recovery if ledger.recovery.get("sha256") == digest else {}


## Each of the two background recovery files has its own record.
static func _recovery_part(path: String) -> String:
	return "recovery" if is_tracked_application_recovery_path(path) else "fallback"


static func _record_manual(record: Dictionary) -> String:
	var manual: Variant = record.get("manual")
	return manual if manual is String and valid_recovery_destination(manual) else ""


## Its iCloud record could not be made: the copy opens as a city of its own.
static func distrust_recovery_record(path: String) -> void:
	var ledger := _read_autosave_ledger()
	var part := _recovery_part(path)
	if ledger[part].is_empty(): return
	ledger[part].unproved = true
	_write_autosave_ledger(ledger)


func _recovery_facts() -> Dictionary:
	_follow_autosave_city()
	var facts: Dictionary = {}
	var group := "new-" + _autosave_token
	if not _autosave_token.is_empty() and _host.save_path.is_empty() and not autosave_files(group).is_empty(): facts.group = group
	if valid_recovery_destination(_host.save_path):
		var digest := manual_revision_for(_host.save_path)
		facts.manual = _host.save_path
		facts.manual_sha256 = digest
		facts.saved = not digest.is_empty() and FileAccess.get_sha256(_host.save_path) == digest and not has_unsaved_changes()
	return facts


## Say whose copy is about to be written to the background recovery file.
func _announce_recovery_copy(path: String) -> void:
	if not is_application_recovery_path(path): return
	_recovery_announced = _recovery_facts()
	var next := _recovery_announced.duplicate()
	var mark := _host.cloud_saves.copy_mark() if _host.cloud_saves != null else {}
	if not mark.is_empty(): next.cloud = mark
	next.after = FileAccess.get_sha256(path)
	var ledger := _read_autosave_ledger()
	_split_old_record(ledger)
	ledger[_recovery_part(path)].next = next
	_write_autosave_ledger(ledger)


## The recovery copy was just written: a later launch knows its city by this.
func _record_recovery_copy() -> void:
	var facts := _recovery_announced if not _recovery_announced.is_empty() else _recovery_facts()
	_recovery_announced = {}
	var mark := _host.cloud_saves.copy_mark() if _host.cloud_saves != null else {}
	if not mark.is_empty(): facts.cloud = mark
	var ledger := _read_autosave_ledger()
	_split_old_record(ledger)
	var part := _recovery_part(_recovery_path)
	if facts.is_empty() and ledger[part].is_empty(): return
	facts.sha256 = _recovery_revision
	ledger[part] = facts
	_write_autosave_ledger(ledger)


## The one record of an earlier version moves to the file it is for.
static func _split_old_record(ledger: Dictionary) -> void:
	var digest: Variant = ledger.recovery.get("sha256")
	if not ledger.fallback.is_empty() or not digest is String or digest.is_empty() or digest != FileAccess.get_sha256(application_recovery_fallback_path()): return
	ledger.fallback = ledger.recovery
	ledger.recovery = {}


## A city opened from the recovery copy goes on with its own autosaves.
func _join_recovery_rotation(path: String) -> void:
	_follow_autosave_city()
	_autosave_home = _record_manual(recovery_record(path))
	_join_rotation(recovery_record(path).get("group"), int(SaveFormat.read_header(path).get("saved_at", 0)))


func _join_rotation(group: Variant, opened_at: int) -> void:
	if not group is String or not group.begins_with("new-") or autosave_files(group).is_empty(): return
	_follow_autosave_city()
	_autosave_token = group.trim_prefix("new-")
	_autosave_opened_at = opened_at


## Open a rotating autosave. Like a background recovery copy it opens marked
## unsaved and never becomes the save destination itself. A city with a named
## save keeps that destination when the autosave is the newer of the two; an
## autosave older than the save opens with no destination, so Save asks first.
func load_autosave(path: String) -> bool:
	var loaded: bool = await _host.session.load_during_loading(path)
	if loaded: adopt_autosave(path)
	return loaded


## Finish opening the city just loaded from the autosave at `path`.
func adopt_autosave(path: String) -> void:
	var group := autosave_group(path)
	if group.is_empty() or not _host.in_game or _host.sim.city == null: return
	path = AUTOSAVE_DIR.path_join(path.get_file())
	# A copy declined a moment ago and opened again is wanted after all.
	var declined := _autosave_declined.find(path)
	if declined >= 0: _autosave_declined.remove_at(declined)
	_follow_autosave_city()
	var header := SaveFormat.read_header(path)
	var manual := autosave_named_save(group)
	if group.begins_with("new-"): _autosave_token = group.trim_prefix("new-")
	_autosave_home = manual
	if not manual.is_empty() and not header.is_empty() and _past_save(header, manual) \
			and (_host.cloud_saves == null or not _host.cloud_saves.file_holds_other_progress(manual, int(header.get("saved_at", 0)))): bind_manual_revision(manual, FileAccess.get_sha256(manual) if FileAccess.file_exists(manual) else "")
	_autosave_lineage = PackedStringArray([path])
	_autosave_opened_at = int(header.get("saved_at", 0))
	forget_saved()
	# The open city is this autosave until something changes.
	_autosaved_content = save_content()
	var note := "Opened an autosave of %s. Save to keep it." % _host.sim.city.name
	_host.show_message(note if _host.stage == GameHost.Stage.EDITING or _host.modal_depth > 0 else "%s %s" % [note, _host.session.paused_hint()])


## The copy the title offers as "Continue <city>": the newest autosave or
## background recovery copy holding progress its city's named save lacks, or
## a city never saved. {} when there is none. Only the most recent copies are
## read, so a long-used folder does not slow the title. With iCloud saves on,
## a later version of the same city in its slot takes the copy's place.
func continue_offer() -> Dictionary:
	_settle_declined_autosaves()
	var best: Dictionary = {}
	for path: String in [application_recovery_path(), application_recovery_fallback_path()]:
		var row := _continue_header(path)
		if row.is_empty(): continue
		var record := recovery_record(path)
		var known := _recovery_origin(path, record)
		row["suspended_recovery"] = true
		row = _latest_version(row, known.cloud, known.manual, record.get("group"), known.published)
		if row.is_empty(): continue
		if best.is_empty() or int(row["saved_at"]) > int(best["saved_at"]): best = row
	SaveFormat.recover_interrupted_saves(AUTOSAVE_DIR)
	var recent: Array[String] = []
	for path in autosave_files(): recent.append(path)
	recent.sort_custom(func(a: String, b: String) -> bool:
		var first := FileAccess.get_modified_time(a)
		var second := FileAccess.get_modified_time(b)
		return first > second or (first == second and a > b))
	var seen: Dictionary = {}
	var read := 0
	for path in recent:
		var group := autosave_group(path)
		if seen.has(group): continue
		if read >= CONTINUE_SCAN: break
		read += 1
		var row := _continue_header(path)
		# A copy cut short by a crash is passed over for the one before it.
		if row.is_empty(): continue
		seen[group] = true
		_describe_autosave(row)
		row = _latest_version(row, copy_cloud_mark(path), String(row["autosave_manual"]), group)
		if not row.is_empty() and (best.is_empty() or int(row["saved_at"]) > int(best["saved_at"])): best = row
	return best


## The copy in `row`, or the later version its iCloud slot holds; {} when the
## later of them is already in the named save.
func _latest_version(row: Dictionary, mark: Dictionary, manual: String, group: Variant, published: bool = false) -> Dictionary:
	var head := _host.cloud_saves.newer_than_copy(mark, int(row["saved_at"]), published) if _host.cloud_saves != null and not mark.is_empty() else {}
	if head.is_empty() or (not String(head.path).is_empty() and _continue_header(head.path).is_empty()):
		var unsaved: bool = row["autosave_unsaved"] if row.has("autosave_unsaved") else _past_save(row, manual)
		return row if unsaved and not _behind_its_save(row, group) else {}
	if head.all_saved or not (head.past_save or _newer_than_save(head, manual)): return {}
	if head.same_play: head["continue_rotation"] = group
	return head


## Where the background copy at `path` belongs: {"manual" (its named save),
## "cloud" (its slot's mark), "published" (the copy itself reached the slot)}.
## Copies of earlier versions have only their note or iCloud receipt.
func _recovery_origin(path: String, record: Dictionary) -> Dictionary:
	var mark: Variant = record.get("cloud")
	var origin := {"manual": _record_manual(record), "cloud": mark if mark is Dictionary else {}, "published": false}
	if not is_tracked_application_recovery_path(path) or _host.cloud_saves == null: return origin
	if origin.manual.is_empty(): origin.manual = _recovery_note(path).get("manual", "")
	var generation := _host.cloud_saves.store.recovery_generation(path)
	origin.published = generation >= 0
	if not origin.published: return origin
	if not origin.cloud.is_empty() and generation > 0:
		# The mark was taken just before the slot received the copy.
		origin.cloud = origin.cloud.merged({"generation": generation}, true)
		return origin
	# Reading the receipt's library is only needed when the record names no slot.
	var receipt := _host.cloud_saves.store.application_recovery_source(path)
	if receipt.is_empty(): return origin
	if origin.manual.is_empty() and valid_recovery_destination(receipt.entry.manual_path): origin.manual = receipt.entry.manual_path
	origin.cloud = receipt.mark
	return origin


## Show or hide the title's Continue entry to match what is on disk.
func refresh_continue_offer() -> void:
	var offer := {} if _host.is_companion_session() else continue_offer()
	_host.title_screen.set_continue(String(offer.get("name", "")) if not offer.is_empty() else "", String(offer.get("date_text", "")))


## The title's Continue entry: open the offered copy as Load City would.
func continue_city() -> void:
	if _host.in_game or _city_action_blocked(): return
	var offer := continue_offer()
	if offer.is_empty():
		refresh_continue_offer()
		return
	if _host.title_screen.visible: _host.window_manager.close_all()
	var path: String = offer["path"]
	if path.is_empty():
		# The latest version is still in iCloud: wait for it in Load City.
		open_load_dialog()
		_request_cloud_load(offer["slot_id"])
		return
	var digest := FileAccess.get_sha256(path)
	var load_offer := _host.session.load_during_loading.bind(path)
	if offer.has("continue_owner"): load_offer = _load_continued_slot.bind(offer)
	elif offer.get("autosave", false): load_offer = load_autosave.bind(path)
	await _host.run_loading("Loading city…", String(offer.get("name", "City")), load_offer)
	if not _host.in_game:
		if not digest.is_empty():
			_failed_continue[path] = digest
			if _failed_continue.size() > AUTOSAVE_FILE_LIMIT + 2:
				_failed_continue.erase(_failed_continue.keys()[0])
		refresh_continue_offer()


func _load_continued_slot(offer: Dictionary) -> bool:
	_host.cloud_saves.coordinator.advance(Time.get_ticks_msec())
	var owner: String = offer["continue_owner"]
	var path := _host.cloud_saves.continue_slot(owner, offer["slot_id"])
	if path.is_empty(): return false
	if not await _host.session.load_during_loading(path, CitySession.LoadSource.PERSONAL, func() -> bool:
			_host.cloud_saves.coordinator.advance(Time.get_ticks_msec())
			return _host.cloud_saves.continue_slot(owner, offer["slot_id"]) == path): return false
	_join_rotation(offer.get("continue_rotation"), int(offer.get("saved_at", 0)))
	return true


func _continue_header(path: String) -> Dictionary:
	if _failed_continue.has(path):
		if FileAccess.get_sha256(path) == _failed_continue[path]: return {}
		_failed_continue.erase(path)
	return SaveFormat.read_header(path)


## Before the background recovery copy is written for the open city: a copy
## already there that belongs to another city, and was never opened again,
## moves into that city's autosaves instead of being overwritten.
## `announce`: a copy of the open city is about to be written there.
func preserve_unclaimed_recovery(path: String, announce: bool = true) -> Error:
	var error := _set_recovery_aside(path)
	if error == OK and announce: _announce_recovery_copy(path)
	return error


func _set_recovery_aside(path: String) -> Error:
	if not is_application_recovery_path(path) or not FileAccess.file_exists(path): return OK
	if holds_recovery_copy(_host.sim.city, path): return OK
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty() and FileAccess.get_open_error() != OK: return ERR_FILE_CANT_READ
	var record := recovery_record(path)
	var origin := _recovery_origin(path, record)
	var manual: String = origin.manual
	# Written with nothing unsaved, and that save or a later one is still there.
	if record.get("saved", false) and not SaveFormat.read_header(manual).is_empty() \
			and (FileAccess.get_sha256(manual) == record.get("manual_sha256") or not _newer_than_save(SaveFormat.read_header(path), manual)): return OK
	# Set aside before, when the copy that was to take its place went elsewhere.
	for kept in autosave_files():
		if FileAccess.get_size(kept) == bytes.size() and FileAccess.get_file_as_bytes(kept) == bytes: return OK
	# A separate group cannot displace an existing autosave or inherit its
	# manual destination from a filename shared by another revision.
	var group := "new-%08x" % (randi() & 0xffffffff)
	while not autosave_files(group).is_empty(): group = "new-%08x" % (randi() & 0xffffffff)
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(AUTOSAVE_DIR))
	if error != OK: return error
	var target := AUTOSAVE_DIR.path_join(group + ".1." + SaveFormat.EXTENSION)
	error = SaveFormat._write_replacement(target, bytes)
	if error == OK:
		var ledger := _read_autosave_ledger()
		if record.get("group") is String: ledger.origin[group] = record.group
		if not manual.is_empty(): ledger.named[group] = manual
		if not origin.cloud.is_empty(): ledger.cloud[target.get_file()] = origin.cloud.merged({"sha256": FileAccess.get_sha256(target)}, true)
		var base: Variant = record.get("manual_sha256")
		if base is String and not base.is_empty() and _record_manual(record) == manual: ledger.base[target.get_file()] = {"sha256": FileAccess.get_sha256(target), "save": base}
		_write_autosave_ledger(ledger)
		_trim_autosaves(group)
	return error


# ── A city file from outside the game ────────────────────────────────────

## Open the `.sc2d` city or classic `.sc2` file at `path` as Load City →
## Browse and Import do, first offering to save an open city with unsaved
## changes. A request made while a dialog or loading screen is up waits for it.
func open_external(path: String) -> void:
	_external_waiting = path
	_advance_external()


func _advance_external() -> void:
	if _external_waiting.is_empty() or _city_action_blocked() or not _pending_city_action.is_empty() or not _after_save_action.is_empty(): return
	var path := _external_waiting
	_external_waiting = ""
	if _host.is_companion_session() or (_host.in_game and _host.sim.is_mayor_dismissed()): return
	if path.get_extension().to_lower() not in [SaveFormat.EXTENSION, "sc2"]:
		_host.notices.show("Cannot Open", "%s isn't a city this game can open." % path.get_file())
		return
	if not FileAccess.file_exists(path):
		_host.notices.show("Cannot Open", "%s couldn't be found." % path.get_file())
		return
	_external_path = path
	request_city_action(&"open_file")


func _open_external_now() -> void:
	var path := _external_path
	_external_path = ""
	if path.is_empty(): return
	if _host.title_screen.visible: _host.window_manager.close_all()
	if path.get_extension().to_lower() == "sc2":
		_host.run_loading("Importing classic city…", path.get_file(), _import_external_classic.bind(path))
	elif not autosave_group(path).is_empty():
		_host.run_loading("Loading city…", path.get_file(), load_autosave.bind(path))
	else:
		_host.run_loading("Loading city…", path.get_file(), _host.session.load_during_loading.bind(path, CitySession.LoadSource.BROWSED))


## Keep the original in Files after a successful import, outside the pending
## list. Cancelled or failed imports stay available for retry.
func _import_external_classic(path: String) -> bool:
	if not _host.session.import_city(path): return false
	if path in MobilePlatform.received_classic_cities(_host.incoming_environment):
		var archive := path.get_base_dir().path_join("Imported")
		if DirAccess.make_dir_recursive_absolute(archive) == OK:
			var target := archive.path_join(path.get_file())
			if FileAccess.file_exists(target):
				target = archive.path_join("%s-%s.sc2" % [path.get_file().get_basename(), CloudSaveTypes.uuid()])
			DirAccess.rename_absolute(path, target)
		_host.refresh_received_classic_count()
	return true


# ── The Autosave setting ─────────────────────────────────────────────────

## Settings → General → Autosave: show the stored choice when the window is
## first built and store a new one when the player picks it.
func _bind_autosave_option() -> void:
	var options := _host.windows.get("options") as OptionsWindow
	if options == null or (_autosave_options != null and _autosave_options.get_ref() == options): return
	_autosave_options = weakref(options)
	options.set_autosave_minutes(autosave_minutes())
	options.option_changed.connect(func(key: StringName, value: Variant) -> void:
		if key != &"autosave_minutes" or not (value is int or value is float) or int(value) not in AUTOSAVE_INTERVALS: return
		_host.prefs.set_value("autosave_minutes", int(value))
		_autosave_since = -1)
