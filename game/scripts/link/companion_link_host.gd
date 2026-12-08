# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The Build device's side of the VR headset link.
##
## While hosting, the device listens for one headset on the local network,
## announces itself with a UDP beacon where the platform allows it, and admits
## a headset only once it proves it knows the six-digit pairing code. The
## headset then receives the whole city and, after every simulated day and
## Build edit, the changes. The host stays the authority for the city and its
## money: casino stakes the headset plays are re-applied here through the
## same Simulation methods, and refused when the treasury refuses them.
class_name CompanionLinkHost
extends Node

signal headset_joined(info: Dictionary)
signal headset_left(reason: String)
## Where the headset explorer is, in map units (x, z on the ground), its
## heading in radians (facing -sin, -cos on the map) and its travel mode.
signal explorer_pose(position: Vector3, heading: float, mode: int)
## Hosting started or stopped, a headset arrived or left, or the code changed.
signal status_changed
## The headset reported that Explore started, or that it left Explore (with
## its reason, empty when the player chose to leave).
signal explore_entered
signal explore_left(message: String)
## A headset without the code asks to join: {name, address, id}. Answer with
## answer_join_request; join_request_ended follows either way (answered,
## timed out, or the headset gave up).
signal join_requested(info: Dictionary)
signal join_request_ended

const HOLD := &"vr_explore"
## A headset that gets the code wrong this many times changes the code.
const MAX_FAILED_PROOFS := 5
## After that, joining waits this long.
const LOCKOUT_MSEC := 10000
const BEACON_INTERVAL_MSEC := 1000
## Changes nothing announces (a renamed street, a new sign) are found by
## comparing at this interval.
const CHECK_INTERVAL_MSEC := 1000
## Changes announced by the city go out at most this often, so a fast clock
## sends one change set for several days.
const SEND_INTERVAL_MSEC := 100
## Largest message accepted from a headset once unpacked.
const MAX_INCOMING_BYTES := 1024 * 1024
## Variant tags, string alignment and collection headers take more space than
## compact JSON. Allow eight wire bytes per quota byte, plus the message header.
const MAX_PROGRESS_BYTES := 8 * ExploreModProgress.MAX_TOTAL_BYTES + 256
const STOP_TIMEOUT_MSEC := 3000
const MAX_PENDING := 4
## A join request nobody answers is turned down after this long.
const APPROVAL_TIMEOUT_MSEC := 60000
## The export feature that puts Explore in VR in a build. The store presets
## leave it out, so their builds never offer hosting or touch the local network.
const HOST_FEATURE := "vr_host"

## Platform readings for `supported()`: "web", "editor" and "vr_host". Tests
## supply a store build's.
static var environment: Dictionary = {}

var pairing_code := ""
var port := CompanionLinkCodec.PORT
## False keeps the city's clock held while the headset explores.
var live_clock := false:
	set(value):
		live_clock = value
		_sync_hold()
		status_changed.emit()
## Where the headset starts when it joins: the Mayor's House, or the Build view.
var start_at_house := false
## Whether a headset may ask the Build player to let it in without a code.
var accept_approval_requests := true:
	set(value):
		accept_approval_requests = value
		if not value and _pending != null:
			_end_request("The Build device stopped accepting requests.")
## How long a join request may wait; tests shorten it.
var approval_timeout_msec := APPROVAL_TIMEOUT_MSEC
## What this device calls itself in the headset's list and the QR code.
var device_name := device_label()
## Bind address; tests use 127.0.0.1.
var bind_address := "*"
var beacon_enabled := not OS.has_feature("ios")
var beacon_address := "255.255.255.255"
var beacon_port := CompanionLinkCodec.BEACON_PORT
## () -> bool: whether the Build view shows the city at night.
var night_mode_source: Callable
## () -> Vector3: the Build camera's focus, the "Current View" start.
var view_center_source: Callable
## Mission progress the headset sends; saved with the city by the game.
var _headset_progress: Dictionary = {}
var mod_progress: ExploreModProgress
var sim: Simulation

