# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The native `.sc2d` save format.
##
## A save is one JSON document:
##
##   {
##     "format": "sc2d", "version": 2,
##     "stage": "play" | "editing",   # "editing": an unfounded map
##     "generator": {...},            # editing only: the settings that made the map
##     "header": {name, mayor, year, day, population, funds, saved_at, stage,
##                app_version},   # the game version that wrote the file
##     "city": {name, mayor, founded_year, day, funds, difficulty, rotation,
##              sea_level, status,
##              "layers": {layer_name: base64(deflate(bytes))},
##              "facilities": {"x,y": record}, "signs": {"x,y": text},
##              # terrain: "terrain_vertices": base64(deflate(bytes))
##              # or "terrain_model": "per_tile" (independent tiles)
##             },
##     "snapshot": {...}          # Simulation.snapshot(), stored as given
##   }
##
## The header repeats what the load dialog needs so `list_saves()` can show
## a directory without decoding a single layer.
class_name SaveFormat
extends RefCounted

const LoadBudget := preload("res://scripts/view/loading_frame_budget.gd")

const FORMAT := "sc2d"
const VERSION := 2
const EXTENSION := "sc2d"
## Each save stages its document in a private sibling folder with this prefix.
const STAGING_PREFIX := ".sc2d-save-"
## File in a staging folder naming the save it replaces.
const STAGING_TARGET := "target"
## An abandoned staging folder is removed only after this long untouched, so a
## save another running copy of the game is still writing is never disturbed.
const STAGING_STALE_SECONDS := 600
## Largest document opened. The biggest included city is about 0.55 MB; this is
## the cloud asset limit and leaves more than a hundredfold headroom.
const MAX_DOCUMENT_BYTES := 64 * 1024 * 1024
## A save of a founded, running city.
const STAGE_PLAY := "play"
## A save of a map still being shaped; loading it returns to the editing stage.
const STAGE_EDITING := "editing"
## Preserve independent imported tile geometry without reconstructing a lattice.
const TERRAIN_PER_TILE := "per_tile"

## Layer name -> expected byte length. Altitude is two bytes per tile.
const LAYER_SIZES := {
	"terrain": City.WIDTH * City.HEIGHT,
	"altitude": City.WIDTH * City.HEIGHT * 2,
	"building": City.WIDTH * City.HEIGHT * 2,
	"zone": City.WIDTH * City.HEIGHT,
	"flags": City.WIDTH * City.HEIGHT,
	"underground": City.WIDTH * City.HEIGHT,
	"traffic": City.HALF * City.HALF,
	"pollution": City.HALF * City.HALF,
	"land_value": City.HALF * City.HALF,
	"crime": City.HALF * City.HALF,
	"police": City.QUARTER * City.QUARTER,
	"fire_cover": City.QUARTER * City.QUARTER,
	"density": City.QUARTER * City.QUARTER,
	"growth": City.QUARTER * City.QUARTER,
}
const VERTEX_BYTES := TerrainSurface.VERTS_X * TerrainSurface.VERTS_Y

## Browse requests always reread the file; parsing is skipped only when the text
## and modification time match the cached copy. Callers get a deep copy of the
## cached header, so editing it cannot corrupt the cache.
const HEADER_CACHE_LIMIT := 64
## Largest number a save header may carry (every whole number below it is
## exact in JSON), and the latest save time listed (the end of the year 9999).
const HEADER_NUMBER_LIMIT := 9.0e15
const HEADER_SAVED_AT_LIMIT := 253402300799.0
const HEADER_CACHE_BYTES := 8 * 1024 * 1024
static var _header_cache: Dictionary = {}
static var _header_cache_bytes := 0


static func default_dir() -> String:
	return "user://saves"


## Write the city and the simulation snapshot to `path`. `stage` marks an
## unfounded map (STAGE_EDITING) whose `generator` settings are kept so the
## map can be regenerated after loading.
##
## `encoded_city` is `encode_city(city)` when the caller has just computed it
## for this same city state; the document then reuses it instead of encoding
## every layer a second time. A supplied revision is checked after staging
## the new bytes. An empty revision expects the destination to be absent.
static func save(path: String, city: City, sim_snapshot: Dictionary = {}, stage: String = STAGE_PLAY, generator: Dictionary = {}, explore_mods: Dictionary = {}, encoded_city: Dictionary = {}, expected_revision: Variant = null) -> Error:
	var built := _document(city, sim_snapshot, stage, generator, explore_mods, encoded_city)
	if built.error != OK:
		return built.error
	var dir := path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		var made := DirAccess.make_dir_recursive_absolute(dir)
		if made != OK:
			return made
	return _write_replacement(path, _document_bytes(built.doc), expected_revision)


## The document `save` would write, as bytes, without touching any file. Empty
## when `save` would refuse the city or its snapshot.
static func to_bytes(city: City, sim_snapshot: Dictionary = {}, stage: String = STAGE_PLAY, generator: Dictionary = {}, explore_mods: Dictionary = {}) -> PackedByteArray:
	var built := _document(city, sim_snapshot, stage, generator, explore_mods)
	if built.error != OK:
		return PackedByteArray()
	return _document_bytes(built.doc)


## {error, doc}: the checked save document. `error` is OK, or the reason `save`
## refuses to write it.
static func _document(city: City, sim_snapshot: Dictionary, stage: String, generator: Dictionary, explore_mods: Dictionary, encoded_city: Dictionary = {}) -> Dictionary:
	if city == null:
		return {"error": ERR_INVALID_PARAMETER, "doc": {}}
	# Reject invalid applied metadata before staging or replacing any save.
	if not StreetNamingCodec.validate(city.street_naming).ok:
		return {"error": ERR_INVALID_DATA, "doc": {}}
	if validate_snapshot(sim_snapshot) != "" or TourismSaveCodec.problem(sim_snapshot, city) != "":
		return {"error": ERR_INVALID_DATA, "doc": {}}

	if not AgriculturalParcels.validate(city,city.agricultural_parcels.records()).ok or not AgriculturalParcels.coverage(city,city.agricultural_parcels):
		return {"error": ERR_INVALID_DATA, "doc": {}}
	if not _parcel_references_valid(sim_snapshot,city) or not _parcel_migration_valid(sim_snapshot,city): return {"error": ERR_INVALID_DATA, "doc": {}}
	var doc := {
		"format": FORMAT,
		"version": VERSION,
		"stage": stage,
		"header": _header(city, sim_snapshot, stage),
		"city": encoded_city if not encoded_city.is_empty() else encode_city(city),
		"snapshot": sim_snapshot,
	}
	var progress := ExploreModProgress.new()
	progress.restore(explore_mods)
	var committed := progress.snapshot()
	if not committed.is_empty(): doc["explore_mods"] = committed
	if not generator.is_empty():
		var stored_generator := generator.duplicate()
		if stored_generator.get("seed") is int:
			stored_generator["seed"] = str(stored_generator["seed"])
		if stored_generator.get("source") == "real_world":
			stored_generator["terrain_origin"] = RealWorldManifest.sanitize_origin(generator.get("terrain_origin"))
		doc["generator"] = stored_generator
	return {"error": OK, "doc": doc}


static func _document_bytes(doc: Dictionary) -> PackedByteArray:
	# Hazard workers consume RNG in tile-record insertion order. Sorting JSON
	# keys silently changes their next day after loading the same saved state.
	return JSON.stringify(doc, "", false).to_utf8_buffer()


