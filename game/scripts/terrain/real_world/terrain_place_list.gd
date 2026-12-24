# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

class_name TerrainPlaceList
extends RefCounted
## The world's towns and cities, shipped with the game, for suggestions while
## the player types a place name. Nothing is sent anywhere. The data comes from
## GeoNames (CC BY 4.0); tools/build_place_index.py writes the file and
## describes its layout.

const PATH := "res://data/places.bin"
const CREDIT := "Towns and cities: GeoNames (CC BY 4.0)"
const MAGIC := "SCDDPLC1"
const MAX_PAYLOAD := 33554432
## Lines per entry of the block tables.
const BLOCK := 64
const LIMIT := 5
const MIN_CHARS := 2
## The highest Unicode letter, sorting after every other.
const LAST_LETTER := 1114111
## A place too small or too vague to have a population still gets a chance.
const BASE_POPULATION := 500.0
## Weights for text that starts a name and text that is all of it, by how the
## spelling names the place: its own name, a later word of it ("vegas"), or
## another spelling ("wien"), which counts mostly when typed in full.
const STARTS: Array[float] = [1.0,0.1,0.03]
const WHOLE: Array[float] = [10.0,1.0,0.3]
## Text that ends with a word of the place's own name ("san" for San Diego, not Sanaa).
const ENDS_WORD := 3.0
## A region given in full ("ca" for California, not Canada) outranks any population.
const EXACT_REGION := 1.0e7
## Words that select a country besides those in the file.
const COUNTRY_CODES := {"Puerto Rico":"pr"}

var _places := 0
var _key_count := 0
var _names: PackedByteArray
var _name_blocks: PackedInt32Array
var _keys: PackedByteArray
var _key_blocks: PackedInt32Array
var _owners: PackedInt32Array
var _latitudes: PackedInt32Array
var _longitudes: PackedInt32Array
var _populations: PackedInt32Array
var _regions: PackedInt32Array
var _region_lines: PackedStringArray
var _fold: Dictionary = {}
var _dropped := ""
var _spaced := ""

func size() -> int: return _places

func is_loaded() -> bool: return _places>0

## Read the list; false when the file is missing or damaged, in which case
## every search simply finds nothing.
func load_file(path: String = PATH) -> bool:
	_places=0
	if path.is_empty() or not FileAccess.file_exists(path): return false
	var packed := FileAccess.get_file_as_bytes(path)
	if packed.size()<16 or packed.slice(0,8).get_string_from_ascii()!=MAGIC: return false
	var unpacked := packed.decode_u32(8)
	if unpacked<4 or unpacked>MAX_PAYLOAD: return false
	var payload := packed.slice(12).decompress(unpacked,FileAccess.COMPRESSION_DEFLATE)
	if payload.size()!=unpacked: return false
	var header_size := payload.decode_u32(0)
	if header_size>unpacked-4: return false
	var header: Variant=TerrainMapConfig.parse_json(payload.slice(4,4+header_size).get_string_from_utf8())
	if not header is Dictionary or header.get("block")!=float(BLOCK) or not header.get("sections") is Dictionary: return false
	var body := 4+header_size
	var section := func(name: String) -> PackedByteArray:
		var place: Variant=header.sections.get(name)
		if not place is Array or place.size()!=2: return PackedByteArray()
		var start := body+int(place[0])
		return payload.slice(start,start+int(place[1]))
	_names=section.call("names")
	_name_blocks=section.call("name_blocks").to_int32_array()
	_keys=section.call("keys")
	_key_blocks=section.call("key_blocks").to_int32_array()
	_owners=section.call("owners").to_int32_array()
	_latitudes=section.call("latitudes").to_int32_array()
	_longitudes=section.call("longitudes").to_int32_array()
	_populations=section.call("populations").to_int32_array()
	_regions=section.call("regions").to_int32_array()
	_region_lines=section.call("region_lines").get_string_from_utf8().split("\n")
	for line in _region_lines.size():
		var code: String=COUNTRY_CODES.get(_region_lines[line].get_slice("\t",1),"")
		if not code.is_empty(): _region_lines[line]+=" "+code
	_fold=header.get("fold",{})
	_dropped=str(header.get("dropped",""))
	_spaced=str(header.get("spaced",""))
	_key_count=int(header.get("keys",0))
	var count := int(header.get("places",0))
	if count<=0 or _owners.size()!=_key_count or _names.is_empty() or _keys.is_empty(): return false
	for column: PackedInt32Array in [_latitudes,_longitudes,_populations,_regions]:
		if column.size()!=count: return false
	_places=count
	return true

## The spelling names and queries are compared in: lower case, without accents
## or punctuation. Matches fold() in tools/build_place_index.py.
func fold(text: String) -> String:
	var out := ""
	for letter in text:
		var lower := letter.to_lower()
		var code := lower.unicode_at(0)
		if letter=="İ": lower="i"
		if (code>=0x300 and code<=0x36F) or lower in _dropped: continue
		out+=" " if lower in _spaced or code<=32 else str(_fold.get(lower,lower))
	return " ".join(out.split(" ",false))

