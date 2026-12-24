# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Phones warn a game before they close it for using too much memory. On a
## warning, autosave the city if it changed, then free what the 3D view can
## build again. Both wait for a loading screen to finish, and the autosave for
## a quiet moment (CityFileFlow decides what counts as one).
extends Node

const RETRY_SECONDS := 0.5
## A moment that stays busy this long is not waited for any further.
const GIVE_UP_SECONDS := 60.0

var _host: GameHost
var _waited := 0.0
var _next := 0.0
var _release_due := false


func _init(host: GameHost) -> void:
	_host = host
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	set_process(false)


func _notification(what: int) -> void:
	if what != NOTIFICATION_OS_MEMORY_WARNING or not is_node_ready(): return
	_waited = 0.0
	_release_due = true
	_next = 0.0
	set_process(true)


func _process(delta: float) -> void:
	# A slow load can outlast the wait, and memory is shortest then.
	if not _host.loading_screen.visible: _waited += delta
	_next -= delta
	if _next > 0.0: return
	_next = RETRY_SECONDS
	if not _host.loading_screen.visible:
		var saved := _autosave()
		if _release_due:
			_release_due = false
			_host.city_view_3d.release_memory()
		if saved: _waited = GIVE_UP_SECONDS
	if _waited >= GIVE_UP_SECONDS: set_process(false)


## Take the timed autosave early, under its own rules: only a changed city,
## only at a quiet moment, never with autosaves turned off. Warnings that come
## close together rewrite the newest copy. False while the moment is not quiet.
func _autosave() -> bool:
	var files := _host.files
	var minutes := files.autosave_minutes()
	if minutes <= 0 or not _host.in_game: return true
	files.advance_autosave()
	var due := maxi(Time.get_ticks_msec(), files._autosave_since + minutes * 60000)
	files.advance_autosave(due, true)
	var waiting := files._autosave_since >= 0 and files._autosave_since < due
	# The interval starts again now rather than at the moment asked about.
	if files._autosave_since == due: files._autosave_since = Time.get_ticks_msec()
	return not waiting
