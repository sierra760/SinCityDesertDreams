# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A stand-in for CompanionLinkClient with the same signals, methods and
## properties. It records what the companion asks of it, and a test plays
## the Build device by emitting the signals (for example a city document read
## from a file).
extends Node

signal hosts_changed(hosts: Array)
signal joined
signal city_received(document: Dictionary)
signal city_updated(summary: Dictionary)
signal start_requested(at_house: bool)
signal pause_changed(paused: bool)
signal disconnected(reason: String)
signal host_stopping
signal casino_refused(reason: String)
signal approval_pending
signal approval_denied(reason: String)

var device_name := "Test headset"
var version := "test"
var start_center := Vector3.ZERO
var paused := true
var night_mode := false
var live_clock := false
var delta_seq := 0

var calls: Array[Array] = []
var discovering := false
var bound: Simulation
var poses: Array[Array] = []
var entered := 0
var left_messages: Array[String] = []
var progress: Array[Dictionary] = []
var join_error: Error = OK


func start_discovery() -> void:
	discovering = true
	calls.append(["start_discovery"])

func stop_discovery() -> void:
	discovering = false
	calls.append(["stop_discovery"])

func join(address: String, port: int, code: String) -> Error:
	calls.append(["join", address, port, code])
	return join_error

func join_any(addresses: PackedStringArray, port: int, code: String) -> Error:
	calls.append(["join_any", addresses, port, code])
	return join_error

func request_approval(address: String, port: int) -> Error:
	calls.append(["request_approval", address, port])
	return join_error

func leave() -> void:
	calls.append(["leave"])

func bind_simulation(sim: Simulation) -> void:
	bound = sim
	calls.append(["bind_simulation"])

func send_pose(position: Vector3, heading: float, mode: int) -> void:
	poses.append([position, heading, mode])

func report_explore_entered() -> void:
	entered += 1

func report_explore_left(message: String) -> void:
	left_messages.append(message)

func send_mod_progress(snapshot: Dictionary) -> void:
	progress.append(snapshot)


## The Build device answers a join with a city read from `path` (a native
## save), as the link delivers it: SaveFormat's load result plus the start
## view, the start choice and Night Mode.
func send_city(path: String, view_center: Vector3 = Vector3.ZERO, at_house: bool = false, night: bool = false) -> Dictionary:
	var document := SaveFormat.load(path)
	start_center = view_center
	night_mode = night
	document["view_center"] = view_center
	document["at_house"] = at_house
	document["night_mode"] = night
	joined.emit()
	city_received.emit(document)
	return document


## The link applied host changes to the bound city: {layers, fields, day, funds[, night]}.
func send_update(layers: Array, fields: Array = [], night: Variant = null) -> void:
	delta_seq += 1
	var summary := {"layers": layers, "fields": fields, "day": bound.city.day if bound != null else 0, "funds": bound.city.funds if bound != null else 0}
	if night is bool:
		night_mode = night
		summary["night"] = night
	city_updated.emit(summary)


func calls_named(name_: String) -> int:
	var count := 0
	for entry: Array in calls:
		if entry[0] == name_: count += 1
	return count