var _game: Object
var _conn: ENetConnection
var _beacon: PacketPeerUDP
var _peers: Dictionary = {}          ## ENetPacketPeer -> {stage, nonce, name}
var _joined: ENetPacketPeer
var _joined_info: Dictionary = {}
var _joined_city: City
var _exploring := false
var _held := false
var _sent_paused := -1
var _failures := 0
var _locked_until := 0
var _last_beacon := 0
var _stop_deadline := 0
var _last_check := 0
var _last_send := 0
var _dirty := false
var _seq := 0
var _mirror_layers: Dictionary = {}
var _mirror_fields: Dictionary = {}
var _field_cache: Dictionary = {}
var _sent_night := false
var _in_flight: Dictionary = {}      ## "resort|game" -> stake accepted and not yet settled
var _visiting := false
var _last_pose: Dictionary = {}
var _pending: ENetPacketPeer
var _pending_since := 0
var _pending_id := 0


## Whether this build offers Explore in VR. A browser cannot accept the
## headset's connection. Elsewhere the game offers it when run from the editor
## or exported with the "vr_host" feature.
static func supported() -> bool:
	if bool(environment.get("web", OS.has_feature("web"))): return false
	return bool(environment.get("editor", OS.has_feature("editor"))) \
		or bool(environment.get(HOST_FEATURE, OS.has_feature(HOST_FEATURE)))


func is_hosting() -> bool:
	return _conn != null


func has_headset() -> bool:
	return _joined != null


## True while the headset is in Explore (from the start it was sent until it
## reports leaving).
func is_exploring() -> bool:
	return _joined != null and _exploring


func headset_info() -> Dictionary:
	return _joined_info.duplicate()


## Number of the last change set sent to the headset.
func delta_seq() -> int:
	return _seq


func last_pose() -> Dictionary:
	return _last_pose.duplicate()


## The request waiting for the Build player's answer, {name, address, id}, or {}.
func pending_request() -> Dictionary:
	if _pending == null or not _peers.has(_pending):
		return {}
	var state: Dictionary = _peers[_pending]
	return {"name": state.get("name", ""), "address": _pending.get_remote_address(), "id": _pending_id}


## Let the asking headset in, or turn it away.
func answer_join_request(allow: bool) -> void:
	if _pending == null or not _peers.has(_pending):
		return
	var peer := _pending
	_pending = null
	if not allow:
		_refuse(peer, "denied", "The Build player did not allow this headset.")
	elif _joined != null:
		_refuse(peer, "busy", "Another headset is already exploring this city.")
	else:
		_admit(peer, _peers[peer], {"approved": true})
	join_request_ended.emit()
	status_changed.emit()


## The address a QR code on this device carries: every local address, the
## port, the code, the game version and this device's name.
func join_uri(addresses_shown: PackedStringArray = addresses()) -> String:
	return CompanionLinkCodec.join_uri(addresses_shown, port, pairing_code, CompanionLinkCodec.game_version(), device_name)


## A plain name for this kind of device.
static func device_label() -> String:
	match OS.get_name():
		"macOS": return "Mac"
		"Windows": return "Windows PC"
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD": return "Linux PC"
		"iOS": return "iPad" if OS.get_model_name().begins_with("iPad") else "iPhone"
		"Android": return "Android device"
	return OS.get_name()


## Start hosting the game's city. Holds use the game's simulation holds.
func start(host: GameHost) -> Error:
	var view: CityView3D = host.city_view_3d
	if not night_mode_source.is_valid() and view != null:
		night_mode_source = view.is_night_mode
	if not view_center_source.is_valid() and view != null:
		view_center_source = func() -> Vector3: return view.center
	return start_for(host.sim, host, host.mod_progress)


