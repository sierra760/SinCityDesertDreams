# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Headset controllers as an Explore input source.
extends "res://tests/test_case.gd"

const DT := 1.0/60.0

func _source() -> VrInputSource:
	var source := VrInputSource.new()
	source.sample({}, DT)
	return source

func test_left_stick_moves_like_the_keyboard() -> void:
	var source := _source()
	var frame := source.sample({"left_stick": Vector2(0, 1)}, DT)
	check_eq(frame.move, Vector2(0, -1), "stick forward is the keyboard's forward")
	frame = source.sample({"left_stick": Vector2(1, 0)}, DT)
	check_eq(frame.move, Vector2(1, 0), "stick right strafes or steers right")
	frame = source.sample({"left_stick": Vector2(.05, .05)}, DT)
	check_eq(frame.move, Vector2.ZERO, "a resting stick inside the dead zone does nothing")
	frame = source.sample({"left_stick": Vector2(1, 1)}, DT)
	check(frame.move.length() <= 1.0001)

const WALK := ExploreActorProfile.Mode.WALK
const DRIVE := ExploreActorProfile.Mode.DRIVE
const FLY := ExploreActorProfile.Mode.FLY

func test_on_foot_buttons_follow_quest_conventions() -> void:
	var source := _source()
	var held := {"a": true, "b": true, "right_trigger": 1.0, "right_grip": true}
	var frame := source.sample(held, DT)
	check(frame.jump, "A jumps")
	check(frame.interact, "the right grip interacts")
	check(frame.attack, "the right trigger swings")
	check(frame.next_weapon, "B picks the next weapon")
	frame = source.sample(held, DT)
	check(not (frame.jump or frame.interact or frame.attack or frame.next_weapon), "holding repeats nothing")
	frame = source.sample({"right_trigger": .3}, DT)
	frame = source.sample({"right_trigger": .9}, DT)
	check(frame.attack, "a light touch is not a pull; a full pull is")
	source.sample({"menu": true}, DT)
	check(source.menu_pressed)
	source.sample({"menu": true}, DT)
	check(not source.menu_pressed)

func test_a_stick_click_sprints_until_the_player_stops() -> void:
	var source := _source()
	var walking := {"left_stick": Vector2(0, 1)}
	var clicked := {"left_stick": Vector2(0, 1), "left_stick_click": true}
	check(not source.sample(walking, DT).sprint, "walking alone does not sprint")
	check(source.sample(clicked, DT).sprint, "a click starts sprinting")
	check(source.sample(walking, DT).sprint, "and it lasts after the click")
	check(source.sample(walking, DT).sprint)
	check(not source.sample(clicked, DT).sprint, "a second click stops it")
	source.sample(walking, DT)
	check(source.sample(clicked, DT).sprint, "on again")
	check(not source.sample({}, DT).sprint, "letting the stick go ends the sprint")
	check(not source.sample(walking, DT).sprint, "and walking on is a walk again")

func test_arming_waits_for_release() -> void:
	var source := _source()
	var held := {"right_grip": true, "left_stick": Vector2(0, 1), "right_trigger": 1.0}
	source.arm(held)
	var frame := source.sample(held, DT)
	check(not frame.interact, "a grip held into Explore does not interact")
	check(not frame.attack, "nor a held trigger swing")
	check_eq(frame.move, Vector2.ZERO, "a stick held into Explore does not walk")
	frame = source.sample({}, DT)
	frame = source.sample(held, DT)
	check(frame.interact)
	check_eq(frame.move, Vector2(0, -1))

func test_snap_turn_once_per_push() -> void:
	var source := _source()
	source.sample({"right_stick": Vector2(.9, 0)}, DT)
	check(source.snapped)
	check(is_equal_approx(source.turn, -deg_to_rad(45.0)), "right turns clockwise by 45 degrees")
	source.sample({"right_stick": Vector2(.9, 0)}, DT)
	check_eq(source.turn, 0.0, "one turn per push")
	source.sample({"right_stick": Vector2(.1, 0)}, DT)
	source.sample({"right_stick": Vector2(-.9, 0)}, DT)
	check(is_equal_approx(source.turn, deg_to_rad(45.0)), "left turns the other way")
	source.configure({"vr_snap_angle": 30})
	source.sample({"right_stick": Vector2(.1, 0)}, DT)
	source.sample({"right_stick": Vector2(.9, 0)}, DT)
	check(is_equal_approx(source.turn, -deg_to_rad(30.0)), "30 degrees when chosen")

func test_smooth_turn_option() -> void:
	var source := _source()
	source.configure({"vr_turn_mode": "smooth", "vr_smooth_turn_speed": 90.0})
	source.sample({"right_stick": Vector2(1, 0)}, .05)
	check(is_equal_approx(source.turn, -deg_to_rad(4.5)), "90 degrees a second")
	check(not source.snapped)

func test_driving_uses_the_triggers_for_speed() -> void:
	var source := _source()
	var frame := source.sample({"right_trigger": .6, "left_stick": Vector2(-1, 0)}, DT, DRIVE)
	check(is_equal_approx(frame.move.y, -.6), "the right trigger accelerates with its pressure")
	check_eq(frame.move.x, -1.0, "the left stick steers, at full lock without losing speed")
	check(not frame.attack, "the trigger never swings a weapon from the seat")
	frame = source.sample({"left_trigger": 1.0}, DT, DRIVE)
	check_eq(frame.move.y, 1.0, "the left trigger works against the motion: brake, then reverse")
	frame = source.sample({"left_stick": Vector2(0, 1)}, DT, DRIVE)
	check_eq(frame.move.y, 0.0, "pushing the stick forward does not drive")
	frame = source.sample({"right_grip": true}, DT, DRIVE)
	check(frame.interact, "the right grip gets out")
	frame = source.sample({"b": true}, DT, DRIVE)
	check(not frame.next_weapon)

func test_flying_climbs_on_the_triggers() -> void:
	var source := _source()
	var frame := source.sample({"right_trigger": 1.0}, DT, FLY)
	check_eq(frame.vertical, 1.0, "the right trigger climbs")
	frame = source.sample({"left_trigger": .5}, DT, FLY)
	check_eq(frame.vertical, -.5, "the left trigger descends")
	frame = source.sample({"right_stick": Vector2(0, 1)}, DT, FLY)
	check_eq(frame.vertical, 0.0, "the right stick no longer climbs")
	frame = source.sample({"left_stick": Vector2(1, 0)}, DT, FLY)
	check_eq(frame.move, Vector2(1, 0), "the left stick flies sideways")
	source.sample({"right_stick": Vector2(.1, 0)}, DT, FLY)
	source.sample({"right_stick": Vector2(.9, 0)}, DT, FLY)
	check(source.snapped, "the right stick turns")
	frame = source.sample({"right_trigger": 1.0}, DT, WALK)
	check_eq(frame.vertical, 0.0, "walking never climbs")

func test_combined_with_the_keyboard() -> void:
	var source := _source()
	var vr := source.sample({"left_stick": Vector2(0, 1), "a": true}, DT)
	var keys := ExploreInputFrame.idle()
	keys.move = Vector2(1, 0)
	var frame := ExploreInputFrame.combined(keys, vr)
	check(frame.jump)
	check(frame.move.length() <= 1.0001)
