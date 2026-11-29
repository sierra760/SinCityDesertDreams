# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The headset session for the VR Explore companion. It uses the engine's
## built-in OpenXR interface when one is running, chooses which viewport the
## headset sees, keeps the display refresh rate and reports when the player
## can no longer see the game (the system menu, or the headset taken off).
##
## Without a headset (the `--vr-companion` desktop test mode) the same flow
## runs in an ordinary window: nothing is sent to an XR runtime, and the
## session counts as focused while the window is.
class_name XrSession
extends Node

## The player can (true) or cannot (false) see and use the game right now.
signal focus_changed(focused: bool)
## The runtime is ending the session; the companion should stop.
signal stopping

const USER_ARGUMENT := "--vr-companion"
const FEATURE := "vr"
const REFRESH_RATES: Array[float] = [72.0, 90.0]
const DEFAULT_REFRESH_RATE := 72.0

## Share of Explore's nearby crowds (detailed actors, transit riders and
## casino patrons) drawn while a headset renders: a quarter of the desktop
## budgets (detailed actors cost about 6 ms a frame on a Quest 3 at half).
## 1.0 everywhere else.
static var crowd_share := 1.0
const HEADSET_CROWD_SHARE := .25
## Frame synthesis (the OpenXR frame synthesis extension, the runtime's
## application SpaceWarp; enabled for the vr feature in project.godot) is the
## fallback when a city cannot hold the refresh rate: the game then renders
## every other frame with motion vectors and the runtime synthesizes the
## rest, a steady display instead of dropped frames. It starts off. While
## watched (in Explore) it comes on once the frame rate has stayed below
## this share of the refresh rate for FALLBACK_SECONDS, after a settling
## time, and goes off when the watch ends. A slow stretch passes (a busy
## street, a large city change), so every RETRY_SECONDS with synthesis on the
## game tries rendering every frame again; if the rate does not hold for the
## first RETRY_CHECK seconds (after RETRY_SETTLE), synthesis comes straight
## back.
const FALLBACK_SHARE := 0.93
const FALLBACK_SECONDS := 4.0
const FALLBACK_SETTLE := 6.0
const RETRY_SECONDS := 30.0
const RETRY_SETTLE := 2.0
const RETRY_CHECK := 3.0
const RETRY_FALLBACK_SECONDS := 1.0
const SYNTHESIS_SINGLETON := "OpenXRFrameSynthesisExtension"

var interface: XRInterface
## True when an OpenXR session drives a headset; false in desktop test mode.
var xr_active := false
var refresh_rate := DEFAULT_REFRESH_RATE
var _focused := true
var _viewport: Viewport
var _physics_ticks_before := 0
## The frame synthesis extension when the runtime offers it, else null.
var synthesis: Object
## Watch the frame rate and fall back to frame synthesis when it drops.
var frame_synthesis_watch := false:
	set(value):
		if value == frame_synthesis_watch: return
		frame_synthesis_watch = value
		_settle = FALLBACK_SETTLE
		_slow = 0.0
		_retry = 0.0
		_trial = 0.0
		if not value: set_frame_synthesis(false)
var _settle := 0.0
var _retry := 0.0
var _trial := 0.0
## True while the app's own window is not being drawn (see pauses_window()).
var window_paused := false
var _slow := 0.0


## Whether this run is the VR companion: OpenXR is running, the build carries
## the "vr" feature, or the desktop test mode was asked for on the command line.
static func is_companion() -> bool:
	if OS.get_cmdline_user_args().has(USER_ARGUMENT) or OS.has_feature(FEATURE): return true
	return openxr_running()


## The value of a `--name=value` user argument (after `--` on the command
## line), or `fallback` when it is absent.
static func user_arg(prefix: String, fallback: String = "", arguments: PackedStringArray = OS.get_cmdline_user_args()) -> String:
	for argument: String in arguments:
		if argument.begins_with(prefix): return argument.substr(prefix.length())
	return fallback


## The engine started OpenXR (for example with `--xr-mode on`).
static func openxr_running() -> bool:
	var found := XRServer.find_interface("OpenXR")
	return found != null and found.is_initialized()


## Find the running OpenXR interface. The interface is never initialized from
## here unless the project enables OpenXR, so a desktop without a runtime
## stays in the windowed test mode instead of logging start-up failures.
func start() -> bool:
	interface = XRServer.find_interface("OpenXR")
	if interface != null and not interface.is_initialized() and bool(ProjectSettings.get_setting("xr/openxr/enabled", false)):
		interface.initialize()
	xr_active = interface != null and interface.is_initialized()
	if not xr_active:
		interface = null
		return false
	for pair: Array in [["session_focussed", _on_focussed], ["session_visible", _on_visible],
			["session_stopping", _on_session_stopping], ["session_loss_pending", _on_stopping],
			["instance_exiting", _on_stopping], ["refresh_rate_changed", _on_refresh_rate_changed]]:
		var signal_name: String = pair[0]
		if interface.has_signal(signal_name) and not interface.is_connected(signal_name, pair[1]):
			interface.connect(signal_name, pair[1])
	_physics_ticks_before = Engine.physics_ticks_per_second
	set_refresh_rate(refresh_rate)
	if Engine.has_singleton(SYNTHESIS_SINGLETON):
		var found: Object = Engine.get_singleton(SYNTHESIS_SINGLETON)
		if bool(found.call("is_available")): synthesis = found
	# The extension turns itself on when the session starts; it is a fallback.
	set_frame_synthesis(false)
	_pause_window(pauses_window(OS.get_name(), xr_active))
	return true


