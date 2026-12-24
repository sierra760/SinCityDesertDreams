# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Validated runtime catalog for the authored Blender building models.
class_name CityModelCatalog
extends RefCounted

const ROOT := "res://assets/desert-dreams-3d/"
const SHELL_LAYER := 4
const RuntimeCompiler := preload("res://scripts/view/city_runtime_mesh_compiler.gd")
const BuildingFireSites := preload("res://scripts/view/building_fire_sites.gd")
const Finish := preload("res://scripts/view/city_model_finish.gd")
## Switchable for benchmark comparison; never rewrites authored source scenes.
var runtime_compilation_enabled := true
var runtime_scenes: Dictionary = {}
## Compiled scenes persist under compiled_cache_dir() keyed by model code, shadow mode, the
## catalog's source GLB hash, the compiler, finish and engine versions. A hit
## skips loading and compiling the source model; a miss or damaged file
## compiles the model and rewrites the entry. Disabled caches never read or write.
## Desktop location. Mobile keeps this regenerable cache out of user:// (iOS
## Documents is user-visible and backed up) in the OS cache directory instead.
const COMPILED_CACHE_DIR := "user://compiled-models"
var compiled_cache_enabled := true
var compiled_cache_hits := 0
var compiled_cache_misses := 0
var entries: Dictionary = {}
## Advances whenever load_manifest replaces the entries; consumers that derive
## presentation from entry dimensions compare it instead of rehashing entries.
var revision := 0
var scenes: Dictionary = {}
var errors: PackedStringArray = []
## Boxes, by model code, that lie inside the model's solid walls
## (tools/model_occluders.py), in the model's own space. A headset hides what
## is wholly behind them (occlusion culling); a box is never larger than its
## building, so nothing in view is hidden. Stale entries are ignored.
const OCCLUDERS := ROOT + "occluders.json"
var occluder_boxes: Dictionary = {}
var _occluder_shapes: Dictionary = {}
var _fire_sites: Dictionary[int, PackedVector3Array] = {}


## Validate the model identity, transform and lot dimensions before loading.
func valid_entry(entry: Dictionary) -> bool:
	if not finite_number(entry.get("code")):
		return false
	var code := int(entry.code)
	if float(code) != float(entry.code) or code < Buildings.RES_1X1_FIRST or code >= Buildings.COUNT:
		return false
	if entry.get("path", "") != ROOT + "%d-blender.glb" % code:
		return false
	if not finite_number(entry.get("scale")) or float(entry.scale) <= 0.0:
		return false
	var footprint: Variant = entry.get("footprint")
	if not footprint is Array or footprint.size() != 2:
		return false
	for dimension: Variant in footprint:
		if not finite_number(dimension) or float(dimension) != floorf(float(dimension)):
			return false
	if Vector2i(int(footprint[0]), int(footprint[1])) != Buildings.size(code):
		return false
	var pivot: Variant = entry.get("pivot", [0, 0, 0])
	if not pivot is Array or pivot.size() != 3:
		return false
	for value: Variant in pivot:
		if not finite_number(value):
			return false
	if not finite_number(entry.get("height")) or float(entry.height) <= 0.0:
		return false
	return finite_number(entry.get("yaw", 0))


## Load valid entries; diagnostics retain rejected or unavailable models.
func load_manifest(path: String) -> Error:
	revision += 1
	entries.clear()
	scenes.clear()
	runtime_scenes.clear()
	errors.clear()
	occluder_boxes.clear()
	_occluder_shapes.clear()
	_fire_sites.clear()
	if not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or not parsed.get("entries") is Array:
		return ERR_PARSE_ERROR
	var seen: Dictionary = {}
	for entry: Variant in parsed.entries:
		if not entry is Dictionary or not valid_entry(entry):
			errors.append("Invalid model entry")
			continue
		var code := int(entry.code)
		if seen.has(code):
			entries.erase(code)
			errors.append("Duplicate model code %d" % code)
			continue
		seen[code] = true
		if not ResourceLoader.exists(str(entry.path)):
			errors.append("Missing model %d" % code)
			continue
		entries[code] = entry.duplicate(true)
	_load_occluders(path.get_base_dir().path_join(OCCLUDERS.get_file()))
	return OK


func _load_occluders(path: String) -> void:
	if not FileAccess.file_exists(path): return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or not parsed.get("models") is Dictionary: return
	for key: Variant in parsed.models:
		var record: Variant = parsed.models[key]
		if not str(key).is_valid_int() or not record is Dictionary or not record.get("boxes") is Array: continue
		var code := int(str(key))
		if not entries.has(code) or str(entries[code].get("glb_sha256", "")) != str(record.get("glb_sha256", "")): continue
		var boxes: Array[AABB] = []
		for box: Variant in record.boxes:
			if not box is Array or box.size() != 6: continue
			var size := Vector3(float(box[3]), float(box[4]), float(box[5]))
			if size.x <= 0.0 or size.y <= 0.0 or size.z <= 0.0: continue
			boxes.append(AABB(Vector3(float(box[0]), float(box[1]), float(box[2])) - size * 0.5, size))
		if not boxes.is_empty(): occluder_boxes[code] = boxes


