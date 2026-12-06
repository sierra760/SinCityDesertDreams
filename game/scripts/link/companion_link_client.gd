# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The VR headset's side of the link to a Build device.
##
## It lists Build devices that announce themselves on the local network, joins
## one with the six-digit pairing code, receives the city and keeps it up to
## date from the changes the host sends. The headset never runs the city's
## simulation: casino play is applied locally for an immediate answer and
## forwarded to the host, which has the final say.
class_name CompanionLinkClient
extends Node

## Build devices heard recently: [{name, city, address, port, version, busy,
## approval}]; `approval` is true when the device lets its player approve a
## headset without a code (request_approval).
signal hosts_changed(hosts: Array)
## The host accepted the pairing code.
signal joined
## The whole city, as SaveFormat.load returns it, plus "view_center" (the
## Build camera's focus) and "at_house" (the start the Build player picked).
signal city_received(document: Dictionary)
## Changes were applied to the bound Simulation's city. Summary: {layers,
## fields} (names that changed), day, funds and, when it changed, night.
signal city_updated(summary: Dictionary)
## The host asked the headset to enter Explore. `start_center` holds where.
signal start_requested(at_house: bool)
## The city's clock stopped (held while exploring, or paused on the host) or
## started running again.
signal pause_changed(paused: bool)
## The link ended; `reason` is for the player.
signal disconnected(reason: String)
## Stop active missions and queue their last writes before replying to Stop Hosting.
signal host_stopping
## The Build device is asking its player to let this headset in.
signal approval_pending
## The Build device turned the request down (its player said no, nobody
## answered in time, or it is not taking requests); `reason` is for the player.
signal approval_denied(reason: String)
## The host refused a casino stake the headset had already taken locally; it
## has been returned to the headset's treasury.
signal casino_refused(reason: String)

## Hosts not heard for this long drop off the list.
const HOST_EXPIRY_MSEC := 4000
## Poses go out at most this often.
const POSE_INTERVAL_MSEC := 100
## Largest message accepted from a host once unpacked.
const MAX_INCOMING_BYTES := SaveFormat.MAX_DOCUMENT_BYTES + 1024 * 1024
const CONNECT_TIMEOUT_MSEC := 8000
const LEAVE_TIMEOUT_MSEC := 3000
## Each address of a QR code gets this long before the next is tried.
const CANDIDATE_TIMEOUT_MSEC := 2500

var beacon_port := CompanionLinkCodec.BEACON_PORT
## What the headset calls itself to the host, which shows it when asking its
## player to let the headset in.
var device_name := headset_label()
## The address that answered the last join (one of join_any's), set before
## `joined` is emitted; "" until then.
var connected_address := ""
## The game version the headset reports; the host refuses another.
var version := CompanionLinkCodec.game_version()
## The Build camera's focus for the most recent start, in map units.
var start_center := Vector3.ZERO
## Whether the host's clock is stopped, as last reported.
var paused := true
## Whether the host's view is at night, as last reported.
var night_mode := false
var live_clock := false
## Number of the last change set applied from the host.
var delta_seq := 0

## Sessions waiting for the host to read the ordered goodbye and disconnect.
var _closing: Dictionary[ENetConnection, int] = {}
var _conn: ENetConnection
var _peer: ENetPacketPeer
var _code := ""
var _stage := &"idle"     ## idle, connecting, hello, waiting (for approval), joined
var _approval := false
var _candidates := PackedStringArray()
var _port := 0
var _connect_timeout := CONNECT_TIMEOUT_MSEC
var _dialled := ""
var _nonce := PackedByteArray()
var _connect_started := 0
var _discovery: PacketPeerUDP
var _hosts: Dictionary = {}           ## "address:port" -> host record
var _sim: Simulation
var _layers: Dictionary = {}          ## host's layers as last sent
var _fields: Dictionary = {}          ## host's fields as last sent (JSON text)
var _pending_layers: Dictionary = {}  ## changed since last installed in the bound city
var _pending_fields: Dictionary = {}
## The map area the pending geometry changes cover (empty: none).
var _pending_area := Rect2i()
var _have_city := false
var _casino_seq := 0
var _commits: Dictionary = {}         ## seq -> [resort, game, staked] awaiting the host
var _quiet := false
var _last_pose := 0


