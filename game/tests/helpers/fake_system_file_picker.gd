# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends RefCounted

var completion: Callable
var kind: SystemFilePicker.Kind

func open(requested_kind: SystemFilePicker.Kind, _window: Window, completed: Callable) -> Error:
	kind = requested_kind
	completion = completed
	return OK

func finish(path: String = "", error: Error = OK, temporary: bool = false) -> void:
	var callback := completion
	completion = Callable()
	callback.call(path, error, temporary)