## Reserve a private sibling directory so an interrupted/parallel save cannot
## collide with or truncate another writer's temporary file. Only the final
## rename touches the destination; never delete the previous save as a fallback.
static func _write_replacement(path: String, bytes: PackedByteArray, expected_revision: Variant = null) -> Error:
	var absolute := ProjectSettings.globalize_path(path)
	if DirAccess.dir_exists_absolute(absolute):
		return ERR_FILE_CANT_WRITE
	var parent := absolute.get_base_dir()
	if parent.is_empty():
		parent = "."
	var staging := ""
	var nonce := "%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	for attempt in range(16):
		var candidate := parent.path_join(STAGING_PREFIX + "%s-%d" % [nonce, attempt])
		var made := DirAccess.make_dir_absolute(candidate)
		if made == OK:
			staging = candidate
			break
		if made != ERR_ALREADY_EXISTS:
			return made
	if staging.is_empty():
		return ERR_ALREADY_EXISTS
	# Name the save being replaced, so recover_interrupted_saves() can put the
	# previous city back if publication stops halfway.
	var marker := FileAccess.open(staging.path_join(STAGING_TARGET), FileAccess.WRITE)
	if marker == null:
		var opened := FileAccess.get_open_error()
		_discard_staged_save(staging)
		return opened
	marker.store_string(absolute.get_file())
	marker.close()
	var temporary := staging.path_join("document")
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		var opened := FileAccess.get_open_error()
		_discard_staged_save(staging)
		return opened
	var stored := file.store_buffer(bytes)
	file.flush()
	var written := file.get_error()
	file.close()
	if not stored or written != OK:
		_discard_staged_save(staging)
		return written if written != OK else ERR_FILE_CANT_WRITE
	# Reopen after close: a buffered write/close failure must never publish a
	# partial document, even when the platform's last-error getter missed it.
	var verify := FileAccess.open(temporary, FileAccess.READ)
	if verify == null:
		var opened := FileAccess.get_open_error()
		_discard_staged_save(staging)
		return opened
	var matches := verify.get_length() == bytes.size() and verify.get_buffer(bytes.size()) == bytes
	verify.close()
	if not matches:
		_discard_staged_save(staging)
		return ERR_FILE_CANT_WRITE
	if expected_revision != null:
		var exists := FileAccess.file_exists(absolute)
		if (exists and (expected_revision == "" or FileAccess.get_sha256(absolute) != expected_revision)) \
				or (not exists and expected_revision != ""):
			_discard_staged_save(staging)
			return ERR_ALREADY_EXISTS
	return _publish_staged_save(staging, absolute, OS.has_feature("windows"))


## Some platform backends remove the destination before moving the new file
## into place. On those backends keep a verified copy of the old save until the
## move succeeds. A failed restoration intentionally leaves previous.sc2d in staging.
static func _publish_staged_save(staging: String, absolute: String, preserve_backup: bool) -> Error:
	var previous := staging.path_join("previous.sc2d")
	var has_previous := preserve_backup and FileAccess.file_exists(absolute)
	var original := PackedByteArray()
	if has_previous:
		var source := FileAccess.open(absolute, FileAccess.READ)
		if source == null:
			var opened := FileAccess.get_open_error()
			_discard_staged_save(staging)
			return opened
		var expected_size := source.get_length()
		original = source.get_buffer(expected_size)
		var read_error := source.get_error()
		source.close()
		if original.size() != expected_size or read_error != OK:
			_discard_staged_save(staging)
			return ERR_FILE_CANT_READ
		var copied := DirAccess.copy_absolute(absolute, previous)
		var verified := false
		if copied == OK:
			var backup := FileAccess.open(previous, FileAccess.READ)
			if backup != null:
				verified = backup.get_length() == original.size() and backup.get_buffer(original.size()) == original
				backup.close()
		if not verified:
			if FileAccess.file_exists(previous):
				DirAccess.remove_absolute(previous)
			_discard_staged_save(staging)
			return copied if copied != OK else ERR_FILE_CANT_WRITE
	var replaced := DirAccess.rename_absolute(staging.path_join("document"), absolute)
	if replaced != OK and has_previous:
		# A destination still holding the previous city makes the copy redundant;
		# Windows refuses the move this way while another program has it open.
		if FileAccess.file_exists(absolute) and FileAccess.get_file_as_bytes(absolute) == original:
			DirAccess.remove_absolute(previous)
			_discard_staged_save(staging)
			return replaced
		# Restore only a missing destination, never overwrite a file another
		# process may have published. Preserve recovery bytes if this also fails.
		_restore_previous_save(staging, absolute)
		return replaced
	if has_previous:
		DirAccess.remove_absolute(previous)
	_discard_staged_save(staging)
	return replaced


## Puts back cities that an interrupted save left only as a recovery copy in
## dir. Windows removes a save before moving its replacement into place, so a
## save stopped between the two leaves the previous city in its staging folder
## and nothing at its path. Restores each such city whose path is still empty
## and returns how many were restored. In the saves folder it also clears
## staging folders abandoned by a save that stopped before publishing.
static func recover_interrupted_saves(dir: String, stale_seconds: int = STAGING_STALE_SECONDS) -> int:
	var absolute := ProjectSettings.globalize_path(dir)
	var directory := DirAccess.open(absolute)
	if directory == null:
		return 0
	directory.include_hidden = true
	var sweep := absolute.simplify_path() == ProjectSettings.globalize_path(default_dir()).simplify_path()
	var restored := 0
	for name: String in directory.get_directories():
		if not name.begins_with(STAGING_PREFIX):
			continue
		var staging := absolute.path_join(name)
		var marker := staging.path_join(STAGING_TARGET)
		var stale := sweep and _stale_staging(staging, name, stale_seconds)
		if not FileAccess.file_exists(staging.path_join("previous.sc2d")):
			if stale:
				_discard_staged_save(staging)
			continue
		if FileAccess.file_exists(marker):
			var target := FileAccess.get_file_as_string(marker).strip_edges()
			# The marker names a file beside the staging folder, never another path.
			if not target.is_empty() and target.get_file() == target and not target.begins_with("."):
				if _restore_previous_save(staging, absolute.path_join(target)) == OK:
					restored += 1
					continue
		# The previous city stays as a recovery copy; only the document that was
		# never published (its save already reported failure) is dropped.
		if stale and FileAccess.file_exists(staging.path_join("document")):
			DirAccess.remove_absolute(staging.path_join("document"))
	return restored


## True for a staging folder this code named, written by another process and
## untouched for stale_seconds. This process's own folders are never stale: a
## save may be publishing from one right now.
static func _stale_staging(staging: String, name: String, stale_seconds: int) -> bool:
	var parts := name.trim_prefix(STAGING_PREFIX).split("-")
	if parts.size() != 3:
		return false
	for part: String in parts:
		if part.is_empty() or not part.is_valid_int() or part.begins_with("+") or part.begins_with("-"):
			return false
	if int(parts[0]) == OS.get_process_id():
		return false
	var newest := FileAccess.get_modified_time(staging)
	for file: String in ["document", STAGING_TARGET, "previous.sc2d"]:
		if FileAccess.file_exists(staging.path_join(file)):
			newest = maxi(newest, FileAccess.get_modified_time(staging.path_join(file)))
	return int(Time.get_unix_time_from_system()) - newest >= stale_seconds


static func _restore_previous_save(staging: String, absolute: String) -> Error:
	if FileAccess.file_exists(absolute) or DirAccess.dir_exists_absolute(absolute):
		return ERR_ALREADY_EXISTS
	var restored := DirAccess.rename_absolute(staging.path_join("previous.sc2d"), absolute)
	if restored == OK:
		_discard_staged_save(staging)
	return restored


static func _discard_staged_save(staging: String) -> void:
	for name: String in ["document", STAGING_TARGET]:
		if FileAccess.file_exists(staging.path_join(name)):
			DirAccess.remove_absolute(staging.path_join(name))
	DirAccess.remove_absolute(staging)


## Player-facing reasons a city file cannot be opened.
const MESSAGE_MISSING := "The file couldn't be found."
const MESSAGE_UNREADABLE := "The file couldn't be read. Check that it is still available."
const MESSAGE_NOT_A_CITY := "This file isn't a Sin City: Desert Dreams city."
const MESSAGE_NEWER := "This city was saved by a newer version of the game."
const MESSAGE_DAMAGED := "This city file is damaged and can't be opened."


## Read a save. Returns {ok, city, snapshot, stage, generator, error, version};
## `error` is player-facing, and a technical `detail` may accompany it.
static func load(path: String) -> Dictionary:
	var read := _load_path
	return read.call(path, null)


## Read and validate a city before changing the live session. The street
## projection can share frames with the overlay while the old city is held.
static func load_during_loading(path: String, budget: LoadBudget) -> Dictionary:
	await budget.stage("Reading the city file")
	return await _load_path(path, budget)


static func _load_path(path: String, budget: LoadBudget) -> Dictionary:
	var result := _load_result()
	if not FileAccess.file_exists(path):
		recover_interrupted_saves(path.get_base_dir())
	if not FileAccess.file_exists(path):
		result["error"] = MESSAGE_MISSING
		return result
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		result["error"] = MESSAGE_UNREADABLE
		result["detail"] = "Cannot open file (error %d)." % FileAccess.get_open_error()
		return result
	if file.get_length() > MAX_DOCUMENT_BYTES:
		file.close()
		result["error"] = MESSAGE_NOT_A_CITY
		result["detail"] = "File is larger than any city save."
		return result
	var text := file.get_as_text()
	file.close()
	# Remember which bytes were decoded even if the path changes while the
	# simulation is being restored over multiple frames.
	result["source_sha256"] = text.sha256_text()
	if budget != null: return await _decode_text(text, result, budget)
	return _load_text(text, result)