## A friendly name for this headset: "Meta Quest 3" and the like where the
## model is recognisable, else the model, else the operating system.
static func headset_label() -> String:
	var model := OS.get_model_name().strip_edges()
	var lower := model.to_lower()
	for known: Array in [["quest 3s", "Meta Quest 3S"], ["quest 3", "Meta Quest 3"], ["quest pro", "Meta Quest Pro"],
			["quest 2", "Meta Quest 2"], ["quest", "Meta Quest"]]:
		if lower.contains(String(known[0])):
			return String(known[1])
	if not model.is_empty() and model != "GenericDevice":
		return model.left(64)
	return OS.get_name()


func is_joined() -> bool:
	return _stage == &"joined"


func is_connecting() -> bool:
	return _stage == &"connecting" or _stage == &"hello" or _stage == &"waiting"


## True while the Build player is being asked to let this headset in.
func is_waiting_for_approval() -> bool:
	return _stage == &"waiting"


func hosts() -> Array:
	return _hosts.values().map(func(h: Dictionary) -> Dictionary: return _public_host(h))


# ── Discovery ────────────────────────────────────────────────────────────

func start_discovery() -> void:
	if _discovery != null:
		return
	var udp := PacketPeerUDP.new()
	if udp.bind(beacon_port, "0.0.0.0") != OK:
		# Another program holds the port; typed addresses still work.
		return
	_discovery = udp
	set_process(true)


func stop_discovery() -> void:
	if _discovery != null:
		_discovery.close()
		_discovery = null
	if not _hosts.is_empty():
		_hosts.clear()
		hosts_changed.emit([])


# ── Joining ──────────────────────────────────────────────────────────────

## Join the Build device at `address`:`port` with its pairing code.
func join(address: String, port: int, code: String) -> Error:
	return _start(PackedStringArray([address]), port, code.strip_edges(), false)


## Join with a QR code's addresses: each is tried in order for a moment, and
## the first that answers is used.
func join_any(addresses: PackedStringArray, port: int, code: String) -> Error:
	return _start(addresses, port, code.strip_edges(), false)


## Ask the Build device at `address`:`port` to let this headset in without a
## code. approval_pending follows while its player decides; then joined, or
## approval_denied.
func request_approval(address: String, port: int) -> Error:
	return _start(PackedStringArray([address]), port, "", true)


func _start(addresses: PackedStringArray, port: int, code: String, approval: bool) -> Error:
	if _stage != &"idle":
		return ERR_ALREADY_IN_USE
	var targets := PackedStringArray()
	for address: String in addresses:
		if not address.strip_edges().is_empty(): targets.append(address.strip_edges())
	if (not approval and not CompanionLinkCodec.valid_code(code)) or targets.is_empty() or port <= 0 or port > 65535:
		return ERR_INVALID_PARAMETER
	_code = code
	_approval = approval
	_port = port
	connected_address = ""
	_candidates = targets.slice(1)
	_connect_timeout = CANDIDATE_TIMEOUT_MSEC if targets.size() > 1 else CONNECT_TIMEOUT_MSEC
	_reset_city()
	var made := _connect(targets[0])
	# A malformed first address still leaves the others to try.
	while made != OK and not _candidates.is_empty():
		var next := _candidates[0]
		_candidates = _candidates.slice(1)
		made = _connect(next)
	return made


func _connect(address: String) -> Error:
	var conn := ENetConnection.new()
	var made := conn.create_host(1, CompanionLinkCodec.CHANNELS)
	if made != OK:
		return made
	var peer := conn.connect_to_host(address, _port, CompanionLinkCodec.CHANNELS)
	if peer == null:
		conn.destroy()
		return ERR_CANT_CONNECT
	_conn = conn
	_peer = peer
	_dialled = address
	_stage = &"connecting"
	_connect_started = Time.get_ticks_msec()
	set_process(true)
	return OK


## The current address did not answer: move on to the next one, if any.
## False when none are left.
func _try_next() -> bool:
	while not _candidates.is_empty():
		var next := _candidates[0]
		_candidates = _candidates.slice(1)
		if _conn != null:
			_conn.destroy()
		_conn = null
		_peer = null
		_stage = &"idle"
		if _connect(next) == OK:
			return true
	return false