## Start hosting `simulation`. `game` supplies acquire_sim_process_hold and
## release_sim_process_hold (GameHost does); without it the simulation's own
## processing is switched off while held.
func start_for(simulation: Simulation, game: Object = null, progress: ExploreModProgress = null) -> Error:
	if not supported():
		return ERR_UNAVAILABLE
	if is_hosting():
		return ERR_ALREADY_IN_USE
	if simulation == null:
		return ERR_INVALID_PARAMETER
	var conn := ENetConnection.new()
	var made := conn.create_host_bound(bind_address, port, MAX_PENDING, CompanionLinkCodec.CHANNELS)
	if made != OK:
		return made
	_conn = conn
	sim = simulation
	_game = game
	mod_progress = progress if progress != null else ExploreModProgress.new()
	pairing_code = CompanionLinkCodec.new_code()
	_failures = 0
	_locked_until = 0
	if beacon_enabled:
		_beacon = PacketPeerUDP.new()
		_beacon.set_broadcast_enabled(true)
		_beacon.set_dest_address(beacon_address, beacon_port)
	_connect_simulation(true)
	set_process(true)
	status_changed.emit()
	return OK


## Stop hosting. A headset still connected is told and returns to its lobby.
func stop() -> void:
	if not is_hosting() or _stop_deadline != 0: return
	if _joined != null:
		# The same city remains open. Let the headset stop its missions and
		# return their final writes on its ordered channel before closing.
		_stop_deadline = Time.get_ticks_msec() + STOP_TIMEOUT_MSEC
		_send(_joined, CompanionLinkCodec.Kind.BYE, {"reason": "The Build device stopped hosting.", "finish_progress": true})
		_conn.flush()
		return
	_finish_stop()


func _finish_stop() -> void:
	if _conn == null: return
	_stop_deadline = 0
	_drop_headset("The Build device stopped hosting.", true)
	if _pending != null:
		_end_request("The Build device stopped hosting.")
	for peer: ENetPacketPeer in _peers.keys():
		peer.peer_disconnect_now()
	_peers.clear()
	_conn.flush()
	_conn.destroy()
	_conn = null
	if _beacon != null:
		_beacon.close()
		_beacon = null
	_connect_simulation(false)
	sim = null
	_game = null
	pairing_code = ""
	set_process(false)
	status_changed.emit()


## Send the headset into Explore again (after it went back to its lobby).
func request_start(at_house: bool) -> void:
	if _joined == null or _stop_deadline != 0:
		return
	_send(_joined, CompanionLinkCodec.Kind.START, {"at_house": at_house, "view_center": _view_center()})
	_exploring = true
	_sync_hold()
	status_changed.emit()


## The game is closing or replacing its city: refund stakes in play, release
## the clock and send the headset back to its lobby. Hosting stays on.
func city_closing(reason: String = "The Build player closed the city.") -> void:
	if _joined != null:
		_drop_headset(reason, true)


## This device's local network addresses, for typing into the headset.
func addresses() -> PackedStringArray:
	var ranked: Array[Array] = []
	for entry: Dictionary in IP.get_local_interfaces():
		var rank := interface_rank(String(entry.get("name", "")), String(entry.get("friendly", "")))
		for address: String in entry.get("addresses", []):
			if address.contains(":") or address.begins_with("127.") or address.begins_with("169.254."):
				continue
			ranked.append([rank, address])
	# A headset tries the addresses in order, so the real network comes first.
	ranked.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] if a[0] != b[0] else String(a[1]) < String(b[1]))
	var out := PackedStringArray()
	for pair: Array in ranked:
		if not out.has(pair[1]): out.append(pair[1])
	return out


## 0 for Wi-Fi and Ethernet, 2 for virtual machine bridges, VPN tunnels and
## container networks a headset cannot reach, 1 for anything else.
static func interface_rank(name: String, friendly: String) -> int:
	var lower_name := name.to_lower()
	var lower_friendly := friendly.to_lower()
	for prefix: String in ["bridge", "vmnet", "vnic", "vboxnet", "docker", "utun", "tun", "tap", "veth", "zt", "tailscale", "wg"]:
		if lower_name.begins_with(prefix): return 2
	for word: String in ["vethernet", "virtualbox", "vmware", "hyper-v", "docker", "tailscale", "zerotier", "wireguard"]:
		if lower_friendly.contains(word): return 2
	for prefix: String in ["en", "eth", "wlan", "wl", "wi-fi", "wifi", "ethernet"]:
		if lower_name.begins_with(prefix) or lower_friendly.begins_with(prefix): return 0
	return 1