## Up to LIMIT places for the text typed so far, best first, in the same form
## as TerrainPlaceSearch results. "springfield il" and "paris, texas" narrow
## the name by region or country. Such a reading comes before longer names that
## merely start with the text: "san francisco ca" is not San Francisco Cajonos.
func search(text: String) -> Array:
	if not is_loaded(): return []
	var words := fold(text).split(" ",false)
	if " ".join(words).length()<MIN_CHARS: return []
	var ids: Array[int] = []
	var comma := text.find(",")
	var name_words := fold(text.left(comma)).split(" ",false).size() if comma>=0 else words.size()-1
	if name_words>0 and name_words<words.size():
		_collect(" ".join(words.slice(0,name_words)),words.slice(name_words),ids,comma<0)
	for count in range(words.size(),0,-1):
		if ids.size()>=LIMIT: break
		var context := words.slice(count)
		_collect(" ".join(words.slice(0,count)),context,ids)
	var results: Array = []
	var shown := {}
	for id in ids:
		var name := label(id)
		if shown.has(name) or results.size()>=LIMIT: continue
		shown[name]=true
		results.append({"name":name,"latitude":_latitudes[id]/1000.0,"longitude":_longitudes[id]/1000.0,"bounds":{}})
	return results

## Append the best places whose spelling starts with `key`; with context words
## the spelling must equal it and the region must match every word. `code_only`
## asks for the place's own name and a region code, so that text on its way to
## a longer name ("port mo" for Port Moresby) is not taken for one.
func _collect(key: String,context: PackedStringArray,ids: Array[int],code_only: bool = false) -> void:
	var first := _lower_bound(key)
	var whole := first
	while whole<_key_count and _line(_keys,_key_blocks,whole)==key: whole+=1
	var last := whole if not context.is_empty() else _lower_bound(key+char(LAST_LETTER))
	var word_end := whole if not context.is_empty() else _lower_bound(key+"!")
	var regions := {}
	var scores := {}
	# More than LIMIT, so places sharing one label do not shorten the list.
	var keep := LIMIT*2
	var floor_score := 0.0
	for line in range(first,last):
		var owner := _owners[line]
		if code_only and owner&3!=0: continue
		var id := owner>>2
		var score := (_populations[id]+BASE_POPULATION)*(WHOLE if line<whole else STARTS)[owner&3]
		if line>=whole and line<word_end and owner&3==0: score*=ENDS_WORD
		if not context.is_empty():
			var region := _regions[id]
			if not regions.has(region): regions[region]=0.0 if code_only and not _is_region_code(region,context[0]) else _region_match(region,context)
			score*=regions[region]
		if score<=floor_score or score<=scores.get(id,0.0): continue
		scores[id]=score
		if scores.size()>keep:
			var weakest := id
			for other: int in scores:
				if scores[other]<scores[weakest]: weakest=other
			floor_score=scores[weakest]
			scores.erase(weakest)
	var found := scores.keys()
	found.sort_custom(func(a: int,b: int) -> bool: return a<b if scores[a]==scores[b] else scores[a]>scores[b])
	for id: int in found:
		if id not in ids: ids.append(id)

## How well a region answers to every word: 0 for not at all, 1 when some word
## only starts one of its words, EXACT_REGION when all are given in full.
func _region_match(region: int,context: PackedStringArray) -> float:
	var words := _region_lines[region].get_slice("\t",2)+" "
	var match_weight := EXACT_REGION
	for word in context:
		if not words.contains(" "+word): return 0.0
		if not words.contains(" "+word+" "): match_weight=1.0
	return match_weight

## True for words like "nv", "nsw" or "uk", which select a region or country
## without being part of its name.
func _is_region_code(region: int,word: String) -> bool:
	var parts := _region_lines[region].split("\t")
	return parts[2].split(" ",false).has(word) and not fold(parts[0]+" "+parts[1]).split(" ",false).has(word)

## "Springfield, Illinois, United States"; a region named like the place
## itself (Vienna, Singapore) is left out.
func label(id: int) -> String:
	var name := _line(_names,_name_blocks,id)
	var parts := PackedStringArray([name])
	var region := _region_lines[_regions[id]].split("\t")
	for part in region.slice(0,2):
		if not part.is_empty() and parts.find(part)<0 and fold(part)!=fold(name): parts.append(part)
	return ", ".join(parts)

## First line that does not sort before `key`.
func _lower_bound(key: String) -> int:
	var low := 0
	var high := _key_blocks.size()
	while low<high:
		var middle := (low+high)/2
		var line := middle*BLOCK
		if line<_key_count and _line(_keys,_key_blocks,line)<key: low=middle+1
		else: high=middle
	var at := maxi(0,low-1)*BLOCK
	var end := mini(_key_count,low*BLOCK)
	while at<end:
		var half := (at+end)/2
		if _line(_keys,_key_blocks,half)<key: at=half+1
		else: end=half
	return at

static func _line(blob: PackedByteArray,blocks: PackedInt32Array,index: int) -> String:
	var start := blocks[index/BLOCK]
	for skipped in index%BLOCK: start=blob.find(10,start)+1
	return blob.slice(start,blob.find(10,start)).get_string_from_utf8()
