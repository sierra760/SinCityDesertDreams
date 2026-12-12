# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Wrapped credits need a real width before title sizing on a fresh phone.
extends "res://tests/exploration/async_test_case.gd"
func test_fresh_phone_title_keeps_credits_and_new_city_inside_safe_bounds() -> void:
	for bounds: Rect2 in [Rect2(0,20,320,548),Rect2(0,47,390,763),Rect2(0,0,667,375),Rect2(12,12,616,220)]:
		root.size=Vector2i(bounds.end)
		var title := TitleScreen.new()
		root.add_child(title)
		title.apply_layout(bounds)
		title.open()
		for frame in 8: await process_frame
		check(bounds.grow(.1).encloses(title._panel.get_global_rect()),"title fits from its first layout")
		check(bounds.grow(.1).encloses(title.new_button.get_global_rect()),"New City remains visible")
		check(bounds.grow(.1).encloses(title.license_button.get_global_rect()),"License remains reachable")
		check(bounds.grow(.1).encloses(title.privacy_button.get_global_rect()),"Privacy remains reachable")
		check(title.privacy_button.size.y >= 44,"Privacy preserves its touch target")
		check(title.developer_credit.get_line_count()<=4,"credit text wraps as words")
		title.free()


func test_short_landscape_keeps_primary_actions_in_scroll_view() -> void:
	for bounds: Rect2 in [Rect2(0,0,568,320), Rect2(32,0,603,354), Rect2(44,0,756,369)]:
		root.size = Vector2i(bounds.end)
		var title := TitleScreen.new()
		root.add_child(title)
		title.apply_layout(bounds)
		title.set_continue("Valle del Mar")
		title.open()
		for frame in 8: await process_frame
		var clip := title._actions_scroll.get_global_rect().grow(.5)
		for button in [title.continue_button, title.new_button, title.load_button]:
			check(clip.encloses(button.get_global_rect()), "%s in %s" % [button.text, bounds])
		title.free()