## Leave the host. Says goodbye when connected; emits nothing.
func leave() -> void:
	_close("", true)


## Apply the host's changes to `simulation`'s city from now on, and forward
## its casino play to the host. The city is first brought exactly up to what
## the host last sent. Null unbinds.
func bind_simulation(simulation: Simulation) -> void:
	if is_instance_valid(_sim) and _sim.casino_observer == _on_local_casino:
		_sim.casino_observer = Callable()
	_sim = simulation
	if _sim == null:
		return
	_sim.casino_observer = _on_local_casino
	if _have_city:
		# The bound city was opened from the same document; layers that came
		# through the open unchanged are not installed again, and nothing is
		# redrawn unless the buildings or ground differ.
		var current := CompanionCityDelta.layers_of(_sim.city) if _sim.city != null else {}
		for layer: String in _layers:
			if current.get(layer) == _layers[layer]: continue
			_pending_layers[layer] = true
			if layer in CompanionCityDelta.GEOMETRY_LAYERS: _note_area(Rect2i(0, 0, City.WIDTH, City.HEIGHT))
		for field: String in _fields: _pending_fields[field] = _fields[field]
		_install_pending({})


## Where the explorer is: map units, heading in radians (facing -sin, -cos on
## the map, as a Node3D's rotation.y gives) and the travel mode. Sent at most
## ten times a second.
func send_pose(position: Vector3, heading: float, mode: int) -> void:
	if not is_joined() or not position.is_finite() or not is_finite(heading):
		return
	var now := Time.get_ticks_msec()
	if now - _last_pose < POSE_INTERVAL_MSEC:
		return
	_last_pose = now
	_peer.send(CompanionLinkCodec.CHANNEL_POSE, CompanionLinkCodec.encode(CompanionLinkCodec.Kind.POSE,
		{"position": position, "heading": heading, "mode": mode}), 0)


## Tell the host the explorer entered Explore (it holds the clock if asked to).
func report_explore_entered() -> void:
	_send(CompanionLinkCodec.Kind.EXPLORE_ENTERED, {})


## Tell the host the explorer left Explore; `message` says why, if anything.
func report_explore_left(message: String) -> void:
	_send(CompanionLinkCodec.Kind.EXPLORE_LEFT, {"message": message.left(512)})


## Hand mission progress to the host, which saves it with the city.
func send_mod_progress(snapshot: Dictionary) -> void:
	_send(CompanionLinkCodec.Kind.MOD_PROGRESS, {"snapshot": snapshot})


func _exit_tree() -> void:
	leave()
	# The process may exit before another frame. Keep servicing reliable
	# packets until the host acknowledges goodbye or the bounded wait ends.
	while not _closing.is_empty(): _poll_closing(10)
	stop_discovery()
	bind_simulation(null)


func _process(_delta: float) -> void:
	poll()


## Service the network once.
func poll() -> void:
	_poll_closing(0)
	_poll_discovery()
	if _conn == null:
		return
	while _conn != null:
		var event: Array = _conn.service(0)
		var kind := int(event[0])
		if kind == ENetConnection.EVENT_NONE:
			break
		if kind == ENetConnection.EVENT_ERROR:
			_close("The network stopped working.", false)
			return
		match kind:
			ENetConnection.EVENT_CONNECT:
				_stage = &"hello"
				_peer.set_timeout(32, CompanionLinkCodec.PEER_TIMEOUT_MIN_MS, CompanionLinkCodec.PEER_TIMEOUT_MAX_MS)
				_candidates.clear()
				_send(CompanionLinkCodec.Kind.HELLO, {"protocol": CompanionLinkCodec.PROTOCOL,
					"version": version, "name": device_name.left(64), "approval": _approval})
			ENetConnection.EVENT_DISCONNECT:
				var was := _stage
				if was == &"connecting" and _try_next():
					return
				_peer = null
				_close("The Build device could not be reached." if was == &"connecting" else "The connection to the Build device was lost.", false)
				return
			ENetConnection.EVENT_RECEIVE:
				var peer: ENetPacketPeer = event[1]
				var packet := peer.get_packet()
				if peer == _peer:
					_on_packet(packet)
	if _stage == &"connecting" and Time.get_ticks_msec() - _connect_started > _connect_timeout:
		if _try_next():
			return
		_close("The Build device could not be reached. Check the address and that both are on the same network.", false)


