# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The Help guide names the player's own keys, before and after rebinding.
extends "res://tests/test_case.gd"

class BindingHost extends Control:
	var controls := ControlBindings.new()

var holder: Control

func before_each() -> void:
	holder = Control.new()
	root.add_child(holder)

func after_each() -> void:
	root.remove_child(holder)
	holder.free()

func test_default_guide_names_the_default_keys() -> void:
	var help := HelpWindow.new()
	holder.add_child(help)
	help.open()
	var text := help.guide_text()
	check(not text.contains("{") and not text.contains("}"),"every key placeholder is filled")
	if MobilePlatform.uses_touch(): return
	for phrase: String in ["P pauses","W/A/S/D or the arrow keys","keys 1–5","R rotates","Hold B","Q inspects",
			"Shift sprints","Space jumps or brakes","F enters","Q and E climb","press F to step","press F to sit","Press V to cycle"]:
		check(text.contains(phrase),"default guide: "+phrase)

func test_rebound_keys_appear_when_help_opens() -> void:
	var host := BindingHost.new()
	holder.add_child(host)
	var help := HelpWindow.new()
	host.add_child(help)
	help.open()
	check_eq(host.controls.assign(&"rotate",0,KEY_T),"","fixture: rotate rebinds to T")
	check_eq(host.controls.assign(&"interact",0,KEY_G),"","fixture: interact rebinds to G")
	check_eq(host.controls.assign(&"pause",0,KEY_K),"","fixture: pause rebinds to K")
	check_eq(host.controls.assign(&"explore_camera",0,KEY_H),"","fixture: camera rebinds to H")
	check_eq(host.controls.assign(&"brake",0,KEY_V),"","fixture: brake rebinds to V")
	help.close()
	help.open()
	var text := help.guide_text()
	check(not text.contains("{"),"no placeholder is left")
	if MobilePlatform.uses_touch(): return
	for phrase: String in ["T rotates","G enters and exits vehicles","press G to step","press G to sit","K pauses",
			"Space jumps, V brakes","Press H to cycle"]:
		check(text.contains(phrase),"rebound guide: "+phrase)
	check(not text.contains("R rotates") and not text.contains("F enters") and not text.contains("press F"),"old keys are gone")

func test_explicit_bindings_take_precedence() -> void:
	var help := HelpWindow.new()
	holder.add_child(help)
	var bindings := ControlBindings.new()
	check_eq(bindings.assign(&"move_forward",0,KEY_I),"")
	check_eq(bindings.assign(&"move_left",0,KEY_J),"")
	check_eq(bindings.assign(&"move_back",0,KEY_K),"")
	check_eq(bindings.assign(&"move_right",0,KEY_L),"")
	help.controls = bindings
	help.open()
	if MobilePlatform.uses_touch(): return
	check(help.guide_text().contains("I/J/K/L or the arrow keys move or steer"),"rebound movement keys are listed")

# Guards against: the Camera row promising a two-finger swipe pans on every
# desktop, when Windows reports a vertical swipe as wheel scrolling (zoom).
func test_camera_swipe_wording_follows_the_operating_system() -> void:
	var bindings := ControlBindings.new()
	var row := ""
	for entry: Array in HelpWindow.ROWS:
		if String(entry[0]) == "Camera": row = String(entry[1])
	check(not row.is_empty(),"the desktop guide has a Camera row")
	var mac := HelpWindow.fill_keys(row,bindings,false,"macOS")
	check(mac.contains("a two-finger trackpad swipe."),"macOS: a two-finger swipe pans: "+mac)
	check(not mac.contains("vertical"),mac)
	var windows := HelpWindow.fill_keys(row,bindings,false,"Windows")
	check(windows.contains("a sideways two-finger touchpad swipe"),"Windows: only a sideways swipe pans: "+windows)
	check(windows.contains("the wheel (or a vertical two-finger touchpad swipe)"),"Windows: a vertical swipe zooms: "+windows)
	check(not windows.contains("two-finger trackpad swipe."),windows)
	for text: String in [mac,windows]:
		check(not text.contains("{") and not text.contains("}"),"no placeholder left: "+text)

