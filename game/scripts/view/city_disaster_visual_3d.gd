# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Editable Blender incident art. Presentation owns no collision or simulation RNG.
class_name CityDisasterVisual3D
extends Node3D

const KINDS: Array[StringName] = [&"tornado", &"monster", &"hurricane", &"beam", &"riot"]
const METRES_PER_TILE := 16.0
const MODEL_ROOT := "res://assets/desert-dreams-disasters/"
## City presentation loads before an incident exists. Retain each authored
## resource only after first use, including fire's large vertex-motion atlases.
static var _fire_material: ShaderMaterial
static var _fire_playback: Animation
static var _model_scenes: Dictionary = {}
static var _matte_materials: Dictionary[BaseMaterial3D, BaseMaterial3D] = {}
static var _placard_materials: Array[StandardMaterial3D] = []
static var _fire_mesh: ArrayMesh
static var _building_fire_mesh: QuadMesh
const MODELS := {
	&"tornado": MODEL_ROOT + "tornado.glb",
	&"monster": MODEL_ROOT + "monster.glb",
	&"hurricane": MODEL_ROOT + "hurricane.glb",
	&"beam": MODEL_ROOT + "beam.glb",
	&"riot": MODEL_ROOT + "riot.glb",
	&"fire": MODEL_ROOT + "fire.glb",
}
const PLACARD_IMAGES := ["outrage.png", "i-protest.png", "shame-on-the-mayor.png", "angry-with-a-sign.png"]
## Ground Tsawhawbitts' authored walk covers at normal playback, in tiles per
## second (stride length and cadence are in `tools/disaster_art/creatures.py`).
const MONSTER_WALK_SPEED := 0.3024
## Faster game speeds play the stride faster; beyond this many times the
## authored cadence (only at the fastest speed) the feet are allowed to slide.
const MONSTER_MAX_CADENCE := 12.0
## Authored five tiles across, the storm is drawn this much larger so its
## cloud covers the heavy part of the wind's track.
const HURRICANE_SCALE := 2.0
## Preserve normal low frame rates. After a longer gap, don't put all the
## motion that would have filled the missing frames into the next drawn pose.
const LONG_FRAME_SECONDS := 0.08
const RECOVERY_STEP_SECONDS := 1.0 / 40.0
var kind: StringName
var _animation_player: AnimationPlayer
var _animation_name: StringName
var _phase := 0.0
var _fire_pockets: MultiMeshInstance3D
var _fire_sites := PackedVector3Array()
var _fire_site_height := 0.0
## Once the city drives the walk, the clip advances with ground covered rather
## than wall-clock time, so a paused or standing giant stops mid-stride.
var _stride_locked := false
var _cadence := 0.0


static func fire_material() -> ShaderMaterial:
	if _fire_material == null:
		_fire_material = load(MODEL_ROOT + "fire.tres") as ShaderMaterial
	return _fire_material


static func fire_playback() -> Animation:
	if _fire_playback == null:
		_fire_playback = load(MODEL_ROOT + "fire-playback.tres") as Animation
	return _fire_playback


## Blender owns local bones, morphs and effect motion; the simulation owns this root.
func build(value: StringName, placard_seed: int = 0) -> void:
	for child: Node in get_children(): child.free()
	_animation_player = null
	_fire_pockets = null
	_fire_sites = PackedVector3Array()
	_animation_name = &""
	_phase = 0.0
	_stride_locked = false
	_cadence = 0.0
	kind = value
	name = String(value).capitalize()
	if has_meta("authored_model"): remove_meta("authored_model")
	if has_meta("animation_clip"): remove_meta("animation_clip")
	set_process(false)
	if kind == &"plane":
		add_child(CityTrafficCatalog.make_visual(kind))
		return
	if not MODELS.has(kind): return
	var model: Node3D = _build_fire() if kind == &"fire" else _model_scene(kind).instantiate()
	model.scale = Vector3.ONE / METRES_PER_TILE
	if kind == &"hurricane": model.scale *= HURRICANE_SCALE
	if kind == &"riot":
		_use_matte(model, "white")
		_dress_placards(model, placard_seed)
	elif kind == &"monster": _use_matte(model, "canyon_skin")
	add_child(model)
	set_meta("authored_model", MODEL_ROOT + String(kind) + ".glb")
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if players.is_empty(): return
	_animation_player = players[0] as AnimationPlayer
	for clip: StringName in _animation_player.get_animation_list():
		if clip == &"RESET": continue
		_animation_name = clip
		break
	if _animation_name == &"": return
	_animation_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_animation_player.play(_animation_name)
	set_meta("animation_clip", _animation_name)
	if is_inside_tree(): _animation_player.advance(0.0)
	set_process(true)


func _ready() -> void:
	if _animation_player != null:
		_animation_player.advance(0.0)
		set_animation_phase(_phase)


## Deterministic per-location phase prevents rows of fires from moving in unison.
## This changes playback only and never modifies shared mesh/animation resources.
func set_animation_phase(value: float) -> void:
	if not is_finite(value): return
	_phase = fposmod(value, 1.0)
	if _animation_player == null or not is_inside_tree() or _animation_name == &"": return
	var animation := _animation_player.get_animation(_animation_name)
	_animation_player.seek(_phase * animation.length, true)