## Read a save document from memory, exactly as `load` reads it from a file.
static func load_bytes(bytes: PackedByteArray) -> Dictionary:
	var result := _load_result()
	if bytes.size() > MAX_DOCUMENT_BYTES:
		result["error"] = MESSAGE_NOT_A_CITY
		result["detail"] = "Document is larger than any city save."
		return result
	return _load_text(bytes.get_string_from_utf8(), result)


## Read an already parsed save document, exactly as `load` reads a file's.
static func load_document(doc: Dictionary) -> Dictionary:
	return _load_parsed(doc, _load_result())


static func _load_result() -> Dictionary:
	return {"ok": false, "city": null, "snapshot": {}, "stage": STAGE_PLAY, "generator": {}, "error": "", "version": 0, "topology": null, "explore_mods": {}, "mod_notices": []}


static func _load_text(text: String, result: Dictionary) -> Dictionary:
	var decode := _decode_text
	return decode.call(text, result, null)


## The parsed document, or null. A file cut short is an expected condition
## that the caller reports to the player, so it is not also logged as an
## engine error.
static func _parse_json(text: String) -> Variant:
	var json := JSON.new()
	return json.data if json.parse(text) == OK else null


static func _decode_text(text: String, result: Dictionary, budget: LoadBudget) -> Dictionary:
	var parsed: Variant = _parse_json(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		result["error"] = MESSAGE_NOT_A_CITY
		return result
	if budget != null: return await _decode_document(parsed, result, budget)
	return _load_parsed(parsed, result)


static func _load_parsed(doc: Dictionary, result: Dictionary) -> Dictionary:
	var decode := _decode_document
	return decode.call(doc, result, null)


## A city this build cannot read that a later version of the game wrote is
## reported as newer, not as damaged: it may hold content this build lacks.
static func _decode_document(doc: Dictionary, result: Dictionary, budget: LoadBudget) -> Dictionary:
	var decoded: Dictionary
	if budget != null:
		decoded = await _decode_fields(doc, result, budget)
	else:
		var decode := _decode_fields
		decoded = decode.call(doc, result, null)
	if not bool(decoded["ok"]) and String(decoded["error"]) == MESSAGE_DAMAGED and saved_by_newer_version(doc):
		decoded["error"] = MESSAGE_NEWER
	return decoded


## The version of the game writing saves now ("" when the project names none).
static func app_version() -> String:
	return String(ProjectSettings.get_setting("application/config/version", ""))


## True when the save document names a later game version than this one.
## Saves written before the header carried a version are never newer.
static func saved_by_newer_version(doc: Dictionary) -> bool:
	var header: Variant = doc.get("header", null)
	if not header is Dictionary or not (header as Dictionary).get("app_version") is String: return false
	return compare_versions(String(header["app_version"]), app_version()) > 0


## Order two dotted version numbers ("0.9.1" against "0.10"): 1 when `a` is
## later, -1 when earlier, 0 when equal or when either is not a version number.
static func compare_versions(a: String, b: String) -> int:
	var left := a.strip_edges().split(".")
	var right := b.strip_edges().split(".")
	if a.strip_edges().is_empty() or b.strip_edges().is_empty() or left.size() > 8 or right.size() > 8: return 0
	for part: String in left + right:
		if part.is_empty() or part.length() > 9 or not part.is_valid_int() or part.begins_with("+") or part.begins_with("-"): return 0
	for index in maxi(left.size(), right.size()):
		var x := int(left[index]) if index < left.size() else 0
		var y := int(right[index]) if index < right.size() else 0
		if x != y: return 1 if x > y else -1
	return 0


static func _decode_fields(doc: Dictionary, result: Dictionary, budget: LoadBudget) -> Dictionary:
	# A shared file is untrusted: check each value's type before converting it.
	if typeof(doc.get("format", "")) != TYPE_STRING or doc.get("format", "") != FORMAT or not _is_whole(doc.get("version", 0)):
		result["error"] = MESSAGE_NOT_A_CITY
		return result
	var version := int(doc.get("version", 0))
	result["version"] = version
	if version > VERSION:
		result["error"] = MESSAGE_NEWER
		return result
	if version < 1:
		result["error"] = MESSAGE_NOT_A_CITY
		return result
	var stage: Variant = doc.get("stage", null)
	if typeof(stage) != TYPE_STRING or stage not in [STAGE_PLAY, STAGE_EDITING]:
		result["error"] = MESSAGE_DAMAGED
		result["detail"] = "Save has no valid stage."
		return result
	var city_doc: Variant = doc.get("city", null)
	if typeof(city_doc) != TYPE_DICTIONARY:
		result["error"] = MESSAGE_DAMAGED
		result["detail"] = "Save has no city."
		return result
	var snap: Variant = doc.get("snapshot", {})
	if stage == STAGE_PLAY and not snap is Dictionary:
		result["error"] = MESSAGE_DAMAGED
		result["detail"] = "Save has no valid simulation snapshot."
		return result
	var decoded := _decode_city_layers(city_doc, version)
	if decoded.city != null:
		var topology := StreetTopology.new()
		if budget != null:
			await budget.stage("Reading the street network")
			await topology.rebuild_during_loading(decoded.city, budget)
			if budget.due(): await budget.next_frame()
		else:
			topology.rebuild(decoded.city)
		decoded = _reconcile_decoded_city(decoded.city, topology)
	if decoded["city"] == null:
		# Keep the technical reason for diagnostics, out of the player's view.
		result["error"] = MESSAGE_DAMAGED
		result["detail"] = String(decoded["error"])
		return result
	result["city"] = decoded["city"]
	if stage != STAGE_PLAY:
		# An unfounded map has never run; founding derives its maps afresh.
		(decoded["city"] as City).restored_layers.clear()
	# The street topology built while validating names belongs to this City;
	# callers may reuse it instead of rebuilding it from the same layers.
	result["topology"] = decoded.get("topology", null)
	result["snapshot"] = snap if typeof(snap) == TYPE_DICTIONARY else {}
	if not _parcel_references_valid(result["snapshot"],result["city"]):
		result["city"] = null
		result["topology"] = null
		result["error"] = MESSAGE_DAMAGED
		result["detail"] = "Invalid agricultural parcel references."
		return result
	if stage == STAGE_PLAY:
		var problem := validate_snapshot(result["snapshot"])
		if problem == "":
			problem = TourismSaveCodec.problem(result["snapshot"], decoded["city"])
		if problem != "":
			# Refuse it here, before the open city is replaced.
			result["city"] = null
			result["topology"] = null
			result["error"] = MESSAGE_DAMAGED
			result["detail"] = problem
			return result
	if not _parcel_migration_valid(result["snapshot"],result["city"]):
		result["city"] = null
		result["topology"] = null
		result["error"] = MESSAGE_DAMAGED
		result["detail"] = "Agricultural legacy migration failed."
		return result
	result["stage"] = stage
	var generator: Variant = doc.get("generator", {})
	result["generator"] = generator if typeof(generator) == TYPE_DICTIONARY else {}
	var seed: Variant = result["generator"].get("seed")
	if seed is String and seed.is_valid_int():
		result["generator"]["seed"] = int(seed)
	elif (seed is int or seed is float) and _is_whole(seed):
		result["generator"]["seed"] = int(seed)
	var source: Variant = result["generator"].get("source")
	if source is String and source == "real_world":
		result["generator"]["terrain_origin"] = RealWorldManifest.sanitize_origin(generator.get("terrain_origin"))
	var progress := ExploreModProgress.new()
	var restored := progress.restore(doc.get("explore_mods", {}))
	result["explore_mods"] = progress.snapshot()
	result["mod_notices"] = restored.notices
	result["ok"] = true
	return result


## Default save() shape of every simulation system, by system key, for
## validate_snapshot. Built once from fresh systems.
static var _system_shapes: Dictionary = {}


## Why a saved simulation snapshot cannot be restored, or "" when it can. Each
## field is checked against the kind of value the game stores there: numbers
## where numbers belong, lists and tables where those belong. Fields the game
## does not know are left alone; missing fields take their defaults.
static func validate_snapshot(snap: Dictionary) -> String:
	var tourism_problem := TourismSaveCodec.problem(snap)
	if tourism_problem != "": return tourism_problem
	if snap.is_empty():
		return ""
	for k in ["clock_day", "speed", "accumulator"]:
		if snap.has(k) and not _is_number(snap[k]):
			return "Snapshot field '%s' is not a number." % k
	if snap.has("budget_review_pending") and not _is_number(snap["budget_review_pending"]):
		return "Snapshot field 'budget_review_pending' is not a flag."
	for k in ["rng_seed", "rng_state"]:
		if snap.has(k) and typeof(snap[k]) not in [TYPE_STRING, TYPE_INT, TYPE_FLOAT]:
			return "Snapshot field '%s' is damaged." % k
	if snap.has("stats"):
		if typeof(snap["stats"]) != TYPE_DICTIONARY:
			return "Snapshot stats are damaged."
		var defaults := CityStats.new()
		var stats: Dictionary = snap["stats"]
		for p in defaults.get_property_list():
			if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE == 0 or not stats.has(p.name):
				continue
			if not CityStats.accepts(defaults.get(p.name), stats[p.name]):
				return "Snapshot stat '%s' is damaged." % p.name
		var problem := _stats_problem(stats, defaults)
		if problem != "": return problem
	if snap.has("systems"):
		if typeof(snap["systems"]) != TYPE_DICTIONARY:
			return "Snapshot systems are damaged."
		var systems: Dictionary = snap["systems"]
		var shapes := _shapes()
		for key in systems:
			if not shapes.has(String(key)):
				continue
			if typeof(systems[key]) != TYPE_DICTIONARY:
				return "Snapshot system '%s' is damaged." % key
			var problem := _shape_problem(shapes[String(key)], systems[key], String(key))
			if problem != "":
				return problem
			problem = _nested_system_problem(String(key), systems[key])
			if problem != "":
				return problem
	return ""


## These stats tables and fixed-size vectors are read directly by reports and
## scheduled systems after restoration, so a container check alone is not enough.
static func _stats_problem(saved: Dictionary, defaults: CityStats) -> String:
	for field in ["cohorts", "sector_taxes", "sector_shares", "neighbor_populations"]:
		if saved.has(field) and saved[field].size() != defaults.get(field).size():
			return "Snapshot stat '%s' has the wrong number of entries." % field
	for field in ["funding", "ledger", "last_year_ledger", "ordinances",
		"rewards_offered", "rewards_built", "inventions"]:
		var problem := _number_map_problem(saved.get(field, {}), "stats." + field)
		if problem != "": return problem
	var history: Dictionary = saved.get("history", {})
	for field: Variant in history:
		var problem := _shape_problem({"samples": [0]}, {"samples": history[field]}, "stats.history")
		if problem != "": return problem
	return _shape_problem({
		"bonds": [{"principal": 0, "rate": 0, "age": 0, "issued_year": 0}],
		"newspaper_archive": [{"date": "", "year": 0, "month": 0, "day": 0, "extra": false,
			"stories": [{"kind": "", "headline": "", "body": "", "priority": 0, "filler": false}]}],
	}, saved, "stats")


static func _shapes() -> Dictionary:
	if _system_shapes.is_empty():
		for path in Simulation.SYSTEM_SCRIPTS:
			if not ResourceLoader.exists(path):
				continue
			var system: SimSystem = (ResourceLoader.load(path) as Script).new()
			_system_shapes[String(system.key)] = system.save()
		# Fresh systems have empty collections; conditional economy fields do
		# not appear until the player shifts the sector tax spread.
		_system_shapes.population.complaints = [{"key": "", "name": "", "votes": 0}]
		_system_shapes.newspaper.queue = [{"kind": "", "args": {}, "priority": 0, "born_day": 0, "seq": 0}]
		_system_shapes.rewards.military.sites = [[0, 0, 0, 0]]
		_system_shapes.economy["sector_base"] = [0]
		_system_shapes.economy["sector_offset"] = 0
		# Neighbor names are text; older saves hold legacy pool indices.
		_system_shapes.neighbors.names = []
		for pair in [["economy", "announced"], ["disasters", "advice"],
			["rewards", "seen_standing"], ["ports", "opened"], ["statistics", "status_lines"]]:
			_system_shapes[pair[0]][pair[1]] = [""]
	return _system_shapes


static func _is_number(v: Variant) -> bool:
	return typeof(v) in [TYPE_INT, TYPE_FLOAT, TYPE_BOOL]


## A finite number that int() can convert; JSON reads every number as a float.
static func _is_whole(v: Variant) -> bool:
	return typeof(v) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(v))


