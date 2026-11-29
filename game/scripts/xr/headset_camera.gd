# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Frames from the headset's forward cameras, a few times a second, for
## reading the QR code on the Build device. It uses the engine's CameraServer:
## on a Quest 3 or 3S (Horizon OS with headset camera access) the passthrough
## cameras appear as camera feeds once the player allows camera use.
##
## Elsewhere supported() is false and start() does nothing. For a manual check
## on a desktop, `--headset-camera-desktop` after `--` on the command line (or
## `desktop_override` in a test) lets a webcam stand in.
##
## Emitted images are FORMAT_L8 (the camera's brightness), ready for
## QrCodeReader.decode() and fine for a grey preview.
class_name HeadsetCamera
extends Node

## A camera frame, at most FRAMES_PER_SECOND times a second.
signal frame(image: Image)
## The player answered the camera permission request (or it was already given).
signal permission_result(granted: bool)
## The camera could not be opened although permission was given (for example
## a headset system that is too old to share its cameras). Player-facing text.
signal failed(reason: String)

const FRAMES_PER_SECOND := 5.0
const USER_ARGUMENT := "--headset-camera-desktop"
## Both are needed on Horizon OS: the Android camera permission and the
## headset's own camera permission.
const PERMISSIONS: Array[String] = ["android.permission.CAMERA", "horizonos.permission.HEADSET_CAMERA"]
## The frame size asked of the camera; the closest offered size is used.
const PREFERRED_SIZE := Vector2i(1280, 960)
## How long to wait for a camera to appear after monitoring starts.
const FEED_WAIT_SEC := 5.0

## Lets a desktop webcam stand in for the headset camera (tests, manual checks).
static var desktop_override := false

var active := false
var feed: CameraFeed
var _texture: CameraTexture
var _monitoring_started := false
var _awaiting_permission := ""
var _since_frame := 0.0
var _waiting_for_feed := -1.0
var _new_frame := false
var _frame_signal_seen := false


## True only where the headset camera can be used for scanning: a Quest 3 or
## 3S, or a desktop webcam when asked for explicitly.
static func supported() -> bool:
	return supported_on(OS.get_name(), OS.get_model_name(), OS.has_feature("vr"))


static func supported_on(os_name: String, model: String, vr_feature: bool, arguments: PackedStringArray = OS.get_cmdline_user_args()) -> bool:
	if os_name == "Android":
		# Quest 2 and Quest Pro have no camera access for apps.
		return vr_feature and model.to_lower().begins_with("quest 3")
	if os_name in ["macOS", "Windows", "Linux"]:
		return desktop_override or arguments.has(USER_ARGUMENT)
	return false


## Starts capturing, first asking for camera permission when needed. False
## when the camera cannot be used here; true when frames will follow (or a
## permission answer, then frames).
func start() -> bool:
	if active: return true
	if not _is_supported(): return false
	active = true
	_since_frame = 0.0
	var missing := _missing_permissions()
	if missing.is_empty():
		permission_result.emit(true)
		_begin_capture()
	else:
		_ask_next(missing)
	return active


func stop() -> void:
	active = false
	_awaiting_permission = ""
	_waiting_for_feed = -1.0
	_close_feed()
	_disconnect_server()
	if _monitoring_started:
		_monitoring_started = false
		CameraServer.monitoring_feeds = false


func _exit_tree() -> void:
	stop()


func _process(delta: float) -> void:
	if not active: return
	if feed == null:
		if _waiting_for_feed >= 0.0:
			_waiting_for_feed += delta
			if not _open_best_feed() and _waiting_for_feed >= FEED_WAIT_SEC:
				stop()
				failed.emit("This headset does not share its cameras with apps. Join by choosing your Build device instead.")
		return
	_since_frame += delta
	if _since_frame < 1.0 / FRAMES_PER_SECOND: return
	# Some camera backends do not report new frames; read them on the timer.
	if _frame_signal_seen and not _new_frame: return
	var image := _read_frame()
	if image == null: return
	_since_frame = 0.0
	_new_frame = false
	frame.emit(image)


## The camera's brightness as FORMAT_L8, from an image of the feed's data type
## (the Y plane for YCbCr feeds, a luminance conversion for RGB ones).
static func luma_image(image: Image, datatype: int) -> Image:
	if image == null or image.is_empty(): return null
	var format := image.get_format()
	if format == Image.FORMAT_L8 and not image.has_mipmaps(): return image
	var copy: Image = image.duplicate()
	if copy.has_mipmaps(): copy.clear_mipmaps()
	if datatype in [CameraFeed.FEED_YCBCR_SEP, CameraFeed.FEED_YCBCR] or format == Image.FORMAT_R8:
		# Y is the first channel: keep it as is. Image.convert() to L8 would
		# treat a single R channel as red and darken it.
		if format != Image.FORMAT_R8: copy.convert(Image.FORMAT_R8)
		return Image.create_from_data(copy.get_width(), copy.get_height(), false, Image.FORMAT_L8, copy.get_data())
	copy.convert(Image.FORMAT_L8)
	return copy


## The index of the offered format closest to PREFERRED_SIZE, or -1.
static func best_format(formats: Array) -> int:
	var best := -1
	var best_score := INF
	for index: int in formats.size():
		var entry: Variant = formats[index]
		if not entry is Dictionary: continue
		var offered: Dictionary = entry
		var size := Vector2i(int(offered.get("width", 0)), int(offered.get("height", 0)))
		if size.x <= 0 or size.y <= 0: continue
		# Smaller than wanted costs more than larger: small codes need pixels.
		var score := absf(size.x - PREFERRED_SIZE.x) + absf(size.y - PREFERRED_SIZE.y)
		if size.x < PREFERRED_SIZE.x: score *= 2.0
		if score < best_score:
			best_score = score
			best = index
	return best