## Add the model's occluder boxes to a lot made by instantiate_model. The
## boxes sit beside the model, not below it, so its meshes stay batchable.
func add_occluders(code: int, lot: Node3D) -> int:
	var boxes: Array = occluder_boxes.get(code, [])
	if boxes.is_empty() or lot.get_child_count() == 0 or not lot.get_child(0) is Node3D: return 0
	var model_transform := (lot.get_child(0) as Node3D).transform
	for box: AABB in boxes:
		var occluder := OccluderInstance3D.new()
		occluder.name = "ModelOccluder"
		# One shape per box size, shared by every lot that carries it.
		var shape: BoxOccluder3D = _occluder_shapes.get(box.size)
		if shape == null:
			shape = BoxOccluder3D.new()
			shape.size = box.size
			_occluder_shapes[box.size] = shape
		occluder.occluder = shape
		occluder.transform = model_transform * Transform3D(Basis.IDENTITY, box.get_center())
		lot.add_child(occluder)
	return boxes.size()


## Cache a few lot-local wall and roof contact points on the first fire of
## each model type. A smoke-filled city then shares the same site profiles.
func fire_sites(code: int, height: float, lot: Node3D = null) -> PackedVector3Array:
	if not _fire_sites.has(code):
		var model := lot if lot != null else instantiate_model(code)
		_fire_sites[code] = BuildingFireSites.sample(model, Buildings.size(code), height)
		if lot == null and model != null: model.free()
	return _fire_sites[code]


## Instantiate a transformed model with isolated exterior collision shells.
func instantiate_model(code: int) -> Node3D:
	if Buildings.is_agricultural_cell(code) or not entries.has(code):
		return null
	var scene: PackedScene = null
	if runtime_compilation_enabled:
		var cache_key: Array = [code, true]
		if not runtime_scenes.has(cache_key):
			var compiled: PackedScene = _load_compiled(code, true)
			if compiled != null:
				compiled_cache_hits += 1
			else:
				var source := _source_scene(code)
				if source == null:
					return null
				var original: Node = source.instantiate()
				Finish.apply(original, code)
				compiled = RuntimeCompiler.compile(original, true) if original is Node3D else null
				original.free()
				if compiled != null:
					compiled_cache_misses += 1
					_store_compiled(code, true, compiled)
					# The compiled scene stands in for the source from here on.
					scenes.erase(code)
			runtime_scenes[cache_key] = compiled
		if runtime_scenes[cache_key] is PackedScene:
			scene = runtime_scenes[cache_key]
	if scene == null:
		scene = _source_scene(code)
		if scene == null:
			return null
	var model: Node = scene.instantiate()
	if not model is Node3D:
		if model != null: model.free()
		return null
	# Only compiled catalog models may use the matching prepared night geometry.
	var night_source: String = entries[code].get("glb_sha256","")
	if not night_source.is_empty() and runtime_compilation_enabled and runtime_scenes.get([code,true]) is PackedScene:
		model.set_meta("night_geometry_source",night_source+":"+str(RuntimeCompiler.VERSION))
	configure_physical_collisions(model)
	var wrapper := Node3D.new()
	wrapper.add_child(model)
	var entry: Dictionary = entries[code]
	model.scale = Vector3.ONE * float(entry.scale)
	model.rotation.y = deg_to_rad(float(entry.get("yaw", 0.0)))
	var pivot: Array = entry.get("pivot", [0, 0, 0])
	# A pivot is expressed in model space, so its offset follows model yaw.
	model.position = -(model.basis * Vector3(float(pivot[0]), float(pivot[1]), float(pivot[2])))
	return wrapper


## Forget models whose codes are not in `used`. Compiled scenes go only when the
## next use can read them back from disk; farm models never can.
func release_unused(used: Dictionary) -> void:
	for key: Array in runtime_scenes.keys():
		var code: int = key[0]
		if used.has(code) or not runtime_scenes[key] is PackedScene: continue
		if compiled_cache_enabled and not Buildings.is_agricultural(code) and FileAccess.file_exists(compiled_cache_path(code, key[1])):
			runtime_scenes.erase(key)
	for code: int in scenes.keys():
		if not used.has(code): scenes.erase(code)


## The imported source model, loaded once per catalog; null when unusable.
func _source_scene(code: int) -> PackedScene:
	if not scenes.has(code):
		scenes[code] = load(str(entries[code].path))
	return scenes[code] if scenes[code] is PackedScene else null


## Directory holding compiled scenes on this platform.
static func compiled_cache_dir() -> String:
	return cache_dir_for(OS.has_feature("ios") or OS.has_feature("android"), OS.get_cache_dir())


## Mobile uses the OS cache directory when it is available; desktop, and
## mobile without one, use user://compiled-models.
static func cache_dir_for(mobile: bool, os_cache_dir: String) -> String:
	if mobile and not os_cache_dir.is_empty():
		return os_cache_dir.path_join("compiled-models")
	return COMPILED_CACHE_DIR