func _exit_tree() -> void:
	_finish_stop()


func _process(_delta: float) -> void:
	poll()


## Service the network once: handshakes, messages, the beacon and changes.
func poll() -> void:
	if _conn == null:
		return
	while _conn != null:
		var event: Array = _conn.service(0)
		var kind := int(event[0])
		if kind == ENetConnection.EVENT_NONE or kind == ENetConnection.EVENT_ERROR:
			break
		var peer: ENetPacketPeer = event[1]
		match kind:
			ENetConnection.EVENT_CONNECT:
				_on_connect(peer)
			ENetConnection.EVENT_DISCONNECT:
				_on_disconnect(peer)
			ENetConnection.EVENT_RECEIVE:
				var packet := peer.get_packet()
				if _peers.has(peer):
					_on_packet(peer, packet, int(event[3]))
	if _conn == null:
		return
	var now := Time.get_ticks_msec()
	if _stop_deadline != 0:
		if _joined == null or sim.city != _joined_city or now >= _stop_deadline: _finish_stop()
		return
	if _pending != null and now - _pending_since >= approval_timeout_msec:
		_end_request("Nobody answered on the Build device. Ask again when someone is there.", "timeout")
	if _beacon != null and now - _last_beacon >= BEACON_INTERVAL_MSEC:
		_last_beacon = now
		_send_beacon()
	if _joined != null:
		if _joined_city != null and sim.city != _joined_city:
			# Replaced without the game telling us first: nothing to refund in.
			_in_flight.clear()
			_visiting = false
			_drop_headset("The Build player opened another city.", true)
		elif (_dirty and now - _last_send >= SEND_INTERVAL_MSEC) or now - _last_check >= CHECK_INTERVAL_MSEC:
			_last_check = now
			_last_send = now
			flush_delta()
		_sync_clock_message()


## Send what changed since the last send. True when something was sent.
func flush_delta() -> bool:
	_dirty = false
	if _joined == null or sim == null or sim.city == null or sim.city != _joined_city:
		return false
	var layers := CompanionCityDelta.layers_of(sim.city)
	var fields := CompanionCityDelta.fields_of(sim.city, _field_cache)
	var layer_changes := CompanionCityDelta.diff_layers(_mirror_layers, layers)
	var field_changes := CompanionCityDelta.diff_fields(_mirror_fields, fields)
	var night := _night()
	if layer_changes.is_empty() and field_changes.is_empty() and night == _sent_night:
		return false
	_seq += 1
	var payload := {"seq": _seq, "layers": layer_changes, "fields": field_changes}
	if night != _sent_night:
		payload["night"] = night
	_sent_night = night
	_mirror_layers = layers
	_mirror_fields = fields
	_send(_joined, CompanionLinkCodec.Kind.DELTA, payload)
	return true


# ── Connections ──────────────────────────────────────────────────────────

func _on_connect(peer: ENetPacketPeer) -> void:
	peer.set_timeout(32, CompanionLinkCodec.PEER_TIMEOUT_MIN_MS, CompanionLinkCodec.PEER_TIMEOUT_MAX_MS)
	_peers[peer] = {"stage": &"hello"}


func _on_disconnect(peer: ENetPacketPeer) -> void:
	_peers.erase(peer)
	if peer == _pending:
		_pending = null
		join_request_ended.emit()
		status_changed.emit()
	if peer == _joined:
		_drop_headset("The headset disconnected.", false)