## Why document fields cannot be converted, or "": `texts` must hold text and
## `numbers` finite numbers when present. Absent fields take their defaults.
static func _field_problem(doc: Dictionary, texts: Array, numbers: Array) -> String:
	for field: String in texts:
		if doc.has(field) and typeof(doc[field]) != TYPE_STRING:
			return "Save field '%s' is not text." % field
	for field: String in numbers:
		if doc.has(field) and not _is_whole(doc[field]):
			return "Save field '%s' is not a number." % field
	return ""


static func _is_list(v: Variant) -> bool:
	return typeof(v) == TYPE_ARRAY or (typeof(v) >= TYPE_PACKED_BYTE_ARRAY and typeof(v) <= TYPE_PACKED_VECTOR4_ARRAY)


## A saved value against the value a fresh system saves for the same field.
static func _shape_problem(expected: Dictionary, saved: Dictionary, where: String) -> String:
	for field in expected:
		if not saved.has(field):
			continue
		var want: Variant = expected[field]
		var got: Variant = saved[field]
		var name := "%s.%s" % [where, field]
		if _is_number(want):
			if not _is_number(got):
				return "Snapshot field '%s' is not a number." % name
		elif typeof(want) == TYPE_DICTIONARY:
			if typeof(got) != TYPE_DICTIONARY:
				return "Snapshot field '%s' is not a table." % name
			var problem := _shape_problem(want, got, name)
			if problem != "": return problem
		elif typeof(want) in [TYPE_STRING, TYPE_STRING_NAME]:
			if typeof(got) not in [TYPE_STRING, TYPE_STRING_NAME]:
				return "Snapshot field '%s' is not text." % name
		elif _is_list(want):
			if typeof(got) != TYPE_ARRAY:
				return "Snapshot field '%s' is not a list." % name
			# Lists of records (one table per entry) must hold tables.
			var records: bool = want.size() > 0
			for item in want:
				records = records and typeof(item) == TYPE_DICTIONARY
			if records:
				for item in got:
					if typeof(item) != TYPE_DICTIONARY:
						return "Snapshot field '%s' holds a damaged entry." % name
					var problem := _shape_problem(want[0], item, name)
					if problem != "": return problem
			elif want.size() > 0 and _is_number(want[0]):
				for item in got:
					if not _is_number(item):
						return "Snapshot field '%s' holds a damaged number." % name
			elif want.size() > 0 and typeof(want[0]) in [TYPE_STRING, TYPE_STRING_NAME]:
				for item in got:
					if typeof(item) not in [TYPE_STRING, TYPE_STRING_NAME]:
						return "Snapshot field '%s' holds damaged text." % name
			elif want.size() > 0 and _is_list(want[0]):
				for item in got:
					var problem := _shape_problem({"entry": want[0]}, {"entry": item}, name)
					if problem != "": return problem
	return ""


