# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## HeadsetCamera: where it is offered, the one-at-a-time permission flow, the
## frame rate, picking the camera and frame size, the brightness images it
## hands on, and giving up when no camera appears. The platform (permissions,
## camera server, camera texture) is replaced by a stand-in; no real camera
## is opened on this machine.
extends "res://tests/test_case.gd"

const Codes := preload("res://tests/test_qr_code_reader.gd")


## A headset camera whose platform calls are scripted by the test.
class StandInCamera extends HeadsetCamera:
	var missing: Array[String] = []
	var asked: Array[String] = []
	## Permissions the system grants without asking (already allowed).
	var pre_granted: Array[String] = []
	var feeds: Array = []
	var frames_read := 0
	var next_image: Image

	func _is_supported() -> bool: return true

	func _missing_permissions() -> Array[String]:
		return missing.duplicate()

	func _ask_permission(permission: String) -> bool:
		asked.append(permission)
		if pre_granted.has(permission):
			missing.erase(permission)
			return true
		return false

	func _start_monitoring() -> void: pass

	func _available_feeds() -> Array: return feeds

	func _open_texture(_camera: CameraFeed) -> CameraTexture: return null

	func _read_frame() -> Image:
		frames_read += 1
		return next_image

	## The system's answer to the request on screen.
	func answer(permission: String, granted: bool) -> void:
		if granted: missing.erase(permission)
		_on_permission_answered(permission, granted)


var _results: Array = []
var _frames: Array = []
var _failures: Array = []


func before_each() -> void:
	HeadsetCamera.desktop_override = false
	_results.clear()
	_frames.clear()
	_failures.clear()


func after_all() -> void:
	HeadsetCamera.desktop_override = false


func _stand_in() -> StandInCamera:
	var camera := StandInCamera.new()
	camera.permission_result.connect(func(granted: bool) -> void: _results.append(granted))
	camera.frame.connect(func(image: Image) -> void: _frames.append(image))
	camera.failed.connect(func(reason: String) -> void: _failures.append(reason))
	camera.next_image = Image.create_empty(8, 6, false, Image.FORMAT_L8)
	return camera


func test_offered_only_on_quest_3_class_headsets() -> void:
	var none := PackedStringArray()
	check(HeadsetCamera.supported_on("Android", "Quest 3", true, none))
	check(HeadsetCamera.supported_on("Android", "Quest 3S", true, none))
	check(not HeadsetCamera.supported_on("Android", "Quest 2", true, none), "Quest 2 has no camera access")
	check(not HeadsetCamera.supported_on("Android", "Quest Pro", true, none), "Quest Pro has no camera access")
	check(not HeadsetCamera.supported_on("Android", "Quest 3", false, none), "the phone build never scans")
	check(not HeadsetCamera.supported_on("Android", "Pixel 9", false, none))
	check(not HeadsetCamera.supported_on("iOS", "iPhone", false, none))
	check(not HeadsetCamera.supported_on("macOS", "Mac", false, none), "desktops do not scan by default")
	check(not HeadsetCamera.supported_on("Windows", "PC", true, none), "PC VR has no camera access")
	check(HeadsetCamera.supported_on("macOS", "Mac", false, PackedStringArray([HeadsetCamera.USER_ARGUMENT])), "a webcam check can be asked for")
	HeadsetCamera.desktop_override = true
	check(HeadsetCamera.supported_on("Windows", "PC", false, none), "tests can stand a webcam in")
	check(not HeadsetCamera.supported_on("Android", "Quest 2", true, none), "the override never applies to headsets")
	HeadsetCamera.desktop_override = false
	check(not HeadsetCamera.supported(), "not supported on this test machine")


func test_start_does_nothing_where_unsupported() -> void:
	var camera := HeadsetCamera.new()
	var monitoring := CameraServer.is_monitoring_feeds()
	check(not camera.start(), "start refuses")
	check(not camera.active)
	check_eq(CameraServer.is_monitoring_feeds(), monitoring, "the camera server is not touched")
	camera.stop()
	camera.free()