## Place several small plumes against separate parts of the structure.
## A MultiMesh batches them, and the shader animates them on the city clock.
func set_fire_sites(sites: PackedVector3Array, span: Vector2i, height: float, seed_value: int, material: ShaderMaterial) -> void:
	if _fire_pockets != null and sites == _fire_sites and height == _fire_site_height: return
	_fire_sites = sites
	_fire_site_height = height
	if _fire_pockets == null:
		kind = &"fire"
		name = "BuildingFire"
		set_process(false)
		if _building_fire_mesh == null:
			_building_fire_mesh = QuadMesh.new()
			_building_fire_mesh.size = Vector2(1.8, 2.15)
			_building_fire_mesh.center_offset.y = 1.075
		_fire_pockets = MultiMeshInstance3D.new()
		_fire_pockets.material_override = material
		_fire_pockets.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_fire_pockets)
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = _building_fire_mesh
	batch.instance_count = sites.size()
	var bounds := AABB()
	var plume_size := clampf(0.32 + height * 0.15 + (span.x + span.y - 2) * 0.035, 0.34, 1.0)
	for i: int in sites.size():
		var phase := float(posmod(seed_value + (i + 1) * 337, 997)) / 997.0
		var size := plume_size * lerpf(0.74, 1.26, phase)
		var pose := Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * size), sites[i])
		batch.set_instance_transform(i, pose)
		batch.set_instance_custom_data(i, Color(phase, 0.0, 0.0, 0.0))
		# The billboards face both camera modes, and their smoke bends downwind.
		var plume_bounds := AABB(sites[i] + Vector3(-2.7, -0.10, -2.7) * size, Vector3(5.4, 2.15, 5.4) * size)
		bounds = plume_bounds if i == 0 else bounds.merge(plume_bounds)
	batch.custom_aabb = bounds
	_fire_pockets.multimesh = batch


func _process(delta: float) -> void:
	advance_playback(delta)


func advance_playback(delta: float) -> void:
	if _stride_locked:
		return
	if _animation_player != null and is_finite(delta) and delta >= 0.0:
		_animation_player.advance(delta)


static func motion_frame_delta(delta: float) -> float:
	return RECOVERY_STEP_SECONDS if is_finite(delta) and delta > LONG_FRAME_SECONDS else delta


## Advance the walk by the ground covered: `speed` is tiles per second over
## this frame's `delta` seconds. The cadence eases so steps do not stutter.
func walk(speed: float, delta: float) -> void:
	_stride_locked = true
	if _animation_player == null or not is_finite(speed) or not is_finite(delta) or delta <= 0.0:
		return
	var target := clampf(speed / MONSTER_WALK_SPEED, 0.0, MONSTER_MAX_CADENCE)
	_cadence = lerpf(_cadence, target, 1.0 - exp(-delta * 8.0))
	_animation_player.advance(delta * _cadence)


static func _model_scene(value: StringName) -> PackedScene:
	if not _model_scenes.has(value):
		_model_scenes[value] = load(MODELS[value]) as PackedScene
	return _model_scenes[value]


## Mobile's specular path can shade patches of these skinned matte surfaces
## black at grazing angles. Keep their diffuse lighting and vertex color, and
## leave the shared import and all other materials alone.
static func _use_matte(model: Node3D, material_name: String) -> void:
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null: continue
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.mesh.surface_get_material(surface) as BaseMaterial3D
			if source == null or source.resource_name != material_name: continue
			if not _matte_materials.has(source):
				var matte := source.duplicate() as BaseMaterial3D
				matte.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
				_matte_materials[source] = matte
			mesh.set_surface_override_material(surface, _matte_materials[source])


## Every incident picks a different set of placards without consuming the
## city's simulation RNG. The image choice belongs to the scene instance.
static func _dress_placards(model: Node3D, seed_value: int) -> void:
	if _placard_materials.is_empty():
		for image: String in PLACARD_IMAGES:
			var paper := StandardMaterial3D.new()
			paper.albedo_texture = load(MODEL_ROOT + "placards/" + image) as Texture2D
			paper.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			paper.roughness = .9
			_placard_materials.append(paper)
	var remaining := _placard_materials.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for face: MeshInstance3D in model.find_children("PlacardFace_*", "MeshInstance3D", true, false):
		if remaining.is_empty(): return
		var index := rng.randi_range(0, remaining.size() - 1)
		face.material_override = remaining.pop_at(index)


## Fire's Blender vertex timeline bypasses Compatibility transform-feedback stalls.
## Geometry and atlas textures are shared; each material holds only its own time.
func _build_fire() -> Node3D:
	if _fire_mesh == null:
		var source: Node3D = _model_scene(&"fire").instantiate()
		var source_mesh: Mesh = (source.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
		_fire_mesh = ArrayMesh.new()
		for surface in source_mesh.get_surface_count():
			var arrays := source_mesh.surface_get_arrays(surface)
			arrays[Mesh.ARRAY_BONES] = null
			arrays[Mesh.ARRAY_WEIGHTS] = null
			_fire_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		source.free()
	var model := Node3D.new()
	var surface := MeshInstance3D.new()
	surface.name = "FireSurface"
	surface.mesh = _fire_mesh
	surface.material_override = fire_material().duplicate() as ShaderMaterial
	surface.custom_aabb = fire_material().get_meta("motion_bounds") as AABB
	model.add_child(surface)
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	var library := AnimationLibrary.new()
	library.add_animation(&"Incident_loop", fire_playback())
	player.add_animation_library(&"", library)
	model.add_child(player)
	return model
