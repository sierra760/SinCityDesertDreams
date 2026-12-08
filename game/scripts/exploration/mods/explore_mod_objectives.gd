# SPDX-License-Identifier: GPL-3.0-or-later
class_name ExploreModObjectives
extends RefCounted
## Seconds of play an objective must have been still before a change to it
## counts as something new. One that keeps updating (a clock, a distance) is
## one job, and does not keep taking the line back from a job started later.
const SETTLED_SECONDS := 3.0
var _owned: Dictionary = {}
var _clock := 0.0
var _serial := 0

## Count Explore play time; paused time never makes an objective look still.
func advance(delta: float) -> void:
	_clock += maxf(0.0,delta)

func set_objective(owner: String, key: String, text: String, status: String) -> Dictionary:
	if key.is_empty() or text.to_utf8_buffer().size() > 4096 or status not in ["active","completed","failed"]: return {"code":"invalid_argument"}
	var entries: Dictionary = _owned.get(owner,{})
	if entries.size() >= 8 and not entries.has(key): return {"code":"quota_exceeded"}
	var previous: Dictionary = entries.get(key,{})
	var entry := {"owner":owner,"key":key,"text":text,"status":status,"rank":int(previous.get("rank",0)),"changed":float(previous.get("changed",_clock))}
	if previous.is_empty() or previous.text != text or previous.status != status:
		# A new objective, a new status, or new text after a still spell is the
		# job the player just started or that just moved on: it becomes the most
		# recent. A steadily updating one only takes over from a still one.
		var fresh: bool = previous.is_empty() or previous.status != status or _clock-float(previous.changed) >= SETTLED_SECONDS
		if fresh or not _tracked_is_updating():
			_serial += 1
			entry.rank = _serial
		entry.changed = _clock
	entries[key] = entry
	_owned[owner] = entries
	return {"code":"ok"}

## True while the most recent active objective changed within the still spell.
func _tracked_is_updating() -> bool:
	var tracked: Dictionary = {}
	for entries: Dictionary in _owned.values():
		for entry: Dictionary in entries.values():
			if entry.status == "active" and (tracked.is_empty() or int(entry.rank) > int(tracked.rank)): tracked = entry
	return not tracked.is_empty() and _clock-float(tracked.changed) < SETTLED_SECONDS

static func _public(entry: Dictionary) -> Dictionary:
	return {"owner":entry.owner,"key":entry.key,"text":entry.text,"status":entry.status}

func list_owned(owner: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in _owned.get(owner,{}).values(): result.append(_public(entry))
	return result

func remove(owner: String, key: String) -> Dictionary:
	if _owned.has(owner): _owned[owner].erase(key)
	return {"code":"ok"}

## Every pack's objectives, most recent first: the first active one is the job
## the player last started or that last moved on, and when it ends the next
## most recent active one follows.
func journal() -> Array[Dictionary]:
	var ranked: Array[Dictionary] = []
	for entries: Dictionary in _owned.values():
		for entry: Dictionary in entries.values(): ranked.append(entry)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.rank) > int(b.rank))
	var result: Array[Dictionary] = []
	for entry: Dictionary in ranked: result.append(_public(entry))
	return result

func clear_owner(owner: String) -> void: _owned.erase(owner)
