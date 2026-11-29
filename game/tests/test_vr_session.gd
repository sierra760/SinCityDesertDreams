# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The headset session without a headset: companion detection, focus
## reporting and the comfort settings file.
extends "res://tests/test_case.gd"

const PREFS := "user://test_vr_session.cfg"

func after_each() -> void:
	if FileAccess.file_exists(PREFS): DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS))

func test_an_ordinary_run_is_not_the_companion() -> void:
	check(not OS.get_cmdline_user_args().has(XrSession.USER_ARGUMENT))
	check(not XrSession.openxr_running(), "no OpenXR runtime in the test run")
	check(not XrSession.is_companion(), "the normal game starts at the title, not the VR lobby")

func test_desktop_session_never_touches_a_viewport() -> void:
	var session := XrSession.new()
	root.add_child(session)
	check(not session.start(), "no headset: desktop test mode")
	check(not session.xr_active)
	var viewport := SubViewport.new()
	root.add_child(viewport)
	session.attach(viewport)
	check(not viewport.use_xr, "desktop mode never asks a viewport for XR output")
	check_eq(session.attached_viewport(), viewport)
	var ticks := Engine.physics_ticks_per_second
	session.set_refresh_rate(90)
	check_eq(session.refresh_rate, 90.0)
	session.set_refresh_rate(60)
	check_eq(session.refresh_rate, XrSession.DEFAULT_REFRESH_RATE, "only 72 and 90 Hz are offered")
	check_eq(Engine.physics_ticks_per_second, ticks, "desktop mode keeps the physics rate")
	viewport.free()
	session.free()

func test_focus_changes_are_reported_once() -> void:
	var session := XrSession.new()
	root.add_child(session)
	var seen: Array[bool] = []
	session.focus_changed.connect(func(on: bool) -> void: seen.append(on))
	check(session.has_focus())
	session._on_visible()
	session._on_visible()
	check(not session.has_focus(), "visible but unfocused: the system menu or the headset off")
	session._on_focussed()
	check_eq(seen, [false, true] as Array[bool])
	var stops := [0]
	session.stopping.connect(func() -> void: stops[0] += 1)
	# Taking a standalone headset off stops the session until it is worn again.
	session._on_session_stopping()
	check_eq(stops[0], 0, "a stopped session pauses the companion instead of closing it")
	check(not session.has_focus())
	session._on_focussed()
	session._on_stopping()
	check_eq(stops[0], 1)
	check(not session.has_focus())
	session.free()

func test_comfort_settings_round_trip_beside_the_display_settings() -> void:
	var display := ViewPreferences.DEFAULTS.duplicate()
	display["explore_sensitivity"] = 2.0
	check_eq(ViewPreferences.write(display, PREFS), OK)
	check_eq(VrPreferences.read(PREFS), VrPreferences.sanitize({}), "defaults before anything is stored")
	var comfort := {"vr_vignette": false, "vr_vignette_strength": .3, "vr_turn_mode": "smooth", "vr_refresh_rate": 90}
	check_eq(VrPreferences.write(comfort, PREFS), OK)
	var read := VrPreferences.read(PREFS)
	check_eq(read.vr_vignette, false)
	check(is_equal_approx(float(read.vr_vignette_strength), .3))
	check_eq(read.vr_turn_mode, "smooth")
	check_eq(read.vr_refresh_rate, 90)
	check_eq(read.vr_snap_angle, 45, "snap turns are 45 degrees by default")
	check(is_equal_approx(float(ViewPreferences.read(PREFS).explore_sensitivity), 2.0), "display settings untouched")
	# The display settings writer keeps the comfort section too.
	check_eq(ViewPreferences.write(display, PREFS), OK)
	check_eq(VrPreferences.read(PREFS).vr_turn_mode, "smooth")

func test_bad_comfort_values_fall_back() -> void:
	var clean := VrPreferences.sanitize({"vr_vignette": "yes", "vr_vignette_strength": 9.0, "vr_turn_mode": "spin", "vr_snap_angle": 7, "vr_refresh_rate": 120})
	check_eq(clean.vr_vignette, true)
	check_eq(clean.vr_vignette_strength, 1.0)
	check_eq(clean.vr_turn_mode, "snap")
	check_eq(clean.vr_snap_angle, 45)
	check_eq(clean.vr_refresh_rate, 72)

func test_launch_arguments_are_read_by_name() -> void:
	var arguments := PackedStringArray(["--vr-companion", "--vr-join=192.168.1.20:47240", "--vr-code=123456"])
	check_eq(XrSession.user_arg("--vr-join=", "", arguments), "192.168.1.20:47240")
	check_eq(XrSession.user_arg("--vr-code=", "", arguments), "123456")
	check_eq(XrSession.user_arg("--vr-report=", "none", arguments), "none", "an absent argument gives the fallback")
	check_eq(XrSession.user_arg("--vr-join=", "fallback"), "fallback", "the test run has no launch shortcut")

