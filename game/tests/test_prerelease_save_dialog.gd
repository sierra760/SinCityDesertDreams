# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/exploration/async_test_case.gd"

var dialog: SaveDialog

func before_each() -> void:
	dialog = SaveDialog.new()
	root.add_child(dialog)

func after_each() -> void:
	dialog.free()
	await process_frame

func test_pasted_save_extension_is_not_part_of_the_name() -> void:
	for entered in ["Desert Springs.sc2d", " Desert Springs.SC2D "]:
		dialog.open(entered)
		check_eq(dialog.filename_label.text, "File: Desert Springs.sc2d")
		var names: Array[String] = []
		var collect := func(value: String) -> void: names.append(value)
		dialog.save_requested.connect(collect)
		dialog.confirm()
		check_eq(names, ["Desert Springs"] as Array[String])
		dialog.save_requested.disconnect(collect)

func test_empty_extension_still_requires_a_name() -> void:
	dialog.open(".sc2d")
	dialog.confirm()
	check(dialog.is_open())
	check(dialog.hint_label.text.contains("Type a name"))

func test_save_location_is_a_real_folder_path() -> void:
	var folder := ProjectSettings.globalize_path(SaveFormat.default_dir())
	dialog.open("Town")
	check(dialog.hint_label.text.contains(SaveDialog.display_folder(folder)))
	check_eq(dialog.hint_label.tooltip_text, folder, "the full folder stays one hover away")
	check(not dialog.hint_label.text.contains("user://"))
	var home := OS.get_environment("HOME")
	if not home.is_empty() and folder.begins_with(home + "/"):
		check(not dialog.hint_label.text.contains(home), "the home folder is shortened to ~")
		check(dialog.hint_label.text.contains("~" + folder.substr(home.length())))
	dialog.close()
	dialog.open("Other Town")
	check(dialog.hint_label.text.contains(SaveDialog.display_folder(folder)))

func test_each_menu_choice_asks_the_system_picker_for_its_own_kind_of_file() -> void:
	var host: GameHost = load("res://scenes/main.tscn").instantiate()
	host.preferences_path = "user://prerelease-picker.cfg"
	root.add_child(host)
	for frame in 4: await process_frame
	var picker: RefCounted = preload("res://tests/helpers/fake_system_file_picker.gd").new()
	host.files.show_file_picker = picker.open
	for case: Array in [[host.files.open_import_dialog, SystemFilePicker.Kind.CLASSIC_CITY], [host.files.open_native_load_dialog, SystemFilePicker.Kind.SAVED_CITY]]:
		(case[0] as Callable).call()
		check_eq(picker.kind, case[1])
		check(host.files.picker_modal, "the picker owns input while it is open")
		picker.finish()
		check(not host.files.picker_modal and not host.notice_dialog.is_open(), "Cancel returns to the title without a message")
	host.free()
	await process_frame

func test_repeated_pasted_extensions_confirm_the_previewed_replacement() -> void:
	var host: GameHost = load("res://scenes/main.tscn").instantiate()
	host.preferences_path = "user://prerelease-save-name.cfg"
	root.add_child(host)
	host.begin_city(flat_city(12345), {}, 17, null)
	var path := host.files.save_city_as("Mesa")
	var original := FileAccess.get_sha256(path)
	host.begin_city(flat_city(54321), {}, 71, null)
	host.save_path = ""
	for choice: StringName in [&"cancel", &"replace"]:
		host.files.open_save_dialog()
		host.save_dialog.name_edit.text = "Mesa.sc2d.SC2D"
		host.save_dialog.name_edit.text_changed.emit(host.save_dialog.name_edit.text)
		check_eq(host.save_dialog.filename_label.text, "File: Mesa.sc2d")
		host.save_dialog.confirm()
		await process_frame
		check(host.notice_dialog.is_open())
		check(host.notice_dialog.body_label.text.contains("Mesa.sc2d already exists"))
		host.notice_dialog.dismiss(choice)
		while host.loading_screen.visible: await process_frame
		if choice == &"cancel":
			check_eq(FileAccess.get_sha256(path), original)
			check_eq(host.save_path, "")
		else:
			check_eq(host.save_path, path)
			check_eq(SaveFormat.load(path).city.funds, 54321)
	host.free()
	DirAccess.remove_absolute(path)
	await process_frame