func compiled_cache_path(code: int, shadows: bool) -> String:
	var entry: Dictionary = entries[code]
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(("%s|%s|%d.%d|%s" % [str(entry.get("glb_sha256", "")), str(entry.get("path", "")),
		RuntimeCompiler.VERSION, Finish.VERSION, Engine.get_version_info().string]).to_utf8_buffer())
	return "%s/%d-%s-%s.scn" % [compiled_cache_dir(), code, "s" if shadows else "n", context.finish().hex_encode().substr(0, 16)]


func _load_compiled(code: int, shadows: bool) -> PackedScene:
	# Farm GLBs embed PortableCompressedTexture2D resources. Their runtime
	# compressed buffers are discarded after upload, so serializing a compiled
	# scene cannot restore those textures on the next native launch. Ignore
	# old farm cache entries too; runtime_scenes still shares compiled meshes.
	if not compiled_cache_enabled or Buildings.is_agricultural(code): return null
	var path := compiled_cache_path(code, shadows)
	if not FileAccess.file_exists(path): return null
	# Only a binary resource header is handed to the loader; anything else is a
	# damaged entry and is dropped quietly so the model compiles as usual.
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return null
	var header := file.get_buffer(4)
	file.close()
	if header.get_string_from_ascii() != "RSRC":
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return null
	var loaded: Variant = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	# An entry that does not load, or does not make a model, is a miss: drop
	# it so the model compiles now and the entry is written again.
	var scene := loaded as PackedScene
	var probe: Node = scene.instantiate() if scene != null and scene.can_instantiate() else null
	var usable := probe is Node3D
	if probe != null: probe.free()
	if not usable:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return null
	return scene


func _store_compiled(code: int, shadows: bool, compiled: PackedScene) -> void:
	if not compiled_cache_enabled or Buildings.is_agricultural(code): return
	# Night mode lights shared materials in place; never persist that state.
	# A model none of whose own materials is lit is in its day state, so a
	# city opened at night still fills the cache.
	if CityNightMode.materials_modified() and _carries_night_light(compiled): return
	var path := compiled_cache_path(code, shadows)
	var cache_dir := compiled_cache_dir()
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(cache_dir)) != OK: return
	# Stale entries of this code and mode (older hashes/versions) are replaced.
	var directory := DirAccess.open(cache_dir)
	if directory != null:
		var prefix := "%d-%s-" % [code, "s" if shadows else "n"]
		for file: String in directory.get_files():
			if file.begins_with(prefix) and file != path.get_file():
				directory.remove(file)
	# Write beside the entry and rename into place, so a kill or a full disk
	# part way through never leaves a truncated file under the entry's name.
	var partial := path.get_basename() + ".partial.scn"
	var partial_file := ProjectSettings.globalize_path(partial)
	var entry_file := ProjectSettings.globalize_path(path)
	if ResourceSaver.save(compiled, partial) != OK:
		DirAccess.remove_absolute(partial_file)
		return
	if FileAccess.file_exists(path): DirAccess.remove_absolute(entry_file)
	if DirAccess.rename_absolute(partial_file, entry_file) != OK:
		DirAccess.remove_absolute(partial_file)


## Whether any material the compiled scene draws with is lit for the night.
static func _carries_night_light(compiled: PackedScene) -> bool:
	var model: Node = compiled.instantiate() if compiled != null and compiled.can_instantiate() else null
	if model == null: return true
	var lit := _node_carries_night_light(model)
	model.free()
	return lit


static func _node_carries_night_light(node: Node) -> bool:
	var instance := node as GeometryInstance3D
	if instance != null:
		if CityNightMode.lights(instance.material_override) or CityNightMode.lights(instance.material_overlay): return true
		var mesh: Mesh = null
		if instance is MeshInstance3D:
			mesh = (instance as MeshInstance3D).mesh
			for surface: int in (instance as MeshInstance3D).get_surface_override_material_count():
				if CityNightMode.lights((instance as MeshInstance3D).get_surface_override_material(surface)): return true
		elif instance is MultiMeshInstance3D and (instance as MultiMeshInstance3D).multimesh != null:
			mesh = (instance as MultiMeshInstance3D).multimesh.mesh
		if mesh != null:
			for surface: int in mesh.get_surface_count():
				if CityNightMode.lights(mesh.surface_get_material(surface)): return true
	for child: Node in node.get_children():
		if _node_carries_night_light(child): return true
	return false


## Imported shells cannot intercept terrain or building queries.
static func configure_physical_collisions(node: Node) -> void:
	if node is CollisionObject3D:
		node.collision_layer = SHELL_LAYER
		node.collision_mask = 0
		if node is Area3D:
			node.monitoring = false
			node.monitorable = false
	for child: Node in node.get_children():
		configure_physical_collisions(child)



static func finite_number(value: Variant) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(value))
