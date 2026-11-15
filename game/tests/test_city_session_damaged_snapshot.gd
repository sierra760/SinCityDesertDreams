# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A city whose simulation snapshot the simulation refuses is not opened as a
## frozen city: the player is told the file is damaged and the city that was
## open stays open.
extends "res://tests/exploration/async_test_case.gd"

const HostFixture := preload("res://tests/helpers/host_fixture.gd")

var host: GameHost


func before_each() -> void:
	root.size = Vector2i(1280, 800)
	host = HostFixture.make_host(self, "damaged-snapshot-tests")
	await HostFixture.settle(self, 2)


func after_each() -> void:
	host.free()
	await process_frame


func test_a_refused_snapshot_keeps_the_open_city() -> void:
	var open_city := host.sim.city
	open_city.name = "Keepsake"
	var damaged := host.sim.snapshot().duplicate(true)
	damaged.erase("clock_day")
	damaged["stats"] = "not a dictionary"
	check(SaveFormat.validate_snapshot(damaged) != "", "fixture: the snapshot is refused")
	var replacement := flat_city()
	replacement.name = "Broken"
	check(not host.begin_city(replacement, damaged, -1, null), "the damaged city is not opened")
	await HostFixture.settle(self, 2)
	check(host.sim.city == open_city, "the open city is still the one in play")
	check(host.in_game, "still in the game")
	check(host.notice_dialog.is_open(), "the player is told why")
	check_eq(host.notice_dialog.title_label.text, "Cannot Load")
	check(host.notice_dialog.body_label.text.contains("damaged"), host.notice_dialog.body_label.text)