## Empty fresh-system collections cannot describe the records their loaders
## consume. Check those wire shapes here before the host releases its current
## city. Missing fields still take each loader's legacy defaults.
static func _nested_system_problem(key: String, saved: Dictionary) -> String:
	if key == "water": return WaterSystem.reporting_problem(saved)
	if key == "newspaper":
		for story: Dictionary in saved.get("queue", []):
			var problem := _news_args_problem(String(story.get("kind", "generic")), story.get("args", {}))
			if problem != "": return problem
	if key == "budget":
		return _number_map_problem(saved.get("carry", {}), "budget.carry")
	if key == "rewards":
		return _record_map_problem(saved.get("arcologies", {}), {
			"residents": 0, "capacity": 0, "built_year": 0, "condition": 0,
		}, "rewards.arcologies")
	if key == "services":
		return _record_map_problem(saved.get("prisons", {}), {
			"inmates": 0, "guards": 0, "capacity": 0, "utilization": 0,
			"escapes": 0, "powered": false,
		}, "services.prisons")
	if key == "disasters":
		for field in ["fires", "riots", "hot", "flood"]:
			var problem := _number_map_problem(saved.get(field, {}), "disasters." + field)
			if problem != "": return problem
		var active: Dictionary = saved.get("active", {})
		if not active.is_empty():
			var problem := _record_problem(active, {
				"kind": "", "x": 0, "y": 0, "remaining": 0, "wrecked": 0, "burned": 0, "flooded": 0,
				"quake_severity": 0, "quake_elapsed": 0.0,
			}, "disasters.active", ["kind", "x", "y", "remaining", "wrecked", "burned"])
			if problem != "": return problem
			if active.has("quake_severity") or active.has("quake_elapsed"):
				if active.kind != "earthquake" or not _is_whole(active.get("quake_severity")) \
						or not _is_whole(active.get("quake_elapsed")):
					return "Snapshot earthquake timing is invalid."
				var severity := int(active.quake_severity)
				var elapsed := float(active.quake_elapsed)
				if severity < 1 or severity > DisasterParams.EARTHQUAKE_PULSES.size() \
						or severity != active.quake_severity or elapsed < 0.0 \
						or elapsed > DisasterParams.earthquake_duration(severity) + 0.000001:
					return "Snapshot earthquake timing is invalid."
		var fire_recap: Dictionary = saved.get("fire_recap", {})
		if not fire_recap.is_empty():
			var problem := _record_problem(fire_recap, {"kind": "", "x": 0, "y": 0, "wrecked": 0},
				"disasters.fire_recap", ["kind", "x", "y"])
			if problem != "": return problem
		for entity: Variant in saved.get("entities", []):
			var problem := _record_problem(entity, {
				"kind": "", "x": 0, "y": 0, "frame": 0, "heading": 0,
				"tx": 0, "ty": 0, "arrived": false, "leaving": false, "leave_days": 0,
			}, "disasters.entities", ["kind", "x", "y", "frame", "heading"])
			if problem != "": return problem
			if entity.kind in ["monster", "hurricane", "plane"]:
				for field in ["tx", "ty"]:
					if not entity.has(field): return "Snapshot disaster entity has no target."
			if entity.kind == "monster" and not entity.has("arrived"):
				return "Snapshot monster entity has no arrival flag."
		for crew: Variant in saved.get("crews", []):
			var problem := _record_problem(crew, {"kind": "", "x": 0, "y": 0, "day": 0},
				"disasters.crews", ["kind", "x", "y"])
			if problem != "": return problem
	if key == "ports":
		if saved.has("centre"):
			var problem := _point_problem(saved.centre, "ports.centre")
			if problem != "": return problem
		for vehicle: Variant in saved.get("vehicles", []):
			var problem := _record_problem(vehicle, {
				"kind": "", "x": 0, "y": 0, "heading": 0, "frame": 0,
				"altitude": 0, "phase": "", "days": 0, "index": 0,
			}, "ports.vehicles")
			if problem != "": return problem
			for field in ["target", "port"]:
				if vehicle.has(field):
					problem = _point_problem(vehicle[field], "ports.vehicles." + field)
					if problem != "": return problem
			if vehicle.has("route"):
				problem = _shape_problem({"route": [0]}, vehicle, "ports.vehicles")
				if problem != "": return problem
		var opened_tiles: Dictionary = saved.get("opened_tiles", {})
		for points: Variant in opened_tiles.values():
			if not points is Array: return "Snapshot port tiles are not a list."
			for point: Variant in points:
				var problem := _point_problem(point, "ports.opened_tiles")
				if problem != "": return problem
	return ""


## NewsStories consumes only these known scalar/place arguments. Other story
## payload remains open-ended; numeric strings and string tile keys retain their
## existing conversion, and omitted arguments still use ordinary story defaults.
static func _news_args_problem(kind: String, args: Dictionary) -> String:
	for field: String in NewsStories.COUNT_KEYS:
		if args.has(field) and typeof(args[field]) not in [TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME]:
			return "Snapshot newspaper count '%s' is damaged." % field
	if args.has("need") and typeof(args.need) not in [TYPE_STRING, TYPE_STRING_NAME]:
		return "Snapshot newspaper need is damaged."
	if kind in ["disaster_started", "disaster_ended"] and args.has("kind") and typeof(args.kind) not in [TYPE_STRING, TYPE_STRING_NAME]:
		return "Snapshot newspaper disaster kind is damaged."
	if kind == "disaster_ended":
		for field in ["wrecked", "flooded"]:
			if args.has(field) and not _is_whole(args[field]):
				return "Snapshot newspaper disaster count '%s' is damaged." % field
	if args.has("x") and args.has("y"):
		for field in ["x", "y"]:
			if not _news_coordinate(args[field]): return "Snapshot newspaper coordinate is damaged."
	for field: String in NewsStories.PLACE_KEYS:
		var point: Variant = args.get(field)
		if point is Array and point.size() == 2:
			for component: Variant in point:
				if not _news_coordinate(component): return "Snapshot newspaper location '%s' is damaged." % field
	return ""


static func _news_coordinate(value: Variant) -> bool:
	return _is_number(value) or typeof(value) == TYPE_STRING


static func _record_problem(value: Variant, shape: Dictionary, where: String, required: Array = []) -> String:
	if not value is Dictionary:
		return "Snapshot field '%s' holds a damaged entry." % where
	for field: String in required:
		if not value.has(field): return "Snapshot field '%s' has no '%s'." % [where, field]
	return _shape_problem(shape, value, where)


static func _number_map_problem(value: Dictionary, where: String) -> String:
	for item: Variant in value.values():
		if not _is_number(item): return "Snapshot field '%s' holds a damaged number." % where
	return ""


static func _record_map_problem(value: Dictionary, shape: Dictionary, where: String) -> String:
	for record: Variant in value.values():
		var problem := _record_problem(record, shape, where)
		if problem != "": return problem
	return ""


static func _point_problem(value: Variant, where: String) -> String:
	if not value is Array or value.size() != 2:
		return "Snapshot field '%s' is not a tile point." % where
	for component: Variant in value:
		if not _is_number(component):
			return "Snapshot field '%s' holds a damaged coordinate." % where
	return ""


## Saves in a directory, newest first: [{path, name, date_text, population,
## year, day, funds, stage}]. No city layer decoding is needed for the headers.
static func list_saves(dir: String = default_dir()) -> Array[Dictionary]:
	return list_library(dir).filter(func(row: Dictionary) -> bool: return not row.get("damaged", false))


static func list_unreadable(dir: String = default_dir()) -> Array[Dictionary]:
	return list_library(dir).filter(func(row: Dictionary) -> bool: return row.get("damaged", false))


## Read each document once and keep unreadable and newer files manageable.
static func list_library(dir: String = default_dir()) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	recover_interrupted_saves(dir)
	var d := DirAccess.open(dir)
	if d == null: return out
	d.list_dir_begin()
	var entry := d.get_next()
	while entry != "":
		if not d.current_is_dir() and entry.get_extension().to_lower() == EXTENSION:
			var row := read_library_row(dir.path_join(entry))
			if not row.get("damaged", false) or not entry.begins_with("."):
				out.append(row)
		entry = d.get_next()
	d.list_dir_end()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["saved_at"]) > int(b["saved_at"]))
	return out


## Header of one readable save. Always check the current file contents.
static func read_header(path: String) -> Dictionary:
	var row := read_library_row(path)
	return {} if row.get("damaged", false) else row