# ── Messages ─────────────────────────────────────────────────────────────

func _on_packet(packet: PackedByteArray) -> void:
	var message := CompanionLinkCodec.decode(packet, MAX_INCOMING_BYTES)
	if message.is_empty():
		return
	var payload: Dictionary = message.payload
	match int(message.kind):
		CompanionLinkCodec.Kind.CHALLENGE:
			var host_nonce: Variant = payload.get("nonce", null)
			if _approval or _stage != &"hello" or typeof(host_nonce) != TYPE_PACKED_BYTE_ARRAY or (host_nonce as PackedByteArray).size() != CompanionLinkCodec.NONCE_BYTES:
				return
			_nonce = CompanionLinkCodec.nonce()
			_send(CompanionLinkCodec.Kind.PROOF, {"nonce": _nonce, "proof": CompanionLinkCodec.proof(_code, host_nonce, _nonce, "headset")})
			_peer.set_meta("host_nonce", host_nonce)
		CompanionLinkCodec.Kind.APPROVAL_PENDING:
			if _approval and _stage == &"hello":
				_stage = &"waiting"
				approval_pending.emit()
		CompanionLinkCodec.Kind.WELCOME:
			if _approval:
				# Let in by the Build player: there is no code to prove.
				if _stage != &"waiting" or not CompanionLinkCodec.flag(payload, "approved"):
					return
			else:
				if _stage != &"hello" or not _peer.has_meta("host_nonce"):
					return
				var expected := CompanionLinkCodec.proof(_code, _nonce, _peer.get_meta("host_nonce"), "host")
				if not CompanionLinkCodec.proof_matches(expected, payload.get("proof", null)):
					_close("That Build device did not accept the pairing code.", true)
					return
			_stage = &"joined"
			connected_address = _dialled
			live_clock = CompanionLinkCodec.flag(payload, "live_clock")
			joined.emit()
		CompanionLinkCodec.Kind.REFUSED:
			var reason := CompanionLinkCodec.text(payload, "reason", 512)
			if reason == "": reason = "The Build device refused the headset."
			if _approval and _stage != &"joined":
				_close("", false)
				approval_denied.emit(reason)
			else:
				_close(reason, false)
		CompanionLinkCodec.Kind.BYE:
			var reason := CompanionLinkCodec.text(payload, "reason", 512)
			var finish_progress := is_joined() and CompanionLinkCodec.flag(payload, "finish_progress")
			if finish_progress: host_stopping.emit()
			_close(reason if reason != "" else "The Build device ended the link.", finish_progress)
		_:
			if is_joined(): _on_joined_message(int(message.kind), payload)


func _on_joined_message(kind: int, payload: Dictionary) -> void:
	match kind:
		CompanionLinkCodec.Kind.CITY:
			_on_city(payload)
		CompanionLinkCodec.Kind.DELTA:
			if _have_city: _on_delta(payload)
		CompanionLinkCodec.Kind.START:
			var center: Variant = payload.get("view_center", null)
			if typeof(center) == TYPE_VECTOR3 and (center as Vector3).is_finite(): start_center = center
			start_requested.emit(CompanionLinkCodec.flag(payload, "at_house"))
		CompanionLinkCodec.Kind.CLOCK:
			paused = CompanionLinkCodec.flag(payload, "paused", true)
			pause_changed.emit(paused)
		CompanionLinkCodec.Kind.CASINO_REPLY:
			var seq := CompanionLinkCodec.whole(payload, "seq", -1)
			var commit: Array = _commits.get(seq, [])
			_commits.erase(seq)
			if CompanionLinkCodec.flag(payload, "ok"):
				return
			if not commit.is_empty() and is_instance_valid(_sim):
				# Give the stake back here without telling the host again.
				_quiet = true
				_sim.casino_refund(commit[0], commit[1], commit[2])
				_quiet = false
			casino_refused.emit(CompanionLinkCodec.text(payload, "reason", 512))