# Guards against: the touch guide leaving players without a way to quiet the
# game, since iOS sound plays in Silent mode (Playback session).
func test_touch_guide_explains_silent_mode() -> void:
	var row: Array = []
	for entry: Array in HelpWindow.ROWS:
		if String(entry[0]) == "iPhone / iPad sound": row = entry
	check(row.size() == 3,"the guide has an iPhone / iPad sound row")
	if row.size() != 3: return
	check_eq(String(row[2]),"ios","the sound row is shown only to iPhone and iPad players")
	check(String(row[1]).contains("Silent mode") and String(row[1]).contains("Settings → Sound"),String(row[1]))
	check(HelpWindow.shows_row("touch",true,true) and not HelpWindow.shows_row("touch",false,false))
	check(HelpWindow.shows_row("ios",true,true,"iOS") and not HelpWindow.shows_row("ios",true,true,"Android"))


# Guards against: the Night Mode row always naming N, even after the key was
# rebound, and naming a key on a touch device without a keyboard.
func test_night_mode_row_names_the_bound_key() -> void:
	var row := ""
	for entry: Array in HelpWindow.ROWS:
		if String(entry[0]) == "View → Night Mode": row = String(entry[1])
	check(not row.is_empty(),"the guide has a Night Mode row")
	var bindings := ControlBindings.new()
	check(HelpWindow.fill_keys(row,bindings,false,"macOS").ends_with("Shortcut: N."),"default key")
	check_eq(bindings.assign(&"night_mode",0,KEY_K),"","fixture: night mode rebinds to K")
	var rebound := HelpWindow.fill_keys(row,bindings,false,"macOS")
	check(rebound.ends_with("Shortcut: K.") and not rebound.contains(" N"),"rebound key: "+rebound)
	var touch := HelpWindow.fill_keys(row,bindings,true,"iOS")
	check(not touch.contains("Shortcut"),"no key on touch: "+touch)
	check(not touch.contains("{") and not touch.contains("}"),touch)


# iOS Files and Silent mode guidance appears only on iOS.
func test_ios_only_rows_stay_off_other_touch_devices() -> void:
	for entry: Array in HelpWindow.ROWS:
		if entry.size() < 2: continue
		var text := String(entry[0]) + " " + String(entry[1])
		var tag := String(entry[2]) if entry.size() > 2 else ""
		if text.contains("Files app") or text.contains("Silent mode") or text.contains("On My iPhone"):
			check_eq(tag,"ios","iOS-only guidance is tagged for iOS: "+String(entry[0]))
	check(not HelpWindow.shows_row("ios",true,false,"Android"),"Android tablets skip iOS rows")
	check(not HelpWindow.shows_row("ios",false,false,"iOS"),"a keyboard-and-mouse guide skips iOS rows")
	check(HelpWindow.shows_row("android",true,true,"Android") and not HelpWindow.shows_row("android",true,true,"iOS"))
	var android_files := false
	for entry: Array in HelpWindow.ROWS:
		if entry.size() > 2 and String(entry[2]) == "android" and String(entry[1]).contains("Downloads"): android_files = true
	check(android_files,"Android players learn where the picker opens")


# Guards against: Help describing a clock that starts by itself. A newly
# founded city waits paused, like a loaded or included one, and the rows say
# how to start it.
func test_speed_rows_say_which_cities_open_paused() -> void:
	var rows := 0
	var bindings := ControlBindings.new()
	for entry: Array in HelpWindow.ROWS:
		if String(entry[0]) != "Choose a speed": continue
		rows += 1
		var text := String(entry[1])
		check(not text.contains("Cities open paused"),"the row names which cities open paused: "+text)
		check(text.contains("A new city starts paused"),"a founded city waits for the player: "+text)
		check(not text.contains("starts running"),"no clock starts by itself: "+text)
		check(text.contains("loaded or included city"),"saved and included cities wait too: "+text)
		var touch := String(entry[2]) == "touch"
		var shown := HelpWindow.fill_keys(text,bindings,touch,"iOS" if touch else "macOS",false)
		check(shown.contains("the speed readout in the footer"),"the footer control starts the clock: "+shown)
		if touch: check(HelpWindow.fill_keys(text,bindings,true,"iOS",true).contains("Tap the pause button in the footer"),"a phone names its pause button")
		else: check(shown.contains("P pauses and resumes"),"the pause key is named: "+shown)
	check_eq(rows,2,"one speed row for desktop and one for touch")