## The feed to scan with: the first world-facing one, else the first.
static func choose_feed(feeds: Array) -> CameraFeed:
	var first: CameraFeed = null
	for candidate: Variant in feeds:
		if not candidate is CameraFeed: continue
		var camera: CameraFeed = candidate
		if first == null: first = camera
		if camera.get_position() == CameraFeed.FEED_BACK: return camera
	return first


# Seams below are replaced by tests; the real versions talk to the platform.

## What to tell the player when scanning was not allowed. On Horizon OS the
## one permission dialog has a "Headset cameras" box that starts unticked;
## allowing without it grants only the Android camera permission.
func denial_reason() -> String:
	return denial_reason_for(OS.get_granted_permissions())


static func denial_reason_for(granted: PackedStringArray) -> String:
	if granted.has(PERMISSIONS[0]) and not granted.has(PERMISSIONS[1]):
		return "Scanning needs \"Headset cameras\". Tick it when the headset asks, or turn it on in the headset's settings for this app. Or choose your Build device from the list."
	return "The camera was not allowed. Choose your Build device from the list, or enter its code."


func _is_supported() -> bool:
	return supported()


func _missing_permissions() -> Array[String]:
	var missing: Array[String] = []
	if OS.get_name() != "Android": return missing
	var granted := OS.get_granted_permissions()
	for permission: String in PERMISSIONS:
		if not granted.has(permission): missing.append(permission)
	return missing


## Asks for one permission; true when it was already granted.
func _ask_permission(permission: String) -> bool:
	var tree := get_tree()
	if tree != null and not tree.on_request_permissions_result.is_connected(_on_permission_answered):
		tree.on_request_permissions_result.connect(_on_permission_answered)
	return OS.request_permission(permission)


func _start_monitoring() -> void:
	if not CameraServer.is_monitoring_feeds():
		CameraServer.monitoring_feeds = true
		_monitoring_started = true
	if not CameraServer.camera_feed_added.is_connected(_on_feed_added):
		CameraServer.camera_feed_added.connect(_on_feed_added)


## A texture showing the feed's image (creating one also starts the camera
## server's monitoring).
func _open_texture(camera: CameraFeed) -> CameraTexture:
	var texture := CameraTexture.new()
	texture.camera_feed_id = camera.get_id()
	texture.which_feed = _which_image(camera.get_datatype())
	return texture


func _available_feeds() -> Array:
	return CameraServer.feeds() if CameraServer.is_monitoring_feeds() else []


func _read_frame() -> Image:
	if _texture == null or feed == null: return null
	return luma_image(_texture.get_image(), feed.get_datatype())


# Permission flow: ask one at a time (Android drops a second request made
# while one is showing), then capture once both are granted.

func _ask_next(missing: Array[String]) -> void:
	while not missing.is_empty():
		var permission: String = missing.pop_front()
		if _ask_permission(permission): continue
		_awaiting_permission = permission
		return
	_awaiting_permission = ""
	var granted := _missing_permissions().is_empty()
	permission_result.emit(granted)
	if granted:
		_begin_capture()
	else:
		active = false


func _on_permission_answered(permission: String, granted: bool) -> void:
	if not active or _awaiting_permission.is_empty(): return
	if permission != _awaiting_permission and not PERMISSIONS.has(permission): return
	_awaiting_permission = ""
	if not granted:
		active = false
		permission_result.emit(false)
		return
	_ask_next(_missing_permissions())


func _begin_capture() -> void:
	_start_monitoring()
	_waiting_for_feed = 0.0
	_open_best_feed()


func _on_feed_added(_id: int) -> void:
	if active and feed == null: _open_best_feed()


func _open_best_feed() -> bool:
	if feed != null: return true
	var chosen := choose_feed(_available_feeds())
	if chosen == null: return false
	feed = chosen
	var format := best_format(feed.get_formats())
	if format >= 0: feed.set_format(format, {})
	if not feed.frame_changed.is_connected(_on_frame_changed):
		feed.frame_changed.connect(_on_frame_changed, CONNECT_DEFERRED)
	feed.feed_is_active = true
	_texture = _open_texture(feed)
	_waiting_for_feed = -1.0
	return true


static func _which_image(datatype: int) -> CameraServer.FeedImage:
	match datatype:
		CameraFeed.FEED_YCBCR_SEP: return CameraServer.FEED_Y_IMAGE
		CameraFeed.FEED_YCBCR: return CameraServer.FEED_YCBCR_IMAGE
	return CameraServer.FEED_RGBA_IMAGE


func _on_frame_changed() -> void:
	_frame_signal_seen = true
	_new_frame = true
	# The data type can change once the first frame arrives.
	if _texture != null and feed != null:
		var which := _which_image(feed.get_datatype())
		if _texture.which_feed != which: _texture.which_feed = which


func _close_feed() -> void:
	if feed != null:
		if feed.frame_changed.is_connected(_on_frame_changed): feed.frame_changed.disconnect(_on_frame_changed)
		feed.feed_is_active = false
	feed = null
	_texture = null
	_new_frame = false
	_frame_signal_seen = false


func _disconnect_server() -> void:
	if CameraServer.camera_feed_added.is_connected(_on_feed_added):
		CameraServer.camera_feed_added.disconnect(_on_feed_added)
	var tree := get_tree() if is_inside_tree() else null
	if tree != null and tree.on_request_permissions_result.is_connected(_on_permission_answered):
		tree.on_request_permissions_result.disconnect(_on_permission_answered)