## A standalone headset never shows the app's own window: the headset shows
## only the views sent to it. Godot still drew that window every frame, about
## a millisecond of GPU and CPU in a large city. A desktop keeps its window,
## which mirrors or hosts the game.
static func pauses_window(os_name: String, active: bool) -> bool:
	return active and os_name == "Android"


func _pause_window(on: bool) -> void:
	if on == window_paused: return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null: return
	RenderingServer.viewport_set_update_mode(tree.root.get_viewport_rid(),
		RenderingServer.VIEWPORT_UPDATE_DISABLED if on else RenderingServer.VIEWPORT_UPDATE_ALWAYS)
	window_paused = on


## True while the runtime synthesizes every other frame.
func frame_synthesis_active() -> bool:
	return synthesis != null and bool(synthesis.get("enabled"))


## Render every other frame and let the runtime synthesize the rest (true),
## or render every frame (false). Without the extension nothing changes.
func set_frame_synthesis(on: bool) -> void:
	if synthesis == null or frame_synthesis_active() == on: return
	# The relaxed interval asks for half the refresh rate, so frames arrive
	# steadily; without it a slow city alternates real and synthesized frames.
	synthesis.set("relax_frame_interval", on)
	synthesis.set("enabled", on)


## One frame of the fallback watch with the measured frame rate.
func watch_frame_rate(delta: float, fps: float) -> void:
	if not frame_synthesis_watch or synthesis == null: return
	if frame_synthesis_active():
		_retry += delta
		if _retry >= RETRY_SECONDS:
			set_frame_synthesis(false)
			_retry = 0.0
			_slow = 0.0
			_settle = RETRY_SETTLE
			_trial = RETRY_CHECK
		return
	if _settle > 0.0:
		_settle -= delta
		return
	_slow = _slow + delta if fps < refresh_rate * FALLBACK_SHARE else 0.0
	var limit := RETRY_FALLBACK_SECONDS if _trial > 0.0 else FALLBACK_SECONDS
	_trial = maxf(0.0, _trial - delta)
	if _slow >= limit:
		set_frame_synthesis(true)
		_slow = 0.0
		_retry = 0.0


func _process(delta: float) -> void:
	if frame_synthesis_watch: watch_frame_rate(delta, Engine.get_frames_per_second())


## Stop sending frames to the headset and put the physics rate back.
func stop() -> void:
	frame_synthesis_watch = false
	if is_instance_valid(_viewport):
		_viewport.use_xr = false
		_viewport.vrs_mode = Viewport.VRS_DISABLED
	_viewport = null
	_pause_window(false)
	if xr_active and _physics_ticks_before > 0: Engine.physics_ticks_per_second = _physics_ticks_before
	xr_active = false


## Show `viewport` in the headset (the lobby or the city). Only one viewport
## renders to the headset at a time. Desktop test mode changes nothing.
func attach(viewport: Viewport) -> void:
	if _viewport == viewport: return
	if is_instance_valid(_viewport) and xr_active:
		_viewport.use_xr = false
		_viewport.vrs_mode = Viewport.VRS_DISABLED
	_viewport = viewport
	# The XR shading-rate mode lets the runtime's fixed foveation take effect.
	if xr_active and is_instance_valid(viewport):
		viewport.use_xr = true
		viewport.vrs_mode = Viewport.VRS_XR


func attached_viewport() -> Viewport:
	return _viewport


## The headset refresh rate: 72 Hz by default, 90 Hz as an option. Physics
## steps at the same rate so the first-person view follows the walker
## without judder.
func set_refresh_rate(hz: float) -> void:
	refresh_rate = hz if hz in REFRESH_RATES else DEFAULT_REFRESH_RATE
	if not xr_active: return
	var available: Array = interface.call("get_available_display_refresh_rates") if interface.has_method("get_available_display_refresh_rates") else []
	if available.is_empty() or available.has(refresh_rate):
		if "display_refresh_rate" in interface: interface.set("display_refresh_rate", refresh_rate)
	Engine.physics_ticks_per_second = int(refresh_rate)


func has_focus() -> bool:
	return _focused


## Record a change of headset focus (also used by desktop test mode and tests).
func set_focus(focused: bool) -> void:
	if _focused == focused: return
	_focused = focused
	focus_changed.emit(focused)


func _on_focussed() -> void:
	set_focus(true)


## Visible but not focused: the system menu is over the game, or the
## headset is about to sleep after being taken off.
func _on_visible() -> void:
	set_focus(false)


## The session stops whenever a standalone headset is taken off or goes to
## sleep, and starts again when it is put back on: pause, never quit.
func _on_session_stopping() -> void:
	set_focus(false)


## The runtime is ending the session for good (it was lost, or the app is
## being closed from the headset): the companion quits.
func _on_stopping() -> void:
	set_focus(false)
	stopping.emit()


func _on_refresh_rate_changed(rate: float) -> void:
	if rate > 0.0: refresh_rate = rate


func _notification(what: int) -> void:
	# A headset taken off pauses the app on standalone devices.
	if what == NOTIFICATION_APPLICATION_PAUSED: set_focus(false)
	elif what == NOTIFICATION_APPLICATION_RESUMED and not xr_active: set_focus(true)


func _exit_tree() -> void:
	stop()