static func read_library_row(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_forget_header(path)
		return _unreadable_row(path, FileAccess.get_modified_time(path))
	if file.get_length() > MAX_DOCUMENT_BYTES:
		file.close()
		_forget_header(path)
		return _unreadable_row(path, FileAccess.get_modified_time(path))
	var text := file.get_as_text()
	file.close()
	var modified_time := FileAccess.get_modified_time(path)
	var cached: Dictionary = _header_cache.get(path,{})
	if not cached.is_empty() and cached.text == text and int(cached.modified_time) == modified_time:
		# Dictionary insertion order supplies a bounded least-recently-used queue.
		_header_cache.erase(path)
		_header_cache[path] = cached
		return (cached.header as Dictionary).duplicate(true)
	_forget_header(path)
	var parsed: Variant = _parse_json(text)
	var result := _library_header(path, modified_time, parsed)
	_remember_header(path, text, modified_time, result)
	return result


static func _unreadable_row(path: String, modified_time: int, newer: bool = false) -> Dictionary:
	return {"path": path, "name": path.get_file().get_basename(), "damaged": true, "newer": newer,
		"saved_at": modified_time, "date_text": Time.get_datetime_string_from_unix_time(modified_time, true) + " UTC"}


static func _library_header(path: String, modified_time: int, parsed: Variant) -> Dictionary:
	if not parsed is Dictionary or not parsed.get("format", "") is String or parsed.get("format", "") != FORMAT:
		return _unreadable_row(path, modified_time)
	var doc: Dictionary = parsed
	var version: Variant = doc.get("version", 0)
	if _is_whole(version) and int(version) > VERSION:
		return _unreadable_row(path, modified_time, true)
	var header: Variant = doc.get("header", {})
	var fields := ["saved_at", "population", "year", "day", "funds"]
	if not header is Dictionary or _field_problem(header, ["name", "stage"], fields) != "":
		return _unreadable_row(path, modified_time, saved_by_newer_version(doc))
	var h: Dictionary = header
	for field: String in fields:
		if h.has(field) and absf(float(h[field])) > HEADER_NUMBER_LIMIT:
			return _unreadable_row(path, modified_time, saved_by_newer_version(doc))
	if float(h.get("saved_at", 0)) < 0.0 or float(h.get("saved_at", 0)) > HEADER_SAVED_AT_LIMIT or float(h.get("population", 0)) < 0.0:
		return _unreadable_row(path, modified_time, saved_by_newer_version(doc))
	var saved_at := int(h.get("saved_at", modified_time))
	var result := {
		"path": path,
		"mayor": ViewPreferences.mayor_credit(h.get("mayor", "")),
		"name": String(h.get("name", path.get_file().get_basename())),
		"date_text": Time.get_datetime_string_from_unix_time(saved_at, true) + " UTC",
		"population": int(h.get("population", 0)),
		"year": int(h.get("year", 0)),
		"day": int(h.get("day", 0)),
		"funds": int(h.get("funds", 0)),
		"stage": STAGE_EDITING if String(h.get("stage", STAGE_PLAY)) == STAGE_EDITING else STAGE_PLAY,
		"saved_at": saved_at,
	}

	var snapshot: Variant = doc.get("snapshot", {})
	var city_doc: Variant = doc.get("city", {})
	var facilities: Variant = city_doc.get("facilities", {}) if city_doc is Dictionary else {}
	var counts := TourismSaveCodec.header_counts(snapshot if snapshot is Dictionary else {}, facilities if facilities is Dictionary else {})
	if counts.count_schema == 0:
		# A new explicit header is usable even when a lightweight document has
		# no snapshot. Old combined counts remain visibly identified as legacy.
		if _is_whole(h.get("count_schema", 0)) and float(h.get("count_schema", 0)) == 1.0 and TourismState._integer(h.get("tourists"), 0, TourismState.MAX_INSTANCE):
			counts = {"population": result.population, "tourists": int(h.tourists), "count_schema": 1}
		else:
			counts.population = result.population
	result.merge(counts, true)
	return result


static func _forget_header(path: String) -> void:
	if not _header_cache.has(path): return
	_header_cache_bytes -= int(_header_cache[path].bytes)
	_header_cache.erase(path)


static func _remember_header(path: String, text: String, modified_time: int, header: Dictionary) -> void:
	# Godot strings hold 32-bit characters. Include header/path string storage
	# and conservative entry overhead, so large documents cannot fill the cache.
	var bytes := 1024 + (text.length()+path.length())*4
	for value: Variant in header.values():
		if value is String: bytes += value.length()*4
	if bytes > HEADER_CACHE_BYTES: return
	while _header_cache.size() >= HEADER_CACHE_LIMIT or _header_cache_bytes+bytes > HEADER_CACHE_BYTES:
		_forget_header(String(_header_cache.keys()[0]))
	_header_cache[path] = {"text":text,"modified_time":modified_time,"header":header.duplicate(true),"bytes":bytes}
	_header_cache_bytes += bytes


# ── City encoding ────────────────────────────────────────────────────────

static func _header(city: City, snap: Dictionary, stage: String = STAGE_PLAY) -> Dictionary:
	var counts := TourismSaveCodec.header_counts(snap, city.facilities)
	if stage == STAGE_EDITING:
		counts = {"population": 0, "tourists": 0, "count_schema": 1}
	return {
		"name": city.name,
		"mayor": city.mayor,
		"year": city.current_year(),
		"day": city.day,
		"population": counts.population,
		"tourists": counts.tourists,
		"count_schema": counts.count_schema,
		"funds": city.funds,
		"stage": stage,
		"saved_at": int(Time.get_unix_time_from_system()),
		"app_version": app_version(),
	}


## The JSON-safe city document. Without `with_layers` it leaves out the map
## layers and the terrain vertices, and without `with_street_naming` the street
## naming block (checking it is the costly part); every other field stays.
static func encode_city(city: City, with_layers: bool = true, with_street_naming: bool = true) -> Dictionary:
	var layers := {} if not with_layers else {
		"terrain": encode_bytes(city.terrain.data),
		"altitude": encode_bytes(city.altitude.to_bytes()),
		"building": encode_bytes(city.building.to_bytes()),
		"zone": encode_bytes(city.zone.data),
		"flags": encode_bytes(city.flags.data),
		"underground": encode_bytes(city.underground.data),
		"traffic": encode_bytes(city.traffic.data),
		"pollution": encode_bytes(city.pollution.data),
		"land_value": encode_bytes(city.land_value.data),
		"crime": encode_bytes(city.crime.data),
		"police": encode_bytes(city.police.data),
		"fire_cover": encode_bytes(city.fire_cover.data),
		"density": encode_bytes(city.density.data),
		"growth": encode_bytes(city.growth.data),
	}
	var facilities := {}
	for anchor in city.facilities:
		var record: Dictionary = city.facilities[anchor]
		facilities[SimSystem.tile_key(anchor)] = _json_safe(record)
	var signs := {}
	for tile in city.signs:
		signs[SimSystem.tile_key(tile)] = String(city.signs[tile])
	var doc := {
		"name": city.name,
		"mayor": city.mayor,
		"founded_year": city.founded_year,
		"day": city.day,
		"funds": city.funds,
		"difficulty": city.difficulty,
		"rotation": city.rotation,
		"sea_level": city.sea_level,
		"status": city.status,
		"layers": layers,
		"facilities": facilities,
		"signs": signs,
		"street_naming": _encode_street_naming(city.street_naming) if with_street_naming else {},
		"agricultural_parcels": city.agricultural_parcels.to_dict(),
	}
	var origin := RealWorldManifest.sanitize_origin(city.terrain_origin)
	if not origin.is_empty(): doc["terrain_origin"] = origin
	# Optional; automatic vegetation zones are not written.
	var vegetation := VegetationZones.sanitize(city.vegetation)
	if not vegetation.is_empty(): doc["vegetation"] = vegetation
	# Optional; saves without imported cities have no such links.
	var power_links := {}
	for index: int in city.imported_power_links.keys():
		var signature: Vector2i = city.imported_power_links[index]
		if signature == Vector2i(city.building.data[index], city.zone.data[index] & Zones.KIND_MASK):
			power_links[str(index)] = [signature.x, signature.y]
	if not power_links.is_empty(): doc["imported_power_links"] = power_links
	if not with_street_naming:
		doc.erase("street_naming")
	if not with_layers:
		doc.erase("layers")
		if city.terrain_surface == null: doc["terrain_model"] = TERRAIN_PER_TILE
	elif city.terrain_surface != null:
		doc["terrain_vertices"] = encode_bytes(city.terrain_surface.vertices)
	else:
		doc["terrain_model"] = TERRAIN_PER_TILE
	return doc


## Rebuild a City from its document. Returns {city, error, topology}; `city`
## is null when the document is incomplete or damaged.
static func decode_city(doc: Dictionary, version: int = VERSION) -> Dictionary:
	var decoded := _decode_city_layers(doc, version)
	if decoded.city == null: return decoded
	var topology := StreetTopology.new()
	topology.rebuild(decoded.city)
	return _reconcile_decoded_city(decoded.city, topology)


static func _decode_city_layers(doc: Dictionary, version: int) -> Dictionary:
	if not doc.has("street_naming"):
		return {"city": null, "error": "Save has no street naming metadata."}
	var decoded_naming := _decode_street_naming(doc.street_naming)
	if not decoded_naming.ok:
		return {"city": null, "error": decoded_naming.error}
	if doc.has("terrain_model"):
		var model: Variant = doc["terrain_model"]
		if typeof(model) != TYPE_STRING or model != TERRAIN_PER_TILE:
			return {"city": null, "error": "Save has an unsupported terrain model."}
		if doc.has("terrain_vertices"):
			return {"city": null, "error": "Save has conflicting terrain ownership."}
	elif not doc.has("terrain_vertices"):
		return {"city": null, "error": "Save has no terrain."}
	var problem := _field_problem(doc, ["name", "mayor", "terrain_vertices"], CITY_NUMBERS)
	if problem != "":
		return {"city": null, "error": problem}
	var city := City.new()
	city.terrain_origin = RealWorldManifest.sanitize_origin(doc.get("terrain_origin"))
	city.vegetation = VegetationZones.sanitize(doc.get("vegetation"))
	for field: String in CITY_SCALARS:
		_assign_scalar(city, field, doc.get(field, CITY_SCALARS[field]))
	var layers: Variant = doc.get("layers", {})
	if typeof(layers) != TYPE_DICTIONARY:
		return {"city": null, "error": "Save has no layers."}
	var grids := {
		"terrain": city.terrain, "building": city.building, "zone": city.zone,
		"flags": city.flags, "underground": city.underground,
		"traffic": city.traffic, "pollution": city.pollution,
		"land_value": city.land_value, "crime": city.crime,
		"police": city.police, "fire_cover": city.fire_cover,
		"density": city.density, "growth": city.growth,
	}
	for layer_name in LAYER_SIZES:
		if not layers.has(layer_name):
			continue
		var expected_size := int(LAYER_SIZES[layer_name])
		if layer_name == "building" and version == 1:
			expected_size /= 2
		if typeof(layers[layer_name]) != TYPE_STRING:
			return {"city": null, "error": "Layer '%s' is damaged." % layer_name}
		var bytes := decode_bytes(String(layers[layer_name]), expected_size)
		if bytes.size() != expected_size:
			return {"city": null, "error": "Layer '%s' is damaged." % layer_name}
		if layer_name == "building":
			if version == 1:
				city.building.data = PackedInt32Array(Array(bytes))
			else:
				city.building.from_bytes(bytes)
			for code in city.building.data:
				if code >= Buildings.COUNT:
					return {"city": null, "error": "Building layer contains an unknown building."}
		elif layer_name == "altitude":
			city.altitude.from_bytes(bytes)
		else:
			var grid: Grid8 = grids[layer_name]
			grid.data = bytes
		city.restored_layers[layer_name] = true
	# A tunnel that lost a portal in an earlier version left its bore marked.
	city.clear_orphan_tunnels()
	var power_links := _decode_power_links(doc.get("imported_power_links", {}), city)
	if power_links.error != "":
		return {"city": null, "error": power_links.error}
	city.imported_power_links = power_links.links
	var facilities := _decode_facilities(doc.get("facilities", {}))
	if facilities.error != "":
		return {"city": null, "error": facilities.error}
	city.facilities = facilities.facilities
	city.signs = _decode_signs(doc.get("signs", {}))
	if doc.has("terrain_vertices"):
		var verts := decode_bytes(String(doc["terrain_vertices"]), VERTEX_BYTES)
		if verts.size() != VERTEX_BYTES:
			return {"city": null, "error": "Save has damaged terrain vertices."}
		city.terrain_surface = TerrainSurface.from_city(city, verts)
	var parcels := AgriculturalParcels.decode(doc.get("agricultural_parcels"),city)
	if not parcels.ok: return {"city":null,"error":parcels.error}
	city.agricultural_parcels = parcels.store
	city.street_naming = decoded_naming.metadata
	return {"city": city, "error": ""}


static func _reconcile_decoded_city(city: City, topology: StreetTopology) -> Dictionary:
	# Drop memberships and station names that no longer match the loaded
	# streets. The host installs the station allocator before it binds or
	# draws the city.
	var reconciled := StreetNamingService.new().bind_city(city, topology)
	if not reconciled.ok:
		return {"city": null, "error": "Invalid street naming metadata: " + reconciled.error}
	return {"city": city, "error": "", "topology": topology}


## City scalar fields and the value each takes when a document omits it.
const CITY_SCALARS := {"name": "New City", "mayor": "Mayor", "founded_year": 1900, "day": 0, "funds": 0,
	"difficulty": City.Difficulty.EASY, "rotation": 0, "sea_level": -1, "status": 0}
const CITY_NUMBERS := ["founded_year", "day", "funds", "difficulty", "rotation", "sea_level", "status"]
## Optional city document fields, absent when they hold nothing.
const CITY_OPTIONAL := ["terrain_origin", "vegetation", "imported_power_links", "terrain_model"]


static func _assign_scalar(city: City, field: String, value: Variant) -> void:
	match field:
		"name": city.name = String(value)
		"mayor": city.mayor = String(value)
		"founded_year": city.founded_year = int(value)
		"day": city.day = int(value)
		"funds": city.funds = int(value)
		"difficulty": city.difficulty = clampi(int(value), City.Difficulty.EASY, City.Difficulty.HARD)
		"rotation": city.rotation = int(value) & 3
		"sea_level": city.sea_level = int(value)
		"status": city.status = int(value)


## {links, error}: imported power links checked against the city's building
## and zone layers, which must already be in place.
static func _decode_power_links(value: Variant, city: City) -> Dictionary:
	var links := {}
	if typeof(value) != TYPE_DICTIONARY:
		return {"links": links, "error": "Save has invalid imported power links."}
	for key: Variant in value:
		var entry: Variant = value[key]
		if not String(key).is_valid_int() or typeof(entry) != TYPE_ARRAY or entry.size() != 2:
			return {"links": links, "error": "Save has invalid imported power links."}
		var index := int(key)
		if index < 0 or index >= City.WIDTH * City.HEIGHT:
			return {"links": links, "error": "Save has invalid imported power link position."}
		for component_index in 2:
			var component: Variant = entry[component_index]
			var maximum := Buildings.COUNT - 1 if component_index == 0 else 255
			if typeof(component) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(component)) or float(component) != floorf(float(component)) or component < 0 or component > maximum:
				return {"links": links, "error": "Save has invalid imported power link signature."}
		var signature := Vector2i(int(entry[0]), int(entry[1]))
		if signature == Vector2i(city.building.data[index], city.zone.data[index] & Zones.KIND_MASK):
			links[index] = signature
	return {"links": links, "error": ""}


