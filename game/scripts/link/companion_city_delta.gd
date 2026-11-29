# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## City changes between the Build device and a VR headset.
##
## Both ends keep a mirror of what the host last sent: each map layer as raw
## bytes, and every other field of the city document as its JSON text. The
## host compares the live city with its mirror and sends the changed byte runs
## and fields; the headset patches its mirror and installs the result in its
## City the way a save is loaded, so the headset ends up with exactly the city
## a fresh full send would give it.
class_name CompanionCityDelta
extends RefCounted

## One-byte-per-cell layers.
const GRID8_LAYERS: Array[String] = ["terrain", "zone", "flags", "underground", "traffic", "pollution",
	"land_value", "crime", "police", "fire_cover", "density", "growth"]
## Sixteen-bit layers, carried as their native 32-bit cells.
const GRID16_LAYERS: Array[String] = ["altitude", "building"]
## The shared-vertex terrain lattice, absent for per-tile terrain.
const VERTICES := "terrain_vertices"
## Changed runs are found and sent in blocks of this many bytes.
const CHUNK := 512
## Layers that change what is built or how the ground lies. The others are
## the simulation's own maps (traffic, pollution, land value and so on), which
## change every month and are never drawn as geometry.
const GEOMETRY_LAYERS: Array[String] = ["terrain", "zone", "flags", "underground", "altitude", "building", VERTICES]


## The city's layers as {name: PackedByteArray}, copied.
static func layers_of(city: City) -> Dictionary:
	var out := {}
	for layer: String in GRID8_LAYERS:
		out[layer] = _grid8(city, layer).data.duplicate()
	out["altitude"] = city.altitude.data.to_byte_array()
	out["building"] = city.building.data.to_byte_array()
	if city.terrain_surface != null:
		out[VERTICES] = (city.terrain_surface.vertices as PackedByteArray).duplicate()
	return out


## Every non-layer field of the city document, as {field: JSON text}. Street
## naming is encoded again only when it changed since the call that filled
## `cache`, which keeps a send cheap in a city with many named streets.
static func fields_of(city: City, cache: Dictionary = {}) -> Dictionary:
	var out := {}
	var doc := SaveFormat.encode_city(city, false, false)
	for field: String in doc:
		out[field] = JSON.stringify(doc[field], "", false)
	if not cache.has("naming") or cache.naming != city.street_naming:
		cache.naming = city.street_naming.duplicate(true)
		cache.naming_text = JSON.stringify(SaveFormat.encode_city(city, false).street_naming, "", false)
	out["street_naming"] = cache.naming_text
	return out


## The same fields read from a city document as `encode_city` writes it.
static func fields_of_document(city_doc: Dictionary) -> Dictionary:
	var out := {}
	for field: String in city_doc:
		if field == "layers" or field == VERTICES:
			continue
		out[field] = JSON.stringify(city_doc[field], "", false)
	return out


## The layers read from a city document as `encode_city` writes it, in the
## mirror's form. {} when a layer is missing or damaged.
static func layers_of_document(city_doc: Dictionary) -> Dictionary:
	var layers: Variant = city_doc.get("layers", {})
	if typeof(layers) != TYPE_DICTIONARY:
		return {}
	var out := {}
	for layer: String in GRID8_LAYERS + GRID16_LAYERS:
		var encoded: Variant = layers.get(layer, null)
		var size := int(SaveFormat.LAYER_SIZES[layer])
		if typeof(encoded) != TYPE_STRING:
			return {}
		var bytes := SaveFormat.decode_bytes(String(encoded), size)
		if bytes.size() != size:
			return {}
		if layer in GRID16_LAYERS:
			var cells := PackedInt32Array()
			cells.resize(size / 2)
			for i in cells.size():
				cells[i] = bytes[i * 2] | (bytes[i * 2 + 1] << 8)
			bytes = cells.to_byte_array()
		out[layer] = bytes
	if city_doc.has(VERTICES):
		var verts := SaveFormat.decode_bytes(String(city_doc[VERTICES]), SaveFormat.VERTEX_BYTES)
		if verts.size() != SaveFormat.VERTEX_BYTES:
			return {}
		out[VERTICES] = verts
	return out


## Byte size each mirrored layer must have.
static func layer_size(layer: String) -> int:
	if layer == VERTICES:
		return SaveFormat.VERTEX_BYTES
	if layer in GRID16_LAYERS:
		return City.WIDTH * City.HEIGHT * 4
	if layer in GRID8_LAYERS:
		return int(SaveFormat.LAYER_SIZES[layer])
	return -1


## The map cells a run of `length` changed bytes at `offset` in `layer`
## covers: the cells themselves on one row, or whole rows when the run spans
## several. A terrain vertex also touches the cells above and left of it.
static func run_rect(layer: String, offset: int, length: int) -> Rect2i:
	var per_cell := 4 if layer in GRID16_LAYERS else 1
	var width := TerrainSurface.VERTS_X if layer == VERTICES else City.WIDTH
	var first := offset / per_cell
	var last := (offset + maxi(length, 1) - 1) / per_cell
	var y0 := first / width
	var y1 := last / width
	var x0 := first % width if y0 == y1 else 0
	var x1 := last % width if y0 == y1 else width - 1
	if layer == VERTICES:
		x0 -= 1
		y0 -= 1
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1).intersection(Rect2i(0, 0, City.WIDTH, City.HEIGHT))