func test_headset_crowds_are_half_the_desktop_budgets() -> void:
	check_eq(XrSession.crowd_share, 1.0, "desktop runs keep their crowds")
	var parent := Node3D.new()
	root.add_child(parent)
	var camera := Camera3D.new()
	parent.add_child(camera)
	var manager := ExploreActorDetailManager.new()
	manager.bind(parent)
	var people: Array[Dictionary] = []
	for i in 30:
		people.append({"id":"ambient:%03d" % i, "kind":"pedestrian", "variant":i % 16, "position":Vector3(0, 0, -1.0), "yaw":0.0,
			"speed":.09, "steering":0.0, "airborne":false, "phase":.37})
	manager.update(people, camera)
	check_eq(int(manager.debug_state().pedestrian_rigs), ExploreActorDetailManager.RIG_LIMIT, "sixteen detailed walkers on a desktop")
	XrSession.crowd_share = XrSession.HEADSET_CROWD_SHARE
	manager.update(people, camera)
	check_lt(int(manager.debug_state().pedestrian_rigs), ExploreActorDetailManager.RIG_LIMIT/2+1, "eight in a headset")
	XrSession.crowd_share = 1.0
	manager.clear()
	parent.free()

## Stands in for the runtime's frame synthesis extension.
class FakeSynthesis extends RefCounted:
	var enabled := true
	var relax_frame_interval := false
	func is_available() -> bool: return true

func test_frame_synthesis_is_a_fallback_for_slow_cities() -> void:
	var session := XrSession.new()
	root.add_child(session)
	var fake := FakeSynthesis.new()
	session.synthesis = fake
	session.set_frame_synthesis(false)
	check(not fake.enabled, "frame synthesis starts off")
	# Not watched (the lobby): a slow frame rate changes nothing.
	for i: int in 200: session.watch_frame_rate(0.1, 40.0)
	check(not session.frame_synthesis_active())
	session.frame_synthesis_watch = true
	# Explore's first seconds settle; a short dip is not a slow city.
	for i: int in int(XrSession.FALLBACK_SETTLE * 10.0): session.watch_frame_rate(0.1, 40.0)
	check(not session.frame_synthesis_active(), "slow frames while Explore settles are ignored")
	for i: int in 30: session.watch_frame_rate(0.1, 40.0)
	session.watch_frame_rate(0.1, 72.0)
	for i: int in 30: session.watch_frame_rate(0.1, 40.0)
	check(not session.frame_synthesis_active(), "two short dips do not add up")
	for i: int in int(XrSession.FALLBACK_SECONDS * 10.0) + 1: session.watch_frame_rate(0.1, 60.0)
	check(fake.enabled and fake.relax_frame_interval, "a steady shortfall turns on synthesis at half rate")
	session.frame_synthesis_watch = false
	check(not fake.enabled and not fake.relax_frame_interval, "leaving Explore renders every frame again")
	# A city that holds the rate never falls back.
	session.frame_synthesis_watch = true
	for i: int in 200: session.watch_frame_rate(0.1, 71.0)
	check(not session.frame_synthesis_active())
	session.queue_free()


func test_a_slow_stretch_does_not_keep_synthesis_on_for_good() -> void:
	var session := XrSession.new()
	root.add_child(session)
	var fake := FakeSynthesis.new()
	session.synthesis = fake
	session.set_frame_synthesis(false)
	session.frame_synthesis_watch = true
	for i: int in int(XrSession.FALLBACK_SETTLE * 10.0) + 1: session.watch_frame_rate(0.1, 72.0)
	while not fake.enabled: session.watch_frame_rate(0.1, 50.0)
	# Synthesized frames read as half rate; that is not a reason to try again early.
	for i: int in int(XrSession.RETRY_SECONDS * 10.0) - 5: session.watch_frame_rate(0.1, 36.0)
	check(fake.enabled, "synthesis stays on until the retry")
	for i: int in 5: session.watch_frame_rate(0.1, 36.0)
	check(not fake.enabled and not fake.relax_frame_interval, "after a while every frame is rendered again")
	# The city is still slow: synthesis comes straight back.
	for i: int in int((XrSession.RETRY_SETTLE + XrSession.RETRY_FALLBACK_SECONDS) * 10.0) + 1: session.watch_frame_rate(0.1, 50.0)
	check(fake.enabled and fake.relax_frame_interval, "a failed retry returns to synthesis within a second or so")
	# Next time the slow stretch has passed: full rate holds and stays.
	for i: int in int(XrSession.RETRY_SECONDS * 10.0) + 1: session.watch_frame_rate(0.1, 36.0)
	check(not fake.enabled, "the next retry")
	for i: int in 300: session.watch_frame_rate(0.1, 72.0)
	check(not fake.enabled, "a retry that holds the rate keeps rendering every frame")
	for i: int in int(XrSession.FALLBACK_SECONDS * 10.0) - 5: session.watch_frame_rate(0.1, 60.0)
	check(not fake.enabled, "after a good retry the ordinary four-second patience applies")
	for i: int in 10: session.watch_frame_rate(0.1, 60.0)
	check(fake.enabled, "and a new steady shortfall falls back again")
	session.frame_synthesis_watch = false
	check(not fake.enabled, "leaving Explore renders every frame")
	session.queue_free()


func test_a_standalone_headset_does_not_draw_the_app_window() -> void:
	check(XrSession.pauses_window("Android", true), "a standalone headset never shows the window")
	check(not XrSession.pauses_window("Android", false), "no headset session, normal window")
	check(not XrSession.pauses_window("Windows", true), "a desktop headset keeps its mirror window")
	check(not XrSession.pauses_window("macOS", true))
	var session := XrSession.new()
	root.add_child(session)
	session._pause_window(true)
	check(session.window_paused)
	session.stop()
	check(not session.window_paused, "stopping the session draws the window again")
	session.free()