## {facilities, error}: facility records keyed by anchor tile.
static func _decode_facilities(value: Variant) -> Dictionary:
	var out := {}
	if typeof(value) != TYPE_DICTIONARY:
		return {"facilities": out, "error": ""}
	for k in value:
		var anchor := SimSystem.parse_tile_key(String(k))
		if anchor.x < 0 or typeof(value[k]) != TYPE_DICTIONARY:
			continue
		var record: Dictionary = value[k]
		var restored := {}
		for field in record:
			var item: Variant = record[field]
			# Identity must be validated before the generic legacy integer
			# normalization below; near-integers cannot become valid tokens.
			if String(field) == "tourism_instance" and not TourismState._integer(item, 1, TourismState.MAX_INSTANCE - 1):
				return {"facilities": {}, "error": "Invalid facility tourism identity."}
			if String(field) == "key":
				if typeof(item) != TYPE_STRING:
					return {"facilities": {}, "error": "Invalid facility kind."}
				restored["key"] = StringName(String(item))
			elif typeof(item) == TYPE_FLOAT and is_equal_approx(item, floorf(item)):
				restored[String(field)] = int(item)
			else:
				restored[String(field)] = item
		out[anchor] = restored
	return {"facilities": out, "error": ""}


static func _decode_signs(value: Variant) -> Dictionary:
	var out := {}
	if typeof(value) == TYPE_DICTIONARY:
		for k in value:
			var tile := SimSystem.parse_tile_key(String(k))
			if tile.x >= 0 and typeof(value[k]) == TYPE_STRING:
				out[tile] = String(value[k])
	return out