func test_permissions_are_asked_one_at_a_time() -> void:
	var camera := _stand_in()
	camera.missing = HeadsetCamera.PERMISSIONS.duplicate()
	check(camera.start(), "start waits for the answer")
	check_eq(camera.asked, ["android.permission.CAMERA"], "only the first request is on screen")
	check(_results.is_empty())
	camera.answer("android.permission.CAMERA", true)
	check_eq(camera.asked, ["android.permission.CAMERA", "horizonos.permission.HEADSET_CAMERA"], "then the headset camera")
	check(_results.is_empty())
	camera.answer("horizonos.permission.HEADSET_CAMERA", true)
	check_eq(_results, [true], "both granted")
	check(camera.active)
	camera.stop()
	camera.free()


func test_denied_permission_stops_the_camera() -> void:
	var camera := _stand_in()
	camera.missing = HeadsetCamera.PERMISSIONS.duplicate()
	check(camera.start())
	camera.answer("android.permission.CAMERA", false)
	check_eq(_results, [false])
	check(not camera.active)
	check_eq(camera.asked.size(), 1, "the second permission is not asked for after a refusal")
	camera.answer("horizonos.permission.HEADSET_CAMERA", true)
	check_eq(_results, [false], "late answers are ignored")
	camera.free()


func test_permissions_already_given() -> void:
	var camera := _stand_in()
	check(camera.start())
	check_eq(_results, [true], "answered at once")
	check(camera.asked.is_empty())
	camera.stop()
	camera.free()
	_results.clear()
	# One permission still listed as missing but granted without a prompt.
	var second := _stand_in()
	second.missing = ["horizonos.permission.HEADSET_CAMERA"]
	second.pre_granted = ["horizonos.permission.HEADSET_CAMERA"]
	check(second.start())
	check_eq(_results, [true])
	second.stop()
	second.free()


func test_frames_arrive_about_five_times_a_second() -> void:
	var camera := _stand_in()
	var feed := CameraFeed.new()
	camera.feeds = [feed]
	check(camera.start())
	check(camera.feed == feed, "the offered camera is opened")
	for i: int in 120: camera._process(1.0 / 60.0)
	check_between(_frames.size(), 9, 11, "two seconds of frames")
	check(_frames[0] is Image)
	# Once the camera reports new frames, an unchanged frame is not resent.
	_frames.clear()
	camera._on_frame_changed()
	for i: int in 60: camera._process(1.0 / 60.0)
	check_eq(_frames.size(), 1, "one new frame, one frame sent")
	camera.stop()
	check(not camera.active)
	check(camera.feed == null, "stop closes the camera")
	check(not feed.feed_is_active)
	for i: int in 30: camera._process(1.0 / 60.0)
	check_eq(_frames.size(), 1, "nothing after stop")
	camera.free()


func test_gives_up_when_no_camera_appears() -> void:
	var camera := _stand_in()
	check(camera.start())
	check_eq(_results, [true])
	for i: int in int(HeadsetCamera.FEED_WAIT_SEC * 10) - 2: camera._process(0.1)
	check(_failures.is_empty(), "still waiting")
	# A camera that turns up in time is used.
	var late := _stand_in()
	late.start()
	late._process(1.0)
	var feed := CameraFeed.new()
	late.feeds = [feed]
	late._on_feed_added(feed.get_id())
	check(late.feed == feed, "a camera added later is opened")
	late.stop()
	late.free()
	for i: int in 5: camera._process(0.1)
	check_eq(_failures.size(), 1, "no camera after the wait")
	check(String(_failures[0]).contains("Build device"), "the reason points to the other way in")
	check(not camera.active)
	camera.free()


