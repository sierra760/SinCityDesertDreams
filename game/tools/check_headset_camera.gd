# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Checks QR scanning on a device: whether HeadsetCamera is offered, the
## permission answers, the camera feeds the engine lists (names, positions,
## data types, offered sizes), the frames that arrive (size, format, rate),
## how long QrCodeReader takes on each and on a fixed 1280x960 frame, and any
## code it reads. Results go to the log (adb logcat -s godot), one line each,
## starting with "camera-check".
##
## Desktop (a webcam stands in; run in a window, never headless):
##   godot --path game -s res://tools/check_headset_camera.gd -- --headset-camera-desktop
## Headset: this file is not exported, and the official export templates
## ignore -s. A check build (made from a scratch export copy) adds this file to
## the Quest preset's include filter, removes tools/* from its exclude filter,
## gives this script a class_name, sets application/run/main_loop_type to that
## name and clears the main scene. Launch it from the app library or with
##   adb shell am start -n org.sincitydesertdreams.vr/com.godot.game.GodotAppLauncher
## Hold the Build device's QR code (or any QR code) in front of the headset.
extends SceneTree

const RUN_SECONDS := 40.0

var _camera: HeadsetCamera
var _started_msec := 0
var _frames := 0
var _first_frame_msec := -1
var _decode_usec: Array[int] = []
var _listed := false


func _initialize() -> void:
	_log("model=%s os=%s vr=%s supported=%s reader=%s" % [OS.get_model_name(), OS.get_name(), OS.has_feature("vr"),
		HeadsetCamera.supported(), QrCodeReader.available()])
	_log("granted=%s" % str(OS.get_granted_permissions()))
	_time_fixed_frame()
	_camera = HeadsetCamera.new()
	root.add_child(_camera)
	_camera.permission_result.connect(func(granted: bool) -> void:
		_log("permission granted=%s now=%s" % [granted, str(OS.get_granted_permissions())]))
	_camera.failed.connect(func(reason: String) -> void: _log("failed: " + reason))
	_camera.frame.connect(_on_frame)
	# Started once the camera node is inside the tree: it listens for the
	# permission answers through the tree.
	_begin.call_deferred()
	_started_msec = Time.get_ticks_msec()


func _begin() -> void:
	_log("start=%s" % _camera.start())
	_started_msec = Time.get_ticks_msec()


func _process(_delta: float) -> bool:
	if not _listed and CameraServer.is_monitoring_feeds() and Time.get_ticks_msec() - _started_msec > 1500:
		_listed = true
		_list_feeds()
	if Time.get_ticks_msec() - _started_msec < RUN_SECONDS * 1000.0: return false
	_decode_usec.sort()
	var median := _decode_usec[_decode_usec.size() / 2] / 1000.0 if not _decode_usec.is_empty() else -1.0
	var seconds := (Time.get_ticks_msec() - _first_frame_msec) / 1000.0 if _first_frame_msec >= 0 else 0.0
	_log("done frames=%d rate=%.1f/s decode median=%.1fms" % [_frames, _frames / seconds if seconds > 0.0 else 0.0, median])
	_camera.stop()
	_camera.queue_free()
	return true


func _list_feeds() -> void:
	var feeds := CameraServer.feeds()
	_log("feeds=%d" % feeds.size())
	for feed: CameraFeed in feeds:
		_log("feed id=%d name=%s position=%d datatype=%d active=%s formats=%s" % [feed.get_id(), feed.get_name(),
			feed.get_position(), feed.get_datatype(), feed.feed_is_active, str(feed.get_formats())])
	if _camera.feed != null: _log("chosen feed id=%d datatype now=%d" % [_camera.feed.get_id(), _camera.feed.get_datatype()])


func _on_frame(image: Image) -> void:
	_frames += 1
	if _first_frame_msec < 0: _first_frame_msec = Time.get_ticks_msec()
	var started := Time.get_ticks_usec()
	var found := QrCodeReader.decode(image)
	var spent := Time.get_ticks_usec() - started
	_decode_usec.append(spent)
	if _frames <= 3 or not found.is_empty() or _frames % 25 == 0:
		_log("frame %d %dx%d format=%d decode=%.1fms found=%s" % [_frames, image.get_width(), image.get_height(),
			image.get_format(), spent / 1000.0, str(found)])


## Decode time for a 1280x960 frame: busy clutter alone (read twice, the worst
## case), and with a code from the game's own encoder when it is present.
func _time_fixed_frame() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 960
	var frame := Image.create_empty(1280, 960, false, Image.FORMAT_L8)
	frame.fill(Color(0.45, 0.45, 0.45))
	for i: int in 400:
		var size := Vector2i(rng.randi_range(4, 90), rng.randi_range(4, 90))
		frame.fill_rect(Rect2i(Vector2i(rng.randi_range(0, 1279), rng.randi_range(0, 959)), size), Color.from_hsv(0.0, 0.0, rng.randf()))
	_log("fixed 1280x960 without a code: %.1fms" % (_median_decode_usec(frame) / 1000.0))
	var encoder: Script = null
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if String(entry.get("class", "")) == "QrCodeEncoder": encoder = load(String(entry.get("path", "")))
	if encoder == null: return
	var modules: Array = encoder.call("encode", "scdd-vr://join?a=192.168.4.48&p=47240&c=377003&v=0.7&n=Studio%20Mac")
	if modules.is_empty(): return
	var code: Image = encoder.call("to_image", modules, 6)
	code.convert(Image.FORMAT_L8)
	frame.blit_rect(code, Rect2i(Vector2i.ZERO, code.get_size()), Vector2i(300, 200))
	_log("fixed 1280x960 with a code: %.1fms found=%s" % [_median_decode_usec(frame) / 1000.0, str(QrCodeReader.decode(frame))])


func _median_decode_usec(frame: Image) -> int:
	var times: Array[int] = []
	for i: int in 5:
		var started := Time.get_ticks_usec()
		QrCodeReader.decode(frame)
		times.append(Time.get_ticks_usec() - started)
	times.sort()
	return times[2]


func _log(text: String) -> void:
	print("camera-check " + text)