func _on_city(payload: Dictionary) -> void:
	var bytes: Variant = payload.get("document", null)
	if typeof(bytes) != TYPE_PACKED_BYTE_ARRAY:
		_close("The city could not be received.", true)
		return
	var parsed: Variant = JSON.parse_string((bytes as PackedByteArray).get_string_from_utf8())
	if typeof(parsed) != TYPE_DICTIONARY or typeof((parsed as Dictionary).get("city", null)) != TYPE_DICTIONARY:
		_close("The city could not be received.", true)
		return
	var city_doc: Dictionary = parsed.city
	var layers := CompanionCityDelta.layers_of_document(city_doc)
	var fields := CompanionCityDelta.fields_of_document(city_doc)
	var document := SaveFormat.load_document(parsed)
	if not bool(document.ok) or layers.is_empty():
		_close("The city could not be opened: %s" % String(document.get("error", "it is damaged.")), true)
		return
	_reset_city()
	delta_seq = 0
	_layers = layers
	_fields = fields
	_have_city = true
	var center: Variant = payload.get("view_center", null)
	if typeof(center) == TYPE_VECTOR3 and (center as Vector3).is_finite(): start_center = center
	night_mode = CompanionLinkCodec.flag(payload, "night")
	document["view_center"] = start_center
	document["at_house"] = CompanionLinkCodec.flag(payload, "at_house")
	document["night_mode"] = night_mode
	city_received.emit(document)


func _on_delta(payload: Dictionary) -> void:
	var layers: Variant = payload.get("layers", {})
	var fields: Variant = payload.get("fields", {})
	if typeof(layers) != TYPE_DICTIONARY or typeof(fields) != TYPE_DICTIONARY:
		return
	for layer: Variant in layers:
		var layer_name := String(layer)
		var size := CompanionCityDelta.layer_size(layer_name)
		if size < 0:
			continue
		if layers[layer] == null:
			if layer_name == CompanionCityDelta.VERTICES:
				_layers.erase(layer_name)
				_pending_layers[layer_name] = true
				_note_area(Rect2i(0, 0, City.WIDTH, City.HEIGHT))
			continue
		var patched := CompanionCityDelta.patch(_layers.get(layer_name, PackedByteArray()), layers[layer], size)
		if patched.is_empty():
			_close("The city changes could not be applied.", true)
			return
		_layers[layer_name] = patched
		_pending_layers[layer_name] = true
		if layer_name in CompanionCityDelta.GEOMETRY_LAYERS:
			for run: Variant in layers[layer]:
				_note_area(CompanionCityDelta.run_rect(layer_name, int(run[0]), (run[1] as PackedByteArray).size()))
	for field: Variant in fields:
		var value: Variant = fields[field]
		if value != null and typeof(value) != TYPE_STRING:
			continue
		if value == null: _fields.erase(String(field))
		else: _fields[String(field)] = value
		_pending_fields[String(field)] = value
	delta_seq = CompanionLinkCodec.whole(payload, "seq", delta_seq)
	var extra := {}
	if typeof(payload.get("night", null)) == TYPE_BOOL:
		night_mode = bool(payload.night)
		extra["night"] = night_mode
	_install_pending(extra)


## Install what changed since the last install in the bound city.
func _install_pending(extra: Dictionary) -> void:
	if not is_instance_valid(_sim) or _sim.city == null:
		return
	var city := _sim.city
	var layer_names := _pending_layers.keys()
	var field_names := _pending_fields.keys()
	var area := _pending_area
	_pending_area = Rect2i()
	var funds_before := city.funds
	var problem := CompanionCityDelta.install_layers(city, _layers, layer_names)
	if problem == "":
		problem = CompanionCityDelta.install_fields(city, _pending_fields)
	_pending_layers.clear()
	_pending_fields.clear()
	if problem != "":
		print("VR link: a city change was refused: %s" % problem)
	# Keep the date the headset shows with the host's.
	_sim.clock.founded_year = city.founded_year
	_sim.clock.day = city.day
	if city.funds != funds_before:
		_sim.funds_changed.emit(city.funds)
	# "area": the map cells whose buildings or ground changed, so the headset
	# redraws only those; a whole install covers the whole map.
	var summary := {"layers": layer_names, "fields": field_names, "day": city.day, "funds": city.funds, "area": area}
	summary.merge(extra)
	city_updated.emit(summary)


# ── Casino ───────────────────────────────────────────────────────────────