func _on_packet(peer: ENetPacketPeer, packet: PackedByteArray, channel: int) -> void:
	if _stop_deadline != 0 and (peer != _joined or sim.city != _joined_city): return
	var mission_limit := MAX_PROGRESS_BYTES if peer == _joined and channel == CompanionLinkCodec.CHANNEL_STATE else 0
	var message := CompanionLinkCodec.decode(packet, MAX_INCOMING_BYTES, mission_limit)
	if message.is_empty():
		return
	var kind: int = message.kind
	var payload: Dictionary = message.payload
	var state: Dictionary = _peers[peer]
	if channel == CompanionLinkCodec.CHANNEL_POSE:
		if peer == _joined and kind == CompanionLinkCodec.Kind.POSE:
			_on_pose(payload)
		return
	match kind:
		CompanionLinkCodec.Kind.HELLO:
			if state.stage == &"hello": _on_hello(peer, state, payload)
		CompanionLinkCodec.Kind.PROOF:
			if state.stage == &"challenged": _on_proof(peer, state, payload)
		CompanionLinkCodec.Kind.BYE:
			var stopping := _stop_deadline != 0
			if peer == _joined: _drop_headset("The headset left.", false)
			if stopping: peer.peer_disconnect_now()
			else: peer.peer_disconnect_later()
		_:
			if peer == _joined: _on_headset_message(kind, payload)


func _on_hello(peer: ENetPacketPeer, state: Dictionary, payload: Dictionary) -> void:
	var version := CompanionLinkCodec.text(payload, "version")
	if CompanionLinkCodec.whole(payload, "protocol", -1) != CompanionLinkCodec.PROTOCOL or version != CompanionLinkCodec.game_version():
		_refuse(peer, "version", "The headset has version %s of the game and this device has %s. Install the same version on both." % [version if version != "" else "another", CompanionLinkCodec.game_version()])
		return
	var approval := CompanionLinkCodec.flag(payload, "approval")
	if not approval and Time.get_ticks_msec() < _locked_until:
		_refuse(peer, "locked", "Too many wrong codes. Read the new code on the Build device and try again in a moment.")
		return
	if _joined != null:
		_refuse(peer, "busy", "Another headset is already exploring this city.")
		return
	if sim.city == null or (_game != null and _game.get("stage") != null and int(_game.get("stage")) != GameHost.Stage.PLAY):
		_refuse(peer, "no_city", "Found or open a city on the Build device first.")
		return
	state.name = CompanionLinkCodec.text(payload, "name", 64)
	if approval:
		_on_approval_request(peer, state)
		return
	state.stage = &"challenged"
	state.nonce = CompanionLinkCodec.nonce()
	_send(peer, CompanionLinkCodec.Kind.CHALLENGE, {"nonce": state.nonce, "city": sim.city.name})


## A headset without the code asks the Build player to let it in.
func _on_approval_request(peer: ENetPacketPeer, state: Dictionary) -> void:
	if not accept_approval_requests:
		_refuse(peer, "approval_off", "This Build device does not take requests. Scan its QR code or enter its code instead.")
		return
	if _pending != null and _peers.has(_pending):
		_refuse(peer, "busy", "Another headset is already asking to join. Try again in a moment.")
		return
	state.stage = &"waiting"
	_pending = peer
	_pending_since = Time.get_ticks_msec()
	_pending_id += 1
	_send(peer, CompanionLinkCodec.Kind.APPROVAL_PENDING, {"city": sim.city.name})
	join_requested.emit(pending_request())
	status_changed.emit()


## Turn the waiting request down with `reason`.
func _end_request(reason: String, why: String = "denied") -> void:
	var peer := _pending
	_pending = null
	if peer != null and _peers.has(peer):
		_refuse(peer, why, reason)
	join_request_ended.emit()
	status_changed.emit()


func _on_proof(peer: ENetPacketPeer, state: Dictionary, payload: Dictionary) -> void:
	var headset_nonce: Variant = payload.get("nonce", null)
	if typeof(headset_nonce) != TYPE_PACKED_BYTE_ARRAY or (headset_nonce as PackedByteArray).size() != CompanionLinkCodec.NONCE_BYTES:
		_refuse(peer, "code", "The pairing failed. Try again.")
		return
	var expected := CompanionLinkCodec.proof(pairing_code, state.nonce, headset_nonce, "headset")
	if not CompanionLinkCodec.proof_matches(expected, payload.get("proof", null)):
		_failures += 1
		if _failures >= MAX_FAILED_PROOFS:
			# Guessing gets a fresh code to guess against, after a pause.
			_failures = 0
			_locked_until = Time.get_ticks_msec() + LOCKOUT_MSEC
			pairing_code = CompanionLinkCodec.new_code()
			status_changed.emit()
		_refuse(peer, "code", "That pairing code is not right. Check the code shown on the Build device.")
		return
	if _joined != null:
		_refuse(peer, "busy", "Another headset is already exploring this city.")
		return
	if _admit(peer, state, {"proof": CompanionLinkCodec.proof(pairing_code, headset_nonce, state.nonce, "host")}):
		_failures = 0