## Apply some of a city document's fields (as `encode_city` writes them, after a
## JSON round trip) to a city whose layers already hold the matching state. A
## null value stands for an optional field the document no longer carries. The
## layers themselves and the terrain vertices are not fields. Returns "" or why
## the fields were refused; a refused field leaves the city's own value.
static func apply_city_fields(city: City, fields: Dictionary) -> String:
	var scalars := {}
	for field: String in CITY_SCALARS:
		if fields.has(field): scalars[field] = fields[field]
	var problem := _field_problem(scalars, ["name", "mayor"], CITY_NUMBERS)
	if problem != "":
		return problem
	for field: String in scalars:
		_assign_scalar(city, field, scalars[field])
	if fields.has("terrain_origin"):
		city.terrain_origin = RealWorldManifest.sanitize_origin(fields.terrain_origin)
	if fields.has("vegetation"):
		city.vegetation = VegetationZones.sanitize(fields.vegetation)
	if fields.has("facilities"):
		var facilities := _decode_facilities(fields.facilities)
		if facilities.error != "": return facilities.error
		city.facilities = facilities.facilities
	if fields.has("signs"):
		city.signs = _decode_signs(fields.signs)
	if fields.has("imported_power_links"):
		var links := _decode_power_links(fields.imported_power_links if fields.imported_power_links != null else {}, city)
		if links.error != "": return links.error
		city.imported_power_links = links.links
	if fields.has("agricultural_parcels"):
		var parcels := AgriculturalParcels.decode(fields.agricultural_parcels, city)
		if not parcels.ok: return String(parcels.error)
		city.agricultural_parcels = parcels.store
	if fields.has("street_naming"):
		var naming := _decode_street_naming(fields.street_naming)
		if not naming.ok: return String(naming.error)
		city.street_naming = naming.metadata
		# Reconcile against the city's streets exactly as loading does.
		var topology := StreetTopology.new()
		topology.rebuild(city)
		var reconciled := StreetNamingService.new().bind_city(city, topology)
		if not reconciled.ok: return "Invalid street naming metadata: " + String(reconciled.error)
	return ""


## Street IDs and automatic suffixes are written as decimal strings, because
## JSON numbers cannot hold the full int64 range. Street keys are decimal IDs,
## station keys are "x,y"; the schema field stays the number 1.
static func _encode_street_naming(metadata: Dictionary) -> Dictionary:
	var validated := StreetNamingCodec.validate(metadata)
	if not validated.ok:
		# encode_city has no error channel. Preserve invalid supplied data for
		# decode rejection; save() prevents it from reaching a committed file.
		return metadata.duplicate(true)
	var wire := {"schema": 1, "next_street_id": str(metadata.next_street_id), "streets": {}, "links": {}, "station_auto": {}}
	for id: int in metadata.streets:
		wire.streets[str(id)] = metadata.streets[id]
	for key: String in metadata.links:
		wire.links[key] = str(metadata.links[key])
	for anchor: Vector2i in metadata.station_auto:
		var record: Dictionary = metadata.station_auto[anchor]
		var sources: Array[String] = []
		for id: int in record.source_street_ids: sources.append(str(id))
		wire.station_auto[SimSystem.tile_key(anchor)] = {"source_street_ids": sources, "base_name": record.base_name, "suffix": str(record.suffix), "display_name": record.display_name}
	return wire


static func _naming_failure(message: String) -> Dictionary:
	return {"ok": false, "error": "Invalid street naming metadata: " + message, "metadata": {}}


## Never coerce a number, boolean, padded decimal, overflow or alternate spelling.
static func _naming_decimal(value: Variant, allow_zero: bool = false) -> Dictionary:
	if typeof(value) != TYPE_STRING or not value.is_valid_int():
		return {"ok": false, "value": 0}
	var number := int(value)
	return {"ok": str(number) == value and (number >= 0 if allow_zero else number > 0), "value": number}


static func _decode_street_naming(block: Variant) -> Dictionary:
	if typeof(block) != TYPE_DICTIONARY or block.size() != StreetNamingCodec.FIELDS.size():
		return _naming_failure("The block must contain exactly the schema fields.")
	for field: String in StreetNamingCodec.FIELDS:
		if not block.has(field): return _naming_failure("Missing schema field '%s'." % field)
	# JSON reads the number 1 back as a float, so accept either numeric type.
	if typeof(block.schema) not in [TYPE_INT, TYPE_FLOAT] or block.schema != 1:
		return _naming_failure("Unsupported street naming schema.")
	var next := _naming_decimal(block.next_street_id)
	if not next.ok: return _naming_failure("Invalid next street ID.")
	var metadata := StreetNamingCodec.empty_metadata()
	metadata.next_street_id = next.value
	for field: String in ["streets", "links", "station_auto"]:
		if typeof(block[field]) != TYPE_DICTIONARY: return _naming_failure("Invalid %s registry." % field)
	for key: Variant in block.streets:
		var id := _naming_decimal(key)
		if not id.ok: return _naming_failure("Invalid street ID.")
		metadata.streets[id.value] = block.streets[key]
	for key: Variant in block.links:
		var id := _naming_decimal(block.links[key])
		if not id.ok: return _naming_failure("Invalid street connection ID.")
		metadata.links[key] = id.value
	for key: Variant in block.station_auto:
		if typeof(key) != TYPE_STRING: return _naming_failure("Invalid station anchor.")
		var parts: PackedStringArray = key.split(",", true)
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return _naming_failure("Invalid station anchor.")
		var anchor := Vector2i(int(parts[0]), int(parts[1]))
		if not StreetNamingCodec.valid_anchor(anchor) or SimSystem.tile_key(anchor) != key:
			return _naming_failure("Invalid station anchor.")
		var record: Variant = block.station_auto[key]
		if typeof(record) != TYPE_DICTIONARY or record.size() != StreetNamingCodec.AUTO_FIELDS.size():
			return _naming_failure("Invalid automatic station record.")
		for field: String in StreetNamingCodec.AUTO_FIELDS:
			if not record.has(field): return _naming_failure("Invalid automatic station record.")
		if typeof(record.source_street_ids) != TYPE_ARRAY: return _naming_failure("Invalid automatic station sources.")
		var sources: Array = []
		for value: Variant in record.source_street_ids:
			var id := _naming_decimal(value)
			if not id.ok: return _naming_failure("Invalid automatic station source ID.")
			sources.append(id.value)
		var suffix := _naming_decimal(record.suffix, true)
		if not suffix.ok: return _naming_failure("Invalid automatic station suffix.")
		metadata.station_auto[anchor] = {"source_street_ids": sources, "base_name": record.base_name, "suffix": suffix.value, "display_name": record.display_name}
	var validated := StreetNamingCodec.validate(metadata)
	if not validated.ok: return _naming_failure(validated.error)
	return validated


# ── Byte helpers ─────────────────────────────────────────────────────────

static func encode_bytes(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_DEFLATE))


static func decode_bytes(text: String, expected_size: int) -> PackedByteArray:
	var packed := Marshalls.base64_to_raw(text)
	if packed.is_empty():
		return PackedByteArray()
	return packed.decompress(expected_size, FileAccess.COMPRESSION_DEFLATE)


## Turn a record into plain JSON types: StringNames become Strings and
## Vector2i values become [x, y] arrays.
static func _json_safe(value: Variant) -> Variant:
	match typeof(value):
		TYPE_DICTIONARY:
			var out := {}
			for k in value:
				out[String(k)] = _json_safe(value[k])
			return out
		TYPE_ARRAY:
			var arr := []
			for item in value:
				arr.append(_json_safe(item))
			return arr
		TYPE_STRING_NAME:
			return String(value)
		TYPE_VECTOR2I:
			return [value.x, value.y]
		_:
			return value


static func _parcel_references_valid(snapshot: Dictionary, city: City) -> bool:
	var systems: Variant = snapshot.get("systems",{})
	if typeof(systems) != TYPE_DICTIONARY: return true
	var ag: Variant = systems.get("agriculture",{})
	if typeof(ag) != TYPE_DICTIONARY: return true
	if ag.get("migration_error",OK) != OK: return false
	if not ag.has("schema"): return true
	if not AgriculturalParcels._integer(ag.schema,2,2): return false
	var ids: Variant = ag.get("parcel_ids")
	if typeof(ids) != TYPE_ARRAY or ids.size() > City.WIDTH*City.HEIGHT: return false
	var seen := {}
	for id in ids:
		if not AgriculturalParcels._integer(id,1,AgriculturalParcels.MAX_ID) or seen.has(int(id)) or city.agricultural_parcels.record(int(id)).is_empty(): return false
		seen[int(id)] = true
	return seen.size() == city.agricultural_parcels.records().size()


## Accept historical absent/malformed snapshots only as this boundary already
## permits; load's shared shape validator rejects malformed play snapshots first.
static func _parcel_migration_valid(snapshot: Dictionary, city: City) -> bool:
	var systems: Variant = snapshot.get("systems",{})
	var data: Variant = systems.get("agriculture",{}) if typeof(systems) == TYPE_DICTIONARY else {}
	if typeof(data) != TYPE_DICTIONARY: data = {}
	return AgricultureSystem.validate_legacy_migration(city,data) == OK