func _on_local_casino(op: StringName, args: Array, result: Variant) -> void:
	if _quiet or not is_joined():
		return
	if op == &"commit" and result != true:
		return
	_casino_seq += 1
	if op == &"commit":
		_commits[_casino_seq] = [StringName(args[0]), StringName(args[1]), int(args[2])]
	var wire: Array = []
	for value: Variant in args:
		wire.append(String(value) if typeof(value) == TYPE_STRING_NAME else value)
	_send(CompanionLinkCodec.Kind.CASINO_OP, {"seq": _casino_seq, "op": String(op), "args": wire})


# ── Plumbing ─────────────────────────────────────────────────────────────

func _send(kind: int, payload: Dictionary) -> void:
	if _peer == null or not (_stage == &"hello" or _stage == &"joined"):
		return
	_peer.send(CompanionLinkCodec.CHANNEL_STATE, CompanionLinkCodec.encode(kind, payload), ENetPacketPeer.FLAG_RELIABLE)


func _close(reason: String, say_bye: bool) -> void:
	if _conn == null:
		return
	var was_open := _stage != &"idle"
	if _peer != null and say_bye and _stage == &"joined":
		# The host disconnects after reading BYE, on the same reliable channel
		# as mission progress. A flush alone cannot deliver a fragmented send.
		_send(CompanionLinkCodec.Kind.BYE, {"reason": "The headset left."})
		_conn.flush()
		_closing[_conn] = Time.get_ticks_msec() + LEAVE_TIMEOUT_MSEC
	else:
		if _peer != null: _peer.peer_disconnect_now()
		_conn.destroy()
	_conn = null
	_peer = null
	_stage = &"idle"
	_candidates.clear()
	_commits.clear()
	paused = true
	if was_open and reason != "":
		disconnected.emit(reason)


func _poll_closing(wait_msec: int) -> void:
	for connection: ENetConnection in _closing.keys():
		var event := connection.service(wait_msec)
		if event[0] == ENetConnection.EVENT_RECEIVE: (event[1] as ENetPacketPeer).get_packet()
		if event[0] in [ENetConnection.EVENT_ERROR, ENetConnection.EVENT_DISCONNECT] or Time.get_ticks_msec() >= _closing[connection]:
			_closing.erase(connection)
			connection.destroy()


func _note_area(rect: Rect2i) -> void:
	if not rect.has_area(): return
	_pending_area = rect if not _pending_area.has_area() else _pending_area.merge(rect)


func _reset_city() -> void:
	_layers.clear()
	_fields.clear()
	_pending_layers.clear()
	_pending_fields.clear()
	_pending_area = Rect2i()
	_have_city = false


func _poll_discovery() -> void:
	if _discovery == null:
		return
	var changed := false
	while _discovery.get_available_packet_count() > 0:
		var packet := _discovery.get_packet()
		var address := _discovery.get_packet_ip()
		if packet.size() > 2048:
			continue
		var beacon: Variant = JSON.parse_string(packet.get_string_from_utf8())
		if typeof(beacon) != TYPE_DICTIONARY or beacon.get("magic", "") != CompanionLinkCodec.BEACON_MAGIC:
			continue
		var port: Variant = beacon.get("port", 0)
		if typeof(port) != TYPE_FLOAT or int(port) <= 0 or int(port) > 65535:
			continue
		var record := {"name": CompanionLinkCodec.text(beacon, "name", 64), "city": CompanionLinkCodec.text(beacon, "city", 64),
			"address": address, "port": int(port), "version": CompanionLinkCodec.text(beacon, "version", 32),
			"busy": CompanionLinkCodec.flag(beacon, "busy"), "approval": CompanionLinkCodec.flag(beacon, "approval"),
			"seen": Time.get_ticks_msec()}
		var key := "%s:%d" % [address, int(port)]
		var before: Dictionary = _hosts.get(key, {})
		if before.is_empty() or _public_host(before) != _public_host(record):
			changed = true
		_hosts[key] = record
	var now := Time.get_ticks_msec()
	for key: String in _hosts.keys():
		if now - int(_hosts[key].seen) > HOST_EXPIRY_MSEC:
			_hosts.erase(key)
			changed = true
	if changed:
		hosts_changed.emit(hosts())


static func _public_host(record: Dictionary) -> Dictionary:
	return {"name": record.name, "city": record.city, "address": record.address, "port": record.port,
		"version": record.version, "busy": record.busy, "approval": record.approval}
