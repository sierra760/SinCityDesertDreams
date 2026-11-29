# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A stand-in for QrCodeReader: decode() answers whatever the test put in
## `answers`, from the worker thread the lobby uses, and counts its calls.
extends RefCounted

var answers := PackedStringArray()
var calls := 0
var _mutex := Mutex.new()


func available() -> bool:
	return true

func decode(_image: Image) -> PackedStringArray:
	_mutex.lock()
	calls += 1
	var found := answers.duplicate()
	_mutex.unlock()
	return found

func call_count() -> int:
	_mutex.lock()
	var count := calls
	_mutex.unlock()
	return count