## Let `peer` in: WELCOME (with `welcome` merged in), the city and START.
## False, with the headset turned away, when the city cannot be sent.
func _admit(peer: ENetPacketPeer, state: Dictionary, welcome: Dictionary) -> bool:
	var progress := mod_progress.snapshot()
	var document := SaveFormat.to_bytes(sim.city, sim.snapshot(), SaveFormat.STAGE_PLAY, {}, progress)
	if document.is_empty():
		_refuse(peer, "no_city", "This city could not be sent to the headset.")
		return false
	# A request still waiting cannot be let in once a headset is exploring.
	if _pending != null and _pending != peer:
		_end_request("Another headset is already exploring this city.", "busy")
	state.stage = &"joined"
	_joined = peer
	_headset_progress = progress
	_joined_city = sim.city
	_joined_info = {"name": state.name, "address": peer.get_remote_address(), "port": peer.get_remote_port()}
	_field_cache = {}
	_mirror_layers = CompanionCityDelta.layers_of(sim.city)
	_mirror_fields = CompanionCityDelta.fields_of(sim.city, _field_cache)
	_sent_night = _night()
	_seq = 0
	_in_flight.clear()
	_visiting = false
	_last_pose.clear()
	_sent_paused = -1
	var hello := {"city": sim.city.name, "live_clock": live_clock}
	hello.merge(welcome)
	_send(peer, CompanionLinkCodec.Kind.WELCOME, hello)
	_send(peer, CompanionLinkCodec.Kind.CITY, {"document": document, "view_center": _view_center(), "at_house": _start_at_house(), "night": _sent_night})
	_send(peer, CompanionLinkCodec.Kind.START, {"at_house": _start_at_house(), "view_center": _view_center()})
	_exploring = true
	_sync_hold()
	_sync_clock_message()
	headset_joined.emit(_joined_info.duplicate())
	status_changed.emit()
	return true


func _refuse(peer: ENetPacketPeer, why: String, reason: String) -> void:
	_send(peer, CompanionLinkCodec.Kind.REFUSED, {"why": why, "reason": reason})
	_peers.erase(peer)
	peer.peer_disconnect_later()


## Forget the joined headset: refund what it had at stake, end its casino
## visit and release the clock. `tell` sends the reason first.
func _drop_headset(reason: String, tell: bool) -> void:
	if _joined == null:
		return
	var peer := _joined
	_refund_in_flight()
	if _visiting and sim != null and sim.city == _joined_city:
		sim.casino_end_visit()
	_visiting = false
	_joined = null
	_headset_progress = {}
	_joined_city = null
	_exploring = false
	_last_pose.clear()
	_sync_hold()
	if tell and _peers.has(peer):
		_send(peer, CompanionLinkCodec.Kind.BYE, {"reason": reason})
		peer.peer_disconnect_later()
	_peers.erase(peer)
	headset_left.emit(reason)
	status_changed.emit()


# ── Headset messages ─────────────────────────────────────────────────────

func _on_headset_message(kind: int, payload: Dictionary) -> void:
	match kind:
		CompanionLinkCodec.Kind.CASINO_OP:
			_on_casino_op(payload)
		CompanionLinkCodec.Kind.MOD_PROGRESS:
			var snapshot: Variant = payload.get("snapshot")
			if snapshot is Dictionary and mod_progress.merge_peer_snapshot(_headset_progress, snapshot):
				_headset_progress = snapshot
		CompanionLinkCodec.Kind.EXPLORE_ENTERED:
			_exploring = true
			_sync_hold()
			explore_entered.emit()
			status_changed.emit()
		CompanionLinkCodec.Kind.EXPLORE_LEFT:
			# A table left open has nothing more to play.
			_refund_in_flight()
			if _visiting and sim.city == _joined_city: sim.casino_end_visit()
			_visiting = false
			_exploring = false
			_last_pose.clear()
			_sync_hold()
			explore_left.emit(CompanionLinkCodec.text(payload, "message", 512))
			status_changed.emit()