func test_chooses_the_world_facing_camera_and_frame_size() -> void:
	check(HeadsetCamera.choose_feed([]) == null)
	var front := CameraFeed.new()
	front.set_position(CameraFeed.FEED_FRONT)
	var back := CameraFeed.new()
	back.set_position(CameraFeed.FEED_BACK)
	var plain := CameraFeed.new()
	check(HeadsetCamera.choose_feed([front, back]) == back, "the world-facing camera")
	check(HeadsetCamera.choose_feed([plain, front]) == plain, "otherwise the first")
	check(HeadsetCamera.choose_feed(["not a feed", front]) == front)
	var formats := [
		{"width": 320, "height": 240}, {"width": 1280, "height": 960}, {"width": 640, "height": 480}, {"width": 1920, "height": 1440}]
	check_eq(HeadsetCamera.best_format(formats), 1, "the preferred size")
	check_eq(HeadsetCamera.best_format([{"width": 640, "height": 480}, {"width": 1920, "height": 1080}]), 1, "larger beats smaller")
	check_eq(HeadsetCamera.best_format([{"width": 800, "height": 600}]), 0)
	check_eq(HeadsetCamera.best_format([]), -1)
	check_eq(HeadsetCamera.best_format(["x", {"width": 0}, {}]), -1, "unusable entries are skipped")


func test_frames_are_brightness_images() -> void:
	var y := Image.create_from_data(2, 1, false, Image.FORMAT_R8, PackedByteArray([10, 240]))
	var from_y := HeadsetCamera.luma_image(y, CameraFeed.FEED_YCBCR_SEP)
	check_eq(from_y.get_format(), Image.FORMAT_L8)
	check_eq(from_y.get_data(), PackedByteArray([10, 240]), "the Y plane is kept as it is")
	var packed := Image.create_from_data(2, 1, false, Image.FORMAT_RG8, PackedByteArray([30, 128, 200, 128]))
	check_eq(HeadsetCamera.luma_image(packed, CameraFeed.FEED_YCBCR).get_data(), PackedByteArray([30, 200]), "Y from packed YCbCr")
	var rgb := Image.create_empty(2, 1, false, Image.FORMAT_RGBA8)
	rgb.set_pixel(0, 0, Color.BLACK)
	rgb.set_pixel(1, 0, Color.WHITE)
	var from_rgb := HeadsetCamera.luma_image(rgb, CameraFeed.FEED_RGB)
	check_eq(from_rgb.get_format(), Image.FORMAT_L8)
	check_eq(from_rgb.get_data(), PackedByteArray([0, 255]))
	var mipmapped := Image.create_empty(4, 4, true, Image.FORMAT_L8)
	check(not HeadsetCamera.luma_image(mipmapped, CameraFeed.FEED_RGB).has_mipmaps())
	check(HeadsetCamera.luma_image(null, CameraFeed.FEED_RGB) == null)
	check(HeadsetCamera.luma_image(Image.new(), CameraFeed.FEED_RGB) == null)


func test_a_camera_y_plane_frame_reads_as_a_join_code() -> void:
	# A Y plane as a YCbCr camera delivers it: R8, one byte a pixel.
	var image := Image.create_empty(160, 160, false, Image.FORMAT_R8)
	image.fill(Color(0.85, 0, 0))
	var side := Codes.JOIN.size()
	for row: int in side:
		var line: String = Codes.JOIN[row]
		for column: int in side:
			if line[column] == "#": image.fill_rect(Rect2i(8 + column * 4, 8 + row * 4, 4, 4), Color(0.1, 0, 0))
	var luma := HeadsetCamera.luma_image(image, CameraFeed.FEED_YCBCR_SEP)
	check_eq(QrCodeReader.decode(luma), PackedStringArray([Codes.JOIN_TEXT]))


func test_an_unticked_headset_cameras_box_is_named() -> void:
	var reason := HeadsetCamera.denial_reason_for(PackedStringArray([HeadsetCamera.PERMISSIONS[0]]))
	check(reason.contains("Headset cameras") and reason.contains("settings"), "allowing without the box says which box to tick")
	var refused := HeadsetCamera.denial_reason_for(PackedStringArray())
	check(refused.contains("not allowed") and not refused.contains("Headset cameras"), "a plain refusal stays plain")