## {layer: runs or null}: what changed from `before` to `after`. Runs are
## [[offset, bytes], ...]; null means the layer is gone.
static func diff_layers(before: Dictionary, after: Dictionary) -> Dictionary:
	var out := {}
	for layer: String in after:
		var now: PackedByteArray = after[layer]
		if not before.has(layer) or (before[layer] as PackedByteArray).size() != now.size():
			out[layer] = [[0, now]]
			continue
		var was: PackedByteArray = before[layer]
		if was == now:
			continue
		var runs: Array = []
		var at := 0
		while at < now.size():
			var end := mini(at + CHUNK, now.size())
			var block := now.slice(at, end)
			if was.slice(at, end) != block:
				if not runs.is_empty() and int(runs[-1][0]) + (runs[-1][1] as PackedByteArray).size() == at:
					runs[-1][1] = (runs[-1][1] as PackedByteArray) + block
				else:
					runs.append([at, block])
			at = end
		out[layer] = runs
	for layer: String in before:
		if not after.has(layer):
			out[layer] = null
	return out


## {field: text or null}: fields that changed or are gone.
static func diff_fields(before: Dictionary, after: Dictionary) -> Dictionary:
	var out := {}
	for field: String in after:
		if String(before.get(field, "")) != String(after[field]):
			out[field] = after[field]
	for field: String in before:
		if not after.has(field):
			out[field] = null
	return out


## `mirror` with `runs` written into it, or an empty array when the runs do
## not fit a layer of `size` bytes. With no mirror, the runs must cover it all.
static func patch(mirror: PackedByteArray, runs: Variant, size: int) -> PackedByteArray:
	if typeof(runs) != TYPE_ARRAY or size <= 0:
		return PackedByteArray()
	var out := mirror
	if out.size() != size:
		out = PackedByteArray()
		out.resize(size)
		var covered := 0
		for run: Variant in runs:
			if typeof(run) == TYPE_ARRAY and (run as Array).size() == 2 and typeof(run[1]) == TYPE_PACKED_BYTE_ARRAY:
				covered += (run[1] as PackedByteArray).size()
		if covered != size:
			return PackedByteArray()
	for run: Variant in runs:
		if typeof(run) != TYPE_ARRAY or (run as Array).size() != 2:
			return PackedByteArray()
		if typeof(run[0]) != TYPE_INT or typeof(run[1]) != TYPE_PACKED_BYTE_ARRAY:
			return PackedByteArray()
		var offset := int(run[0])
		var bytes: PackedByteArray = run[1]
		if offset < 0 or bytes.is_empty() or offset + bytes.size() > size:
			return PackedByteArray()
		out = out.slice(0, offset) + bytes + out.slice(offset + bytes.size())
	return out


## Install mirrored layers in `city`: "" or why one was refused, in which case
## the city keeps its own copy of that layer and every later one.
static func install_layers(city: City, mirror: Dictionary, names: Array) -> String:
	for layer: String in names:
		if layer == VERTICES:
			continue
		if not mirror.has(layer):
			return "Layer '%s' is missing." % layer
		var bytes: PackedByteArray = mirror[layer]
		if bytes.size() != layer_size(layer):
			return "Layer '%s' has the wrong size." % layer
		if layer in GRID16_LAYERS:
			var cells := bytes.to_int32_array()
			for value in cells:
				if value < 0 or value > 0xFFFF or (layer == "building" and value >= Buildings.COUNT):
					return "Layer '%s' holds an unknown value." % layer
			if layer == "altitude": city.altitude.data = cells
			else: city.building.data = cells
		else:
			_grid8(city, layer).data = bytes.duplicate()
	# Loading unmarks bores that no longer join two portals; do the same.
	if "altitude" in names or "building" in names:
		city.clear_orphan_tunnels()
	var surface_inputs := VERTICES in names or "terrain" in names or "altitude" in names
	if mirror.has(VERTICES):
		if surface_inputs or city.terrain_surface == null:
			var verts: PackedByteArray = mirror[VERTICES]
			if verts.size() != SaveFormat.VERTEX_BYTES:
				return "The terrain lattice has the wrong size."
			city.terrain_surface = TerrainSurface.from_city(city, verts.duplicate())
	elif VERTICES in names:
		city.terrain_surface = null
	return ""


## Apply mirrored fields (JSON text, or null for a field that is gone) to
## `city`: "" or why they were refused.
static func install_fields(city: City, texts: Dictionary) -> String:
	var fields := {}
	for field: String in texts:
		var value: Variant = texts[field]
		if value == null:
			if field in SaveFormat.CITY_OPTIONAL:
				fields[field] = null
			continue
		if typeof(value) != TYPE_STRING:
			return "Field '%s' is damaged." % field
		var parsed: Variant = JSON.parse_string(String(value))
		if parsed == null and String(value) != "null":
			return "Field '%s' is damaged." % field
		fields[field] = parsed
	return SaveFormat.apply_city_fields(city, fields)


static func _grid8(city: City, layer: String) -> Grid8:
	match layer:
		"terrain": return city.terrain
		"zone": return city.zone
		"flags": return city.flags
		"underground": return city.underground
		"traffic": return city.traffic
		"pollution": return city.pollution
		"land_value": return city.land_value
		"crime": return city.crime
		"police": return city.police
		"fire_cover": return city.fire_cover
		"density": return city.density
		"growth": return city.growth
	return null