func _on_pose(payload: Dictionary) -> void:
	var position: Variant = payload.get("position", null)
	var heading: Variant = payload.get("heading", null)
	if typeof(position) != TYPE_VECTOR3 or typeof(heading) != TYPE_FLOAT:
		return
	var at: Vector3 = position
	if not at.is_finite() or not is_finite(heading):
		return
	var mode := CompanionLinkCodec.whole(payload, "mode")
	_last_pose = {"position": at, "heading": float(heading), "mode": mode}
	explorer_pose.emit(at, float(heading), mode)


## Re-apply a casino call the headset made, through the same Simulation
## methods the game uses. Stakes are tracked per table so a settlement or a
## refund never pays out more than the treasury actually took.
func _on_casino_op(payload: Dictionary) -> void:
	var seq := CompanionLinkCodec.whole(payload, "seq", -1)
	var op := StringName(CompanionLinkCodec.text(payload, "op", 32))
	var args: Variant = payload.get("args", [])
	if typeof(args) != TYPE_ARRAY or sim == null or sim.city != _joined_city:
		_reply_casino(seq, false, "The Build device could not apply that.")
		return
	var list: Array = args
	match op:
		&"begin_visit":
			if list.size() != 1 or not _is_name(list[0]): return
			sim.casino_begin_visit(StringName(String(list[0])))
			_visiting = true
		&"end_visit":
			if _visiting: sim.casino_end_visit()
			_visiting = false
		&"commit":
			if not _casino_args(list, 3):
				_reply_casino(seq, false, "The Build device could not apply that bet.")
				return
			var key := _table_key(list)
			var ok := sim.casino_commit(StringName(String(list[0])), StringName(String(list[1])), int(list[2]))
			if ok:
				_in_flight[key] = int(_in_flight.get(key, 0)) + int(list[2])
				_reply_casino(seq, true, "")
			else:
				print("VR link: the city refused a %d stake at %s." % [int(list[2]), key])
				_reply_casino(seq, false, "The city treasury on the Build device refused that bet.")
			_dirty = true
		&"refund":
			if not _casino_args(list, 3): return
			var key := _table_key(list)
			var amount := mini(int(list[2]), int(_in_flight.get(key, 0)))
			if amount > 0:
				sim.casino_refund(StringName(String(list[0])), StringName(String(list[1])), amount)
				_in_flight[key] = int(_in_flight[key]) - amount
			_dirty = true
		&"settle":
			if not _casino_args(list, 4): return
			var key := _table_key(list)
			var staked := int(list[2])
			if staked <= 0 or int(_in_flight.get(key, 0)) != staked:
				# The round's stake is not the one the treasury took: void it.
				print("VR link: refused to settle a %d stake at %s (the city holds %d)." % [staked, key, int(_in_flight.get(key, 0))])
				_refund_table(key)
				_reply_casino(seq, false, "The Build device could not settle that round; its stake was returned.")
			else:
				sim.casino_settle(StringName(String(list[0])), StringName(String(list[1])), staked, int(list[3]))
				_in_flight.erase(key)
			_dirty = true


func _reply_casino(seq: int, ok: bool, reason: String) -> void:
	if _joined != null:
		_send(_joined, CompanionLinkCodec.Kind.CASINO_REPLY, {"seq": seq, "ok": ok, "reason": reason})


func _refund_in_flight() -> void:
	for key: String in _in_flight.keys():
		_refund_table(key)
	_in_flight.clear()


