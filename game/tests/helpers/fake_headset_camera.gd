# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A stand-in for HeadsetCamera with the same signals and methods. A test
## answers the permission question and feeds frames itself.
extends Node

signal frame(image: Image)
signal permission_result(granted: bool)
signal failed(reason: String)

var starts := 0
var stops := 0
var running := false
var start_result := true
## What the real camera would say for a refusal.
var denial := "The camera was not allowed. Choose your Build device from the list, or enter its code."


func start() -> bool:
	starts += 1
	running = start_result
	return start_result

func denial_reason() -> String:
	return denial

func stop() -> void:
	stops += 1
	running = false


## One grey camera frame, as the real camera delivers them.
func send_frame(size: Vector2i = Vector2i(320, 240)) -> void:
	if running: frame.emit(Image.create(size.x, size.y, false, Image.FORMAT_L8))
