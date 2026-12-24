# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## When an emergency is over the player is told what it destroyed, once, and
## can step the camera through the damaged places from that notice or from
## Disasters → Next Damaged Site until every place has been shown.
class_name DisasterDamageReview
extends RefCounted

const TITLE := "Damage Report"
const ACTION := &"next_damage_site"
const NEXT := "Next Damaged Site"
## Shown when the action is used with no damaged place left to show.
const NOTHING := "There are no damaged sites to show right now."
## What was lost, in the order it is read out: count, one, many.
const WORDS: Array = [
	["buildings", "building", "buildings"],
	["roads", "road tile", "road tiles"],
	["rail", "rail tile", "rail tiles"],
	["lines", "power line tile", "power line tiles"],
	["farms", "farm tile", "farm tiles"],
	["trees", "tile of trees", "tiles of trees"],
]


## Keep the menu entry in step with the list and announce a finished report.
static func sync(host: GameHost) -> void:
	var disasters := _disasters(host)
	var left := disasters.damage_sites_left() if disasters != null else 0
	host.menu_bar.set_enabled(ACTION, left > 0)
	if left <= 0 or host.is_companion_session() or host.sim.is_mayor_dismissed():
		return
	var report := disasters.damage_report()
	if bool(report["told"]):
		return
	disasters.mark_damage_report_told()
	host.notices.queue(TITLE, summary(report), [[NEXT, &"next"], ["Later", &"ok"], ["Clear List", &"clear"]],
		func(choice: StringName) -> void: _answer(host, choice), false, "", true)


## The losses in plain words.
static func summary(report: Dictionary) -> String:
	var parts: PackedStringArray = []
	for entry: Array in WORDS:
		var count := int(report.get(entry[0], 0))
		if count > 0:
			parts.append("%s %s" % [NoticeLines.grouped(count), entry[1] if count == 1 else entry[2]])
	var lost := "nothing that can be counted"
	if parts.size() == 1:
		lost = parts[0]
	elif parts.size() > 1:
		var last := parts[parts.size() - 1]
		parts.remove_at(parts.size() - 1)
		lost = ", ".join(parts) + " and " + last
	var sites := int(report.get("sites", 0))
	var earlier := int(report.get("earlier", 0))
	var broken: Array = report.get("broken", [])
	var order := "%s %sshows each place in turn" % [NEXT, "" if broken.is_empty() else "starts where the supply was cut and "]
	if earlier > 0:
		order += ", then the %s %s from earlier damage that you have not seen" % [
			NoticeLines.grouped(earlier), "place" if earlier == 1 else "places"]
	return "The emergency is over. The city lost %s, in %s %s.\n\n%s%s. It stays in the Disasters menu until you have seen them all." % [
		lost, NoticeLines.grouped(sites), "place" if sites == 1 else "places", outage_text(report), order]


## The buildings still standing that the emergency left dark or dry, as a
## paragraph of its own, or "" when there are none.
static func outage_text(report: Dictionary) -> String:
	var dark := int(report.get("unpowered", 0))
	var dry := int(report.get("unwatered", 0))
	if dark <= 0 and dry <= 0:
		return ""
	var first := dark if dark > 0 else dry
	var text := "%s %s lost %s" % [NoticeLines.grouped(first), "building" if first == 1 else "buildings", "power" if dark > 0 else "water"]
	if dark > 0 and dry > 0:
		text += " and %s lost water" % NoticeLines.grouped(dry)
	# With no break to join, it is the supply itself that failed.
	var broken: Array = report.get("broken", [])
	if broken.is_empty():
		return text + ". Check your power plants and water pumps.\n\n"
	return text + ". Reconnect them with %s.\n\n" % (
		"power lines and pipes" if broken.size() > 1 else ("power lines" if broken.has(&"power") else "pipes"))


## Center the Build view on the next damaged place.
static func show_next(host: GameHost) -> void:
	if host.stage != GameHost.Stage.PLAY or host.is_input_blocked():
		return
	var disasters := _disasters(host)
	if disasters == null:
		return
	var report := disasters.damage_report()
	var total := int(report.get("sites", 0)) + int(report.get("earlier", 0))
	var point := disasters.next_damage_site()
	if point.x < 0:
		host.show_message(NOTHING)
		host.refresh_toolbar()
		return
	if host.is_exploring():
		host.explore_switch.leave()
	host.cancel_map_gesture()
	host.presentation.set_view_mode(CityPresentationController.ViewMode.SURFACE)
	host.presentation.set_overlay(&"")
	host.city_view_3d.set_center_cell(point)
	host.follow_disaster = false
	var left := disasters.damage_sites_left()
	var message := "Damaged site %d of %d" % [total - left, total]
	match disasters.break_at(point):
		&"power": message += ": power cut here. Join the two sides with a power line."
		&"water": message += ": water cut here. Join the two sides with a pipe."
		_: message += "."
	if left == 0:
		message += " That is the last one."
	host.show_message(message)
	host.refresh_toolbar()


static func _answer(host: GameHost, choice: StringName) -> void:
	var disasters := _disasters(host)
	if disasters == null:
		return
	match choice:
		&"next":
			show_next(host)
		&"clear":
			disasters.dismiss_damage_report()
			host.refresh_toolbar()
		_:
			host.show_message("Disasters → %s shows the damage." % NEXT)


static func _disasters(host: GameHost) -> DisasterSystem:
	if host.stage != GameHost.Stage.PLAY or not host.in_game or host.sim == null:
		return null
	return host.sim.get_system(&"disasters") as DisasterSystem