func _refund_table(key: String) -> void:
	var amount := int(_in_flight.get(key, 0))
	_in_flight.erase(key)
	if amount <= 0 or sim == null or sim.city == null or sim.city != _joined_city:
		return
	var parts := key.split("|")
	sim.casino_refund(StringName(parts[0]), StringName(parts[1]), amount)


static func _is_name(value: Variant) -> bool:
	return (typeof(value) == TYPE_STRING or typeof(value) == TYPE_STRING_NAME) and not String(value).is_empty() \
		and String(value).length() <= 64 and not String(value).contains("|")


static func _casino_args(list: Array, count: int) -> bool:
	if list.size() != count or not _is_name(list[0]) or not _is_name(list[1]):
		return false
	for i in range(2, count):
		if typeof(list[i]) != TYPE_INT:
			return false
	return int(list[2]) > 0 or count == 4


static func _table_key(list: Array) -> String:
	return "%s|%s" % [String(list[0]), String(list[1])]


# ── Clock ────────────────────────────────────────────────────────────────

func _sync_hold() -> void:
	var want := _joined != null and _exploring and not live_clock and sim != null
	if want == _held:
		return
	_held = want
	if _game != null and _game.has_method("acquire_sim_process_hold"):
		if want: _game.call("acquire_sim_process_hold", HOLD)
		else: _game.call("release_sim_process_hold", HOLD)
		if _game.has_method("sync_status_speed"): _game.call("sync_status_speed")
	elif sim != null:
		sim.set_process(not want)
	_sync_clock_message()


## Whether the city's clock is stopped as the headset sees it.
func city_paused() -> bool:
	if sim == null:
		return true
	return _held or sim.speed == GameClock.Speed.PAUSED or not sim.is_processing()


func _sync_clock_message() -> void:
	if _joined == null:
		return
	var paused := 1 if city_paused() else 0
	if paused == _sent_paused:
		return
	_sent_paused = paused
	_send(_joined, CompanionLinkCodec.Kind.CLOCK, {"paused": paused == 1})


# ── Plumbing ─────────────────────────────────────────────────────────────

func _connect_simulation(on: bool) -> void:
	if sim == null:
		return
	var hooks := [[sim.day_advanced, _on_day], [sim.map_changed, _on_map_changed], [sim.funds_changed, _on_funds]]
	for hook: Array in hooks:
		var hook_signal: Signal = hook[0]
		if on and not hook_signal.is_connected(hook[1]): hook_signal.connect(hook[1])
		elif not on and hook_signal.is_connected(hook[1]): hook_signal.disconnect(hook[1])


func _on_day(_year: int, _month: int, _day: int) -> void:
	_dirty = true


func _on_map_changed(_rect: Rect2i) -> void:
	_dirty = true


func _on_funds(_funds: int) -> void:
	_dirty = true


func _send(peer: ENetPacketPeer, kind: int, payload: Dictionary) -> void:
	if peer == null or _conn == null:
		return
	peer.send(CompanionLinkCodec.CHANNEL_STATE, CompanionLinkCodec.encode(kind, payload), ENetPacketPeer.FLAG_RELIABLE)


func _send_beacon() -> void:
	var city_name := sim.city.name if sim != null and sim.city != null else ""
	var beacon := {"magic": CompanionLinkCodec.BEACON_MAGIC, "protocol": CompanionLinkCodec.PROTOCOL,
		"version": CompanionLinkCodec.game_version(), "name": device_name, "city": city_name,
		"port": port, "busy": _joined != null, "approval": accept_approval_requests}
	_beacon.put_packet(JSON.stringify(beacon).to_utf8_buffer())


func _night() -> bool:
	return bool(night_mode_source.call()) if night_mode_source.is_valid() else false


func _view_center() -> Vector3:
	if view_center_source.is_valid():
		var center: Variant = view_center_source.call()
		if typeof(center) == TYPE_VECTOR3: return center
	return Vector3(City.WIDTH * 0.5, 0.0, City.HEIGHT * 0.5)


func _start_at_house() -> bool:
	return start_at_house and sim != null and sim.city != null and not ExploreMayorsHouse.find(sim.city).is_empty()
