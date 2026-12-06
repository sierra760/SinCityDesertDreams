# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Paces main-thread work across rendered frames.
extends RefCounted

const SLICE_USEC := 8000
signal _resume_frame

var live: bool
var _tree: SceneTree
var _show_phase: Callable
var _slice_usec: int
var _slice_started := Time.get_ticks_usec()
var _waiting_usec := 0
var _ground_previous: Dictionary = {}
var _worker: Thread
var _draining := false
var _waiting_for_frame := false


func _init(tree: SceneTree, show_phase: Callable = Callable(), slice_usec: int = SLICE_USEC, live_refresh: bool = false) -> void:
	_tree = tree
	_show_phase = show_phase
	_slice_usec = slice_usec
	live = live_refresh


func due() -> bool:
	return not _draining and Time.get_ticks_usec() - _slice_started >= _slice_usec


## Exclude the time spent waiting between slices from construction statistics.
func work_clock_usec() -> int:
	return Time.get_ticks_usec() - _waiting_usec


func stage(title: String) -> void:
	if _show_phase.is_valid(): _show_phase.call(title)
	if due(): await next_frame()


func next_frame() -> void:
	if _draining: return
	var sampling: Dictionary = {}
	if not _ground_previous.is_empty():
		sampling = CityGeometry3D.swap_ground_sampling(_ground_previous)
	var started := Time.get_ticks_usec()
	if live:
		_waiting_for_frame = true
		_tree.process_frame.connect(_continue_frame, CONNECT_ONE_SHOT)
		await _resume_frame
	else:
		await _tree.process_frame
	_slice_started = Time.get_ticks_usec()
	_waiting_usec += _slice_started - started
	if not sampling.is_empty():
		_ground_previous = CityGeometry3D.swap_ground_sampling(sampling)


func _continue_frame() -> void:
	if not _waiting_for_frame: return
	_waiting_for_frame = false
	_resume_frame.emit()


## Explicit edits and saves can require the completed update synchronously.
func finish_now() -> void:
	_draining = true
	if _tree.process_frame.is_connected(_continue_frame):
		_tree.process_frame.disconnect(_continue_frame)
	_continue_frame()


func begin_ground(city: City) -> void:
	_ground_previous = CityGeometry3D.begin_ground_sampling(city)


func end_ground() -> void:
	CityGeometry3D.end_ground_sampling(_ground_previous)
	_ground_previous = {}


## Run work on detached data. The single-threaded Web export can still
## present the stage before running the same work on its main thread.
func background(work: Callable) -> Variant:
	await next_frame()
	if OS.has_feature("web") and not OS.has_feature("threads"): return work.call()
	_worker = Thread.new()
	if _worker.start(work) != OK:
		_worker = null
		return work.call()
	while _worker.is_alive(): await next_frame()
	var result: Variant = _worker.wait_to_finish()
	_worker = null
	return result


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _worker != null and _worker.is_started():
		_worker.wait_to_finish()