# Guards against: the first-city rows promising a running clock at founding,
# and the guide leaving out the rows players are sent to from elsewhere.
func test_first_city_rows_match_a_paused_start() -> void:
	var titles: Dictionary = {}
	var first := ""
	for entry: Array in HelpWindow.ROWS:
		if entry.size() < 2: continue
		check(not titles.has([entry[0],entry[2] if entry.size() > 2 else ""]),"no row is listed twice: "+String(entry[0]))
		titles[[entry[0],entry[2] if entry.size() > 2 else ""]] = true
		if String(entry[0]) == "Shape, then found": first = String(entry[1])
	check(first.contains("leaves the city paused") and not first.contains("starts the clock"),first)
	for title: String in ["Getting started","Power and water","Save and recover","Mission packs","Playing a mission","Big bets","Recall elections","Tables with a controller","Gamepad in Build","Gamepad in Explore","Gamepad and names"]:
		check(titles.has([title,""]),"the guide has a row for "+title)
	check(titles.has(["Open a city file","desktop"]) and titles.has(["Open a city file","ios"]),"opening a city file is explained per system")
	var bindings := ControlBindings.new()
	for entry: Array in HelpWindow.ROWS:
		if entry.size() < 2: continue
		for phone: bool in [false,true]:
			var text := HelpWindow.fill_keys(String(entry[1]),bindings,phone,"iOS" if phone else "macOS",phone)
			check(not text.contains("{") and not text.contains("}"),"no placeholder is left in "+String(entry[0]))
	var packs := ""
	var save := ""
	var pad := ""
	for entry: Array in HelpWindow.ROWS:
		if String(entry[0]) == "Mission packs": packs = String(entry[1])
		if String(entry[0]) == "Save and recover": save = String(entry[1])
		if String(entry[0]) == "Gamepad in Build": pad = String(entry[1])
	check(packs.contains("starts turned off") and packs.contains("Explore Mods") and packs.contains("Explore menu") and packs.contains("Settings → General"),"where packs are turned on: "+packs)
	check(save.contains("autosaves") and save.contains("Continue") and not save.contains("yearly automatic backups"),save)
	check(pad.contains("Start pauses the city"),pad)

# Guards against: a guide that never says how to fight a disaster, or that
# promises what the crews do not do.
func test_emergency_section_matches_the_simulation() -> void:
	var rows := {}
	var inside := false
	for entry: Array in HelpWindow.ROWS:
		if String(entry[0]).begins_with("#"): inside = String(entry[0]) == "#Emergencies"
		elif inside:
			check_eq(entry.size(),2,"the advice is for every player: "+String(entry[0]))
			rows[entry[0]] = String(entry[1])
	check_eq(rows.keys(),["Send crews","Fire crews","Police and military","How many crews"])
	check_eq([DisasterParams.CREW_RADIUS,DisasterParams.FIRE_CREW_REACH,DisasterParams.MAX_CREWS,DisasterParams.MILITARY_CREWS],[3,1,10,5],
		"the guide and the tooltips name these numbers")
	check(String(rows["Fire crews"]).contains("right beside a fire"),rows["Fire crews"])
	check(String(rows["Police and military"]).contains("within three tiles") and String(rows["Police and military"]).contains("move your crews after them"),rows["Police and military"])
	check(String(rows["How many crews"]).contains("up to ten of each") and String(rows["How many crews"]).contains("military base gives five"),rows["How many crews"])
	for tool: int in [Tools.Kind.DISPATCH_POLICE,Tools.Kind.DISPATCH_MILITARY]:
		var hint := Toolbar.tooltip_for(tool,"")
		check(hint.contains("within three tiles") and hint.contains("Crowds move"),hint)
		check(not Toolbar.tooltip_for(tool,Builder.REASON_NO_CREWS).contains("three tiles"),"a locked tool gives its reason instead")
	check(Toolbar.tooltip_for(Tools.Kind.DISPATCH_FIRE,"").contains("beside a fire"))

func test_touch_weapon_row_names_the_buttons_on_each_device() -> void:
	var touch := ExploreTouchControls.new()
	root.add_child(touch)
	for entry: Array in HelpWindow.ROWS:
		if entry[0] != "Slapstick weapons" or entry.size() < 3 or entry[2] != "touch": continue
		for phone: bool in [false,true]:
			touch.set_phone_layout(phone)
			for action: StringName in [&"attack",&"weapon"]:
				var caption := (touch._buttons[action] as Button).text
				check(String(entry[1]).contains(caption),"the guide names '%s'" % caption)
		check(String(entry[1]).contains("tap Weapons first"),"and says what opens them on a phone")
	touch.free()
